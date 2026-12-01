// Runs the original WebGPU game over the same camera loop as the Godot benchmark (40 s, 500 m circle west of the Frognerseteren start,
// 6 m over the ground, looking 0.6 s ahead and 2 m down), using the game's own ?perf harness (62 s, frame times + GPU timestamps).
// usage: node webgpubench.mjs "<extra query, e.g. q=high&drs=0>" [--vsync] [--size 1600x900] [--shot out.png]
// needs the game served on 127.0.0.1:8080 (python3 -m http.server 8080 in the repo root) and the repo's node_modules (npm ci)
import { chromium } from '../../node_modules/playwright-core/index.mjs';
const a = process.argv.slice(2), opt = (k, d) => { const i = a.indexOf('--' + k); return i < 0 ? d : a[i + 1]; };
const q = a[0] && !a[0].startsWith('--') ? a[0] : 'q=high&drs=0';
const [w, h] = opt('size', '1600x900').split('x').map(Number);
const args = ['--enable-gpu', '--ignore-gpu-blocklist', '--enable-unsafe-webgpu', '--enable-features=Vulkan', '--disable-background-timer-throttling', '--disable-renderer-backgrounding', '--disable-backgrounding-occluded-windows', `--window-size=${w},${h + 120}`];
if (!a.includes('--vsync')) args.push('--disable-gpu-vsync', '--disable-frame-rate-limit');
const browser = await chromium.launch({ channel: 'chrome', headless: false, args });
const page = await (await browser.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: 1 })).newPage();
page.on('console', (m) => { const t = m.text(); if (m.type() === 'error' && !/404/.test(t)) console.log('[error]', t.slice(0, 300)); });
await page.goto(`http://127.0.0.1:8080/index.html?perf&nohint&nohud&peace&tod=1&w=frogner&${q}`);
await page.bringToFront();
await page.waitForFunction('window.__R && window.__W && window.__W.heightAt', null, { timeout: 120000, polling: 250 });
console.log('[gpu]', await page.evaluate('window.__R.gpuName || ""'));
await page.evaluate(() => {
  const W = window.__W, R = window.__R, T = 40, S = [-317, -314], t0 = performance.now();
  const P = (t) => { const an = t / T * 2 * Math.PI, x = S[0] + Math.cos(an) * 500 - 500, z = S[1] + Math.sin(an) * 500; return [x, W.heightAt(x, z) + 6, z]; };
  const loop = () => { const t = (performance.now() - t0) / 1000, p = P(t), n = P(t + 0.6), dx = n[0] - p[0], dz = n[2] - p[2];
    R.pose = [p[0], p[1], p[2], Math.atan2(-dx, -dz), Math.atan2(-2, Math.hypot(dx, dz))]; requestAnimationFrame(loop); };
  loop();
});
if (opt('shot')) { await page.waitForTimeout(12000); await page.screenshot({ path: opt('shot') }); }
await page.waitForFunction('window.__perf', null, { timeout: 150000, polling: 1000 });
const p = await page.evaluate('window.__perf');
const fps = (ms) => (1000 / ms).toFixed(1);
console.log(`WEBGPU query=${q} res=${p.res} scale=${p.scale} tier=${p.tier} frames=${p.frame.n} avg_fps=${fps(p.frame.avg)} median_fps=${fps(p.frame.p50)} low1pct_fps=${fps(p.frame.p99)} worst_ms=${p.frame.max} gpu_avg_ms=${p.gpu && p.gpu.avg} gpu_p50_ms=${p.gpu && p.gpu.p50} gpu_p99_ms=${p.gpu && p.gpu.p99} hitches=${p.hitches.length}`);
await browser.close();
