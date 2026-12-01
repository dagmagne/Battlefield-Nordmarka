// Runs the web export's benchmark in a real Chrome window (separate temp profile) and prints the BENCH line.
// usage: node webbench.mjs <profile dir> [vsync]   (serve godot-port/build/web on 127.0.0.1:8060 first)
import { spawn } from 'node:child_process';
const [dir, mode] = process.argv.slice(2), port = 9333;
const flags = mode === 'vsync' ? [] : ['--disable-gpu-vsync', '--disable-frame-rate-limit'];
const ch = spawn('google-chrome', [`--user-data-dir=${dir}`, `--remote-debugging-port=${port}`, '--no-first-run', '--no-default-browser-check', '--window-size=1600,1000', '--disable-backgrounding-occluded-windows', '--disable-renderer-backgrounding', '--disable-background-timer-throttling', ...flags, 'about:blank'], { stdio: 'ignore' });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let tabs; for (let i = 0; i < 40; i++) { try { tabs = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); if (tabs.find((t) => t.type === 'page')) break; } catch {} await sleep(250); }
const ws = new WebSocket(tabs.find((t) => t.type === 'page').webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r));
let id = 0; const send = (method, params = {}) => ws.send(JSON.stringify({ id: ++id, method, params }));
const done = new Promise((res) => ws.addEventListener('message', (e) => {
  const m = JSON.parse(e.data);
  if (m.method === 'Runtime.consoleAPICalled') { const t = m.params.args.map((a) => a.value ?? a.description).join(' '); console.log(t); if (t.includes('BENCH')) res(); }
  if (m.method === 'Runtime.exceptionThrown') console.log('EXC', JSON.stringify(m.params.exceptionDetails).slice(0, 300));
}));
send('Runtime.enable'); send('Page.navigate', { url: 'http://127.0.0.1:8060/index.html?bench' });
await Promise.race([done, sleep(Number(process.env.WAIT || 150000))]);
send('Page.captureScreenshot'); await new Promise((r) => ws.addEventListener('message', (e) => { const m = JSON.parse(e.data); if (m.result && m.result.data) { (async () => { (await import('node:fs')).writeFileSync(dir + '/shot.png', Buffer.from(m.result.data, 'base64')); r(); })(); } }));
ch.kill(); process.exit(0);
