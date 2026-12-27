/* =========================================================
   INSTANCING
   Procedural repeats: a chunked instancer for scattered prefabs + a tiny mesh builder for their models.
   ========================================================= */

/* Draw many transformed copies of one prefab geometry in as few draw calls as possible.
   `items` are { x, y, z, yaw?, pitch?, roll?, sx?, sy?, sz?, s?, tint? } in world space (prefab origin at its base).
   Copies are bucketed into square tiles so frustum culling still works: three r147 only tests the whole InstancedMesh
   against geometry.boundingSphere, never the instance matrices. Pass `tile: 1e5` for sparse fields where one draw
   call is cheaper than culling. `colors` needs a material dedicated to instanced + instanceColor meshes (r147
   program cache quirk), and `geo` is cloned per tile so each tile can carry its own sphere. */
const _ifM = new THREE.Object3D(), _ifC = new THREE.Color(), _ifBox = new THREE.Box3();
_ifM.rotation.order = 'YXZ';
function instanceField(scene, name, geo, mat, items, opts = {}) {
  if (!items || !items.length) return [];
  const { tile = 300, colors = false, cast = false, receive = true, order = 0 } = opts;
  if (!geo.boundingSphere) geo.computeBoundingSphere();
  const reach = geo.boundingSphere.center.length() + geo.boundingSphere.radius;
  const buckets = new Map();
  for (const it of items) {
    const key = tile >= 1e5 ? 'all' : Math.floor(it.x / tile) + ',' + Math.floor(it.z / tile);
    let list = buckets.get(key); if (!list) buckets.set(key, list = []);
    list.push(it);
  }
  const out = [];
  for (const list of buckets.values()) {
    const g = geo.clone(), im = new THREE.InstancedMesh(g, mat, list.length), box = new THREE.Box3();
    let maxScale = 0;
    list.forEach((it, i) => {
      const s = it.s ?? 1, sx = it.sx ?? s, sy = it.sy ?? s, sz = it.sz ?? s;
      _ifM.position.set(it.x, it.y, it.z);
      _ifM.rotation.set(it.pitch || 0, it.yaw || 0, it.roll || 0);
      _ifM.scale.set(sx, sy, sz);
      _ifM.updateMatrix();
      im.setMatrixAt(i, _ifM.matrix);
      if (colors) im.setColorAt(i, _ifC.set(it.tint ?? 0xffffff));
      box.expandByPoint(_ifM.position);
      maxScale = Math.max(maxScale, Math.abs(sx), Math.abs(sy), Math.abs(sz));
    });
    box.getBoundingSphere(g.boundingSphere = new THREE.Sphere());
    g.boundingSphere.radius += reach * maxScale;
    im.frustumCulled = true; // r147 defaults InstancedMesh to false
    im.name = name; im.castShadow = cast; im.receiveShadow = receive; im.renderOrder = order;
    im.instanceMatrix.needsUpdate = true;
    if (colors && im.instanceColor) im.instanceColor.needsUpdate = true;
    scene.add(im); out.push(im);
  }
  return out;
}

/* Merge primitives into one vertex-coloured BufferGeometry (the prefab for instanceField). */
const _mbM = new THREE.Matrix4(), _mbQ = new THREE.Quaternion(), _mbE = new THREE.Euler(), _mbV = new THREE.Vector3(), _mbS = new THREE.Vector3(),
  _mbN = new THREE.Vector3(), _mbNM = new THREE.Matrix3(), _mbC = new THREE.Color(), _mbUp = new THREE.Vector3(0, 1, 0), _mbDir = new THREE.Vector3();
const UNIT_BOX = new THREE.BoxGeometry(1, 1, 1);
class MeshBuilder {
  constructor() { this.p = []; this.n = []; this.c = []; this.i = []; this.v = 0; }
  /* add any indexed geometry through a matrix; `shade` bakes a little top-lit / underside-dark grounding into the colour */
  addMatrix(geo, color, matrix, shade = 0.2) {
    const P = geo.attributes.position, N = geo.attributes.normal, I = geo.index;
    _mbNM.getNormalMatrix(matrix); _mbC.set(color);
    const base = this.v;
    for (let k = 0; k < P.count; k++) {
      _mbV.fromBufferAttribute(P, k).applyMatrix4(matrix);
      this.p.push(_mbV.x, _mbV.y, _mbV.z);
      _mbN.fromBufferAttribute(N, k).applyMatrix3(_mbNM).normalize();
      this.n.push(_mbN.x, _mbN.y, _mbN.z);
      const sh = 1 - shade * (0.55 - 0.55 * _mbN.y);
      this.c.push(_mbC.r * sh, _mbC.g * sh, _mbC.b * sh);
    }
    if (I) for (let k = 0; k < I.count; k++) this.i.push(base + I.getX(k));
    else for (let k = 0; k < P.count; k++) this.i.push(base + k);
    this.v += P.count;
    return this;
  }
  add(geo, color, x = 0, y = 0, z = 0, rx = 0, ry = 0, rz = 0, sx = 1, sy = 1, sz = 1, shade = 0.2) {
    _mbQ.setFromEuler(_mbE.set(rx, ry, rz));
    return this.addMatrix(geo, color, _mbM.compose(_mbV.set(x, y, z), _mbQ, _mbS.set(sx, sy, sz)), shade);
  }
  box(sx, sy, sz, color, x, y, z, rx = 0, ry = 0, rz = 0, shade = 0.2) {
    return this.add(UNIT_BOX, color, x, y, z, rx, ry, rz, sx, sy, sz, shade);
  }
  cyl(rTop, rBot, h, seg, color, x, y, z, rx = 0, ry = 0, rz = 0, shade = 0.2) {
    return this.add(new THREE.CylinderGeometry(rTop, rBot, h, seg), color, x, y, z, rx, ry, rz, 1, 1, 1, shade);
  }
  tube(a, b, r, color, seg = 6, shade = 0.2) {
    _mbDir.set(b[0] - a[0], b[1] - a[1], b[2] - a[2]);
    const len = _mbDir.length();
    _mbQ.setFromUnitVectors(_mbUp, _mbDir.normalize());
    _mbM.compose(_mbV.set((a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2), _mbQ, _mbS.set(1, 1, 1));
    return this.addMatrix(new THREE.CylinderGeometry(r, r, len, seg, 1, true), color, _mbM, shade);
  }
  build() {
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(this.p, 3));
    g.setAttribute('normal', new THREE.Float32BufferAttribute(this.n, 3));
    g.setAttribute('color', new THREE.Float32BufferAttribute(this.c, 3));
    g.setIndex(this.i);
    g.computeBoundingSphere();
    return g;
  }
}

/* Low-poly street props: plastic chairs (tinted), chai tables, fruit crates (tinted), potted plants and parked bicycles (tinted).
   All are origin-at-ground, +Z forward; tinted ones have near-white vertex colours so instanceColor supplies the colour. */
function makeStreetPropPrefabs() {
  const P = {};
  // --- plastic monobloc chair
  {
    const b = new MeshBuilder(), C = 0xffffff;
    b.box(0.44, 0.045, 0.42, C, 0, 0.45, 0, 0, 0, 0, 0.14);
    b.box(0.44, 0.34, 0.045, C, 0, 0.72, -0.19, -0.1, 0, 0, 0.14);
    for (const sx of [-1, 1]) for (const sz of [-1, 1]) b.box(0.045, 0.45, 0.045, C, sx * 0.18, 0.225, sz * 0.16, -sz * 0.06, 0, sx * 0.04, 0.22);
    P.chair = b.build();
  }
  // --- round chai table with a kettle and cups
  {
    const b = new MeshBuilder();
    b.cyl(0.43, 0.43, 0.045, 14, 0x7a5a3c, 0, 0.742, 0, 0, 0, 0, 0.16);
    b.cyl(0.445, 0.445, 0.022, 14, 0x8e6c48, 0, 0.712, 0, 0, 0, 0, 0.22);
    b.cyl(0.045, 0.06, 0.7, 8, 0x3f454c, 0, 0.355, 0, 0, 0, 0, 0.15);
    b.cyl(0.24, 0.27, 0.035, 12, 0x3a4047, 0, 0.018, 0, 0, 0, 0, 0.2);
    const kx = -0.13, kz = 0.06, ky = 0.78;
    b.add(new THREE.SphereGeometry(0.1, 10, 7), 0x9aa0a6, kx, ky + 0.08, kz, 0, 0, 0, 1, 0.85, 1, 0.2);
    b.cyl(0.045, 0.06, 0.04, 8, 0x8a9096, kx, ky + 0.168, kz, 0, 0, 0, 0.18);
    b.tube([kx + 0.05, ky + 0.075, kz], [kx + 0.2, ky + 0.13, kz + 0.05], 0.018, 0x9aa0a6, 5);
    b.tube([kx + 0.2, ky + 0.13, kz + 0.05], [kx + 0.235, ky + 0.155, kz + 0.058], 0.012, 0x9aa0a6, 5);
    for (const [cx, cz] of [[0.14, 0.1], [0.05, -0.15], [0.22, -0.08]]) b.cyl(0.042, 0.033, 0.065, 8, 0xe0d8c6, cx, 0.797, cz, 0, 0, 0, 0.18);
    P.table = b.build();
  }
  // --- slatted plastic fruit crate
  {
    const b = new MeshBuilder(), C = 0xffffff, RIM = 0xf4f4f4;
    b.box(0.5, 0.025, 0.34, 0xdcdcdc, 0, 0.0125, 0, 0, 0, 0, 0.22);
    for (const z of [-0.17, 0.17]) { b.box(0.52, 0.1, 0.022, C, 0, 0.09, z, 0, 0, 0, 0.2); b.box(0.52, 0.1, 0.022, C, 0, 0.22, z, 0, 0, 0, 0.2); }
    for (const x of [-0.25, 0.25]) { b.box(0.022, 0.1, 0.34, C, x, 0.09, 0, 0, 0, 0, 0.2); b.box(0.022, 0.1, 0.34, C, x, 0.22, 0, 0, 0, 0, 0.2); }
    for (const z of [-0.17, 0.17]) b.box(0.56, 0.035, 0.04, RIM, 0, 0.3, z, 0, 0, 0, 0.12);
    for (const x of [-0.25, 0.25]) b.box(0.04, 0.035, 0.36, RIM, x, 0.3, 0, 0, 0, 0, 0.12);
    P.crate = b.build();
  }
  // --- terracotta pot with saucer (foliage is a separate leaf-card field sharing LEAF_MAT)
  {
    const b = new MeshBuilder();
    b.cyl(0.19, 0.19, 0.025, 9, 0x6e3b28, 0, 0.0125, 0, 0, 0, 0, 0.2);
    b.cyl(0.21, 0.145, 0.32, 9, 0x8f5038, 0, 0.18, 0, 0, 0, 0, 0.2);
    b.cyl(0.225, 0.215, 0.07, 9, 0x9a5840, 0, 0.355, 0, 0, 0, 0, 0.16);
    b.cyl(0.185, 0.185, 0.02, 9, 0x261c14, 0, 0.393, 0, 0, 0, 0, 0.1);
    P.pot = b.build();
    const leaves = foliageGeo(20, 0.27, 37);
    leaves.scale(0.5, 0.42, 0.5); leaves.translate(0, 0.78, 0);
    P.leaves = leaves;
  }
  // --- parked bicycle
  {
    const b = new MeshBuilder(), dark = 0x0e0f12, metal = 0x9298a0, white = 0xffffff;
    for (const az of [-0.52, 0.52]) {
      b.add(new THREE.TorusGeometry(0.315, 0.024, 5, 16), dark, 0, 0.344, az, 0, Math.PI / 2, 0, 1, 1, 1, 0.12);
      b.add(new THREE.TorusGeometry(0.265, 0.012, 4, 14), 0x8a8f96, 0, 0.344, az, 0, Math.PI / 2, 0, 1, 1, 1, 0.16);
      for (let k = 0; k < 4; k++) { const a = k * Math.PI / 4, dy = Math.cos(a) * 0.26, dz = Math.sin(a) * 0.26; b.tube([0, 0.344 - dy, az - dz], [0, 0.344 + dy, az + dz], 0.0055, 0x7d838a, 4); }
      b.add(new THREE.CylinderGeometry(0.035, 0.035, 0.14, 6), 0x5f656c, 0, 0.344, az, 0, 0, Math.PI / 2, 1, 1, 1, 0.15);
    }
    const BB = [0, 0.30, -0.04], ST = [0, 0.86, -0.20], HT = [0, 0.87, 0.38], HB = [0, 0.68, 0.43];
    b.tube(BB, ST, 0.021, white, 6); b.tube(ST, HT, 0.022, white, 6); b.tube(HB, BB, 0.024, white, 6); b.tube(HT, HB, 0.028, white, 6); b.tube(HB, [0, 0.344, 0.52], 0.021, white, 6);
    for (const x of [-1, 1]) { b.tube([x * 0.03, 0.86, -0.20], [x * 0.05, 0.344, -0.52], 0.012, white, 5); b.tube([x * 0.035, 0.30, -0.04], [x * 0.05, 0.344, -0.52], 0.013, white, 5); }
    b.tube([0, 0.86, -0.2], [0, 0.94, -0.22], 0.017, metal, 6);
    b.add(new THREE.SphereGeometry(0.09, 8, 5), dark, 0, 0.965, -0.23, 0, 0, 0, 0.8, 0.42, 1.65, 0.25);
    b.tube([0, 0.87, 0.38], [0, 1.0, 0.4], 0.018, metal, 6);
    b.tube([-0.23, 1.0, 0.4], [0.23, 1.0, 0.4], 0.016, metal, 6);
    for (const x of [-1, 1]) b.tube([x * 0.17, 1.0, 0.4], [x * 0.25, 1.0, 0.4], 0.022, dark, 6);
    b.tube([-0.1, 0.3, -0.04], [0.1, 0.3, -0.04], 0.017, metal, 6);
    b.add(new THREE.CylinderGeometry(0.09, 0.09, 0.012, 10), 0x5c6268, 0.075, 0.3, -0.04, 0, 0, Math.PI / 2, 1, 1, 1, 0.2);
    P.bike = b.build();
  }
  return P;
}
