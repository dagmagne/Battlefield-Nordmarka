// Exports Battlefield Nordmarka's generated world and vehicles for the Godot test port.
// Runs the game's own generators (the repo's src/) in Node, no GPU: genWorld for the map, buildLeopard/buildT72/buildTrees for the meshes.
// usage: node godot-port/exporter/export.mjs   -> writes godot-port/project/data/*
import { registerHooks } from 'node:module';
import fs from 'node:fs';

// world.js does `import DATA from './data/world.bin'`; the game's build inlines it as base64, so do the same here
registerHooks({
  load(url, ctx, next) {
    if (url.endsWith('.bin')) return { format: 'module', shortCircuit: true, source: `export default ${JSON.stringify(fs.readFileSync(new URL(url)).toString('base64'))};` };
    return next(url, ctx);
  },
});

const SRC = new URL('../../src/', import.meta.url);
const OUT = new URL('../project/data/', import.meta.url);
fs.mkdirSync(OUT, { recursive: true });
const out = (name, data) => { fs.writeFileSync(new URL(name, OUT), data); console.log(`  ${name}  ${(data.length / 1048576).toFixed(1)} MB`); };

const WM = await import(new URL('world.js', SRC));
const TK = await import(new URL('tank.js', SRC));
const TR = await import(new URL('trees.js', SRC));
const GR = await import(new URL('gear.js', SRC));
const { MAT } = await import(new URL('mesh.js', SRC));

// ---------------- world ----------------
const startAt = process.argv[2] || 'frogner';
let last = '';
const t0 = Date.now();
const W = await WM.genWorld(async (msg) => { if (msg !== last) { last = msg; console.log(`  ${((Date.now() - t0) / 1000).toFixed(1)} s  ${msg}`); } }, { trees: 1 }, startAt);
console.log(`world generated in ${((Date.now() - t0) / 1000).toFixed(1)} s: ${W.trees.count} trees, ${W.buildings.length} buildings, ${W.mapRoads.length} roads`);

let hmin = Infinity, hmax = -Infinity; for (const h of W.H) { if (h < hmin) hmin = h; if (h > hmax) hmax = h; }
out('height.f32', Buffer.from(W.H.buffer, W.H.byteOffset, W.H.byteLength));
out('mat.rgba8', Buffer.from(W.mat.buffer, W.mat.byteOffset, W.mat.byteLength)); // R lake, G road ramp, B bog, A alpine
out('trees.f32', Buffer.from(W.trees.data.buffer, W.trees.data.byteOffset, W.trees.count * 32)); // x y z height yaw species variant width
out('buildings.json', Buffer.from(JSON.stringify(W.buildings.map((B) => ({
  x: +B.x.toFixed(2), z: +B.z.toFixed(2), y: +B.y.toFixed(2), w: B.w, d: B.d, yaw: B.yaw, kind: B.kind,
  eave: B.h ? B.h.eave : 0, rise: B.h ? B.h.rise : 0, flat: B.h ? B.h.flat : false })))));
out('roads.json', Buffer.from(JSON.stringify(W.mapRoads.map((r) => ({ hw: r.hw, cls: r.cls, pts: Array.from(r.pts, (v) => +v.toFixed(2)) })))));
const S = WM.START[startAt === 'holmenkollen' ? 1 : 0];
out('world.json', Buffer.from(JSON.stringify({
  hn: WM.HN, ws: WM.WS, tex: WM.TEX, half: WM.HALF, hmin, hmax,
  start: { x: S[0], z: S[1], yaw: S[2], y: W.heightAt(S[0], S[1]) },
  lakes: W.lakes.map((l) => ({ x: l.x, z: l.z, lv: l.lv, area: l.area })),
  play: W.PLAY, treeCount: W.trees.count,
})));

// ---------------- minimal glTF 2.0 (.glb) writer ----------------
// meshes: [{ name, prims: [{ pos: Float32Array, nrm, col (rgba), idx: Uint32Array }] }], nodes: [{ name, mesh?, t?, children? }]
function glb(meshes, nodes, scene) {
  const chunks = [], views = [], accs = []; let off = 0;
  const add = (arr, type, comp, target, minmax) => {
    const b = Buffer.from(arr.buffer, arr.byteOffset, arr.byteLength), pad = (4 - (b.length % 4)) % 4;
    views.push({ buffer: 0, byteOffset: off, byteLength: b.length, target }); chunks.push(b, Buffer.alloc(pad)); off += b.length + pad;
    const n = { SCALAR: 1, VEC3: 3, VEC4: 4 }[type], a = { bufferView: views.length - 1, componentType: comp, count: arr.length / n, type };
    if (minmax) { const mn = [Infinity, Infinity, Infinity], mx = [-Infinity, -Infinity, -Infinity]; for (let i = 0; i < arr.length; i += 3) for (let j = 0; j < 3; j++) { mn[j] = Math.min(mn[j], arr[i + j]); mx[j] = Math.max(mx[j], arr[i + j]); } a.min = mn; a.max = mx; }
    accs.push(a); return accs.length - 1;
  };
  const gm = meshes.map((m) => ({ name: m.name, primitives: m.prims.map((p) => ({
    attributes: { POSITION: add(p.pos, 'VEC3', 5126, 34962, true), NORMAL: add(p.nrm, 'VEC3', 5126, 34962), COLOR_0: add(p.col, 'VEC4', 5126, 34962) },
    indices: add(p.idx, 'SCALAR', 5125, 34963), material: p.mat || 0 })) }));
  const json = {
    asset: { version: '2.0', generator: 'nordmarka godot-port exporter' }, scene: 0, scenes: [{ nodes: scene }], nodes, meshes: gm,
    materials: [{ name: 'vcol', pbrMetallicRoughness: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 0.8 } },
      { name: 'vcol_cutout', doubleSided: true, pbrMetallicRoughness: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 0.9 } }],
    buffers: [{ byteLength: off }], bufferViews: views, accessors: accs,
  };
  let js = Buffer.from(JSON.stringify(json)); js = Buffer.concat([js, Buffer.alloc((4 - (js.length % 4)) % 4, 0x20)]);
  const bin = Buffer.concat(chunks), hdr = Buffer.alloc(12), jh = Buffer.alloc(8), bh = Buffer.alloc(8);
  hdr.writeUInt32LE(0x46546c67, 0); hdr.writeUInt32LE(2, 4); hdr.writeUInt32LE(12 + 8 + js.length + 8 + bin.length, 8);
  jh.writeUInt32LE(js.length, 0); jh.writeUInt32LE(0x4e4f534a, 4); bh.writeUInt32LE(bin.length, 0); bh.writeUInt32LE(0x004e4942, 4);
  return Buffer.concat([hdr, jh, js, bh, bin]);
}

// ---------------- vehicles ----------------
// game vertex = pos3 nrm3 col3 mat1 uv2 part1 pad1. Parts: 0 hull, 1 turret, 2 gun, 3 running gear (stays level with the ground; merged into the hull here).
// Track links (mat bar) are placed on the loop by the vertex shader in the game: bake them at loop offset 0. Colours are tuned for the game's HDR
// pipeline (very dark albedo); lift them so they read under Godot's default lighting.
const LIFT = 4.5;
function vehicle(name, m, K) {
  const v = m.v, I = m.i, VS = 14, nv = v.length / VS, P = new Float32Array(nv * 3), N = new Float32Array(nv * 3), C = new Float32Array(nv * 4), part = new Uint8Array(nv), q = [0, 0, 0, 0];
  for (let k = 0; k < nv; k++) {
    const o = k * VS; let px = v[o], py = v[o + 1], pz = v[o + 2], nx = v[o + 3], ny = v[o + 4], nz = v[o + 5];
    if (v[o + 9] === MAT.bar) { // pos = (x, along, outward) at loop position uv.x on loop of type pad
      GR.loopAt(GR.LOOPS[v[o + 13]], v[o + 10], q); const ty = q[3], tz = -q[2];
      const y = q[0] + ty * py + q[2] * pz, z = q[1] + tz * py + q[3] * pz, my = ty * ny + q[2] * nz, mz = tz * ny + q[3] * nz;
      py = y; pz = z; ny = my; nz = mz;
    }
    P.set([px, py, pz], k * 3); N.set([nx, ny, nz], k * 3);
    for (let j = 0; j < 3; j++) C[k * 4 + j] = Math.min(1, Math.sqrt(v[o + 6 + j]) * 0.9 > 0 ? Math.min(1, v[o + 6 + j] * LIFT) : 0);
    C[k * 4 + 3] = 1; part[k] = v[o + 12] === 3 ? 0 : v[o + 12];
  }
  // one primitive per part, positions relative to that part's pivot; triangles wound to agree with the vertex normals (glTF: ccw front)
  const piv = [[0, 0, 0], [0, K.ty, K.tz], [0, K.gy, K.gz]], meshes = [];
  for (let p = 0; p < 3; p++) {
    const map = new Int32Array(nv).fill(-1), pos = [], nrm = [], col = [], idx = [];
    for (let t = 0; t < I.length; t += 3) {
      const a = I[t], b = I[t + 1], c = I[t + 2]; if (part[a] !== p) continue;
      const ux = P[b * 3] - P[a * 3], uy = P[b * 3 + 1] - P[a * 3 + 1], uz = P[b * 3 + 2] - P[a * 3 + 2], wx = P[c * 3] - P[a * 3], wy = P[c * 3 + 1] - P[a * 3 + 1], wz = P[c * 3 + 2] - P[a * 3 + 2];
      const fx = uy * wz - uz * wy, fy = uz * wx - ux * wz, fz = ux * wy - uy * wx, dn = fx * (N[a * 3] + N[b * 3] + N[c * 3]) + fy * (N[a * 3 + 1] + N[b * 3 + 1] + N[c * 3 + 1]) + fz * (N[a * 3 + 2] + N[b * 3 + 2] + N[c * 3 + 2]);
      for (const k of dn < 0 ? [a, c, b] : [a, b, c]) {
        if (map[k] < 0) { map[k] = pos.length / 3; pos.push(P[k * 3] - piv[p][0], P[k * 3 + 1] - piv[p][1], P[k * 3 + 2] - piv[p][2]); nrm.push(N[k * 3], N[k * 3 + 1], N[k * 3 + 2]); col.push(C[k * 4], C[k * 4 + 1], C[k * 4 + 2], 1); }
        idx.push(map[k]);
      }
    }
    meshes.push({ name: ['hull', 'turret', 'gun'][p], prims: [{ pos: new Float32Array(pos), nrm: new Float32Array(nrm), col: new Float32Array(col), idx: new Uint32Array(idx) }] });
  }
  const nodes = [{ name, children: [1] }, { name: 'Hull', mesh: 0, children: [2] }, { name: 'Turret', mesh: 1, translation: [0, K.ty, K.tz], children: [3] }, { name: 'Gun', mesh: 2, translation: [0, K.gy - K.ty, K.gz - K.tz] }];
  out(`${name}.glb`, glb(meshes, nodes, [0]));
  console.log(`  ${name}: ${I.length / 3} triangles`);
}
vehicle('leopard', TK.buildLeopard(), TK.LEO);
vehicle('t72', TK.buildT72(), TK.T72);

// ---------------- trees ----------------
// tree vertex = pos3 nrm3 uv2 kind1 ao1, unit height. kind: 0 bark, 1 needle frond, 2 twig card, 3 birch bark. Parts 0-2 LOD0 spruce/pine/birch, 3-5 LOD1, 6 LOD2, 7 LOD3.
{
  const T = TR.buildTrees(), KC = [[0.22, 0.15, 0.09], [0.07, 0.17, 0.08], [0.1, 0.2, 0.07], [0.8, 0.78, 0.74]];
  const names = ['spruce0', 'pine0', 'birch0', 'spruce1', 'pine1', 'birch1', 'generic2', 'generic3'], meshes = [];
  T.parts.forEach((pt, n) => {
    const map = new Map(), pos = [], nrm = [], col = [], idx = [];
    for (let t = pt.first; t < pt.first + pt.count; t++) {
      const k = T.i[t] + pt.base; let m = map.get(k);
      if (m === undefined) { m = pos.length / 3; map.set(k, m); const o = k * 10, c = KC[Math.round(T.v[o + 8])] || KC[1], ao = T.v[o + 9];
        pos.push(T.v[o], T.v[o + 1], T.v[o + 2]); nrm.push(T.v[o + 3], T.v[o + 4], T.v[o + 5]); col.push(c[0] * ao, c[1] * ao, c[2] * ao, 1); }
      idx.push(m);
    }
    meshes.push({ name: names[n], prims: [{ pos: new Float32Array(pos), nrm: new Float32Array(nrm), col: new Float32Array(col), idx: new Uint32Array(idx), mat: 1 }] });
  });
  out('trees.glb', glb(meshes, meshes.map((m, k) => ({ name: m.name, mesh: k, translation: [k * 3, 0, 0] })), meshes.map((m, k) => k)));
  console.log('  tree meshes: ' + meshes.map((m) => `${m.name} ${m.prims[0].idx.length / 3}`).join(', '));
}
// ---------------- landmarks and props (ski jumps, arena, Tryvann tower, chapel, lodge, lift, railway, pylons, lamps, signs, boulders) ----------------
// the game's buildProps, without the houses (Godot has them as editable nodes): world-space mesh split into 256 m tiles, one glTF node per tile
{
  const PR = await import(new URL('props.js', SRC));
  for (const B of W.buildings) B.gone = B.gone || 9;
  const m = PR.buildProps(W), v = m.v, I = m.i, VS = 14, T = 256, nt = WM.WS / T, tiles = new Map();
  for (let t = 0; t < I.length; t += 3) {
    const a = I[t], b = I[t + 1], c = I[t + 2], cx = (v[a * VS] + v[b * VS] + v[c * VS]) / 3, cz = (v[a * VS + 2] + v[b * VS + 2] + v[c * VS + 2]) / 3;
    const k = Math.min(nt - 1, Math.max(0, Math.floor((cz + WM.HALF) / T))) * nt + Math.min(nt - 1, Math.max(0, Math.floor((cx + WM.HALF) / T)));
    let L = tiles.get(k); if (!L) tiles.set(k, L = []); L.push(a, b, c);
  }
  const meshes = [], nodes = [];
  for (const [k, L] of tiles) {
    const ox = (k % nt + 0.5) * T - WM.HALF, oz = (Math.floor(k / nt) + 0.5) * T - WM.HALF, map = new Map(), pos = [], nrm = [], col = [], idx = [];
    for (let t = 0; t < L.length; t += 3) {
      const tri = [L[t], L[t + 1], L[t + 2]], P = tri.map((q) => [v[q * VS], v[q * VS + 1], v[q * VS + 2]]);
      const ux = P[1][0] - P[0][0], uy = P[1][1] - P[0][1], uz = P[1][2] - P[0][2], wx = P[2][0] - P[0][0], wy = P[2][1] - P[0][1], wz = P[2][2] - P[0][2];
      const fx = uy * wz - uz * wy, fy = uz * wx - ux * wz, fz = ux * wy - uy * wx;
      let dn = 0; for (const q of tri) dn += fx * v[q * VS + 3] + fy * v[q * VS + 4] + fz * v[q * VS + 5];
      for (const q of dn < 0 ? [tri[0], tri[2], tri[1]] : tri) {
        let n = map.get(q);
        if (n === undefined) { n = pos.length / 3; map.set(q, n); const o = q * VS;
          pos.push(v[o] - ox, v[o + 1], v[o + 2] - oz); nrm.push(v[o + 3], v[o + 4], v[o + 5]);
          col.push(Math.min(1, v[o + 6] * LIFT), Math.min(1, v[o + 7] * LIFT), Math.min(1, v[o + 8] * LIFT), 1); }
        idx.push(n);
      }
    }
    meshes.push({ name: `props_${k}`, prims: [{ pos: new Float32Array(pos), nrm: new Float32Array(nrm), col: new Float32Array(col), idx: new Uint32Array(idx), mat: 1 }] });
    nodes.push({ name: `Props_${k}`, mesh: meshes.length - 1, translation: [ox, 0, oz] });
  }
  out('props.glb', glb(meshes, nodes, nodes.map((n, i) => i)));
  console.log(`  props: ${I.length / 3} triangles in ${tiles.size} tiles; ${W.colliders.length / 3} circle colliders`);
  out('colliders.json', Buffer.from(JSON.stringify(Array.from(W.colliders, (x) => +x.toFixed(2)))));
  out('landmarks.json', Buffer.from(JSON.stringify(W.lm)));
}
console.log('done');
