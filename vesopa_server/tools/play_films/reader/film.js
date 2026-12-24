// The Vesopa Reader as it lies on the counter of the photograph: itself with its
// lights off, the shadow it throws, and where each of its lights is. reader.py
// puts them on the photograph and makes the film.
import { THREE, buildDevice, studioEnv } from 'reader-design';
const halton = (i, b) => { let f = 1, r = 0; while (i) { f /= b; r += f * (i % b); i = Math.floor(i / b); } return r; };
const R4 = [5.2, 10.4, 15.6, 20.8], ANGLE = (39 * Math.PI) / 180; // the design's four waves

/** The four waves, each a mesh of its own, so each can light up by itself. */
function splitWaves(dev, material) {
  const old = dev.front.children.find((g) => g.isGroup && g.children.length === 1 && g.children[0].material === dev.M.lime && Math.abs(g.position.y - 31.4) < 0.01);
  const src = old.children[0].geometry.attributes.position, mid = (R4[0] * Math.cos(ANGLE) + R4[3]) / 2, by = [[], [], [], []];
  for (let i = 0; i < src.count; i += 3) { // a triangle belongs to the wave whose radius it is nearest
    let x = 0, y = 0; for (let k = 0; k < 3; k++) { x += src.getX(i + k) / 3; y += src.getY(i + k) / 3; }
    const d = Math.hypot(x + mid, y); let w = 0; R4.forEach((q, n) => { if (Math.abs(q - d) < Math.abs(R4[w] - d)) w = n; });
    for (let k = 0; k < 3; k++) by[w].push(src.getX(i + k), src.getY(i + k), 0);
  }
  old.remove(old.children[0]);
  return by.map((p) => { const g = new THREE.BufferGeometry(); g.setAttribute('position', new THREE.Float32BufferAttribute(p, 3)); g.computeVertexNormals(); const m = new THREE.Mesh(g, material.clone()); old.add(m); return m; });
}

window.renderReader = async (o) => {
  const { w: W, h: H } = o, canvas = document.createElement('canvas'), R = new THREE.WebGLRenderer({ canvas, alpha: true, antialias: false, preserveDrawingBuffer: true, premultipliedAlpha: false });
  R.setPixelRatio(1); R.setSize(W, H); R.toneMapping = THREE.NoToneMapping; R.shadowMap.enabled = true; R.shadowMap.type = THREE.BasicShadowMap; R.setClearColor(0, 0);
  const scene = new THREE.Scene(), dev = buildDevice(), M = dev.M; scene.add(dev.root); dev.root.rotation.z = (o.turn * Math.PI) / 180;
  const env = studioEnv(R, 0.1); scene.environment = env; scene.environmentIntensity = o.env; M.body.color.set(0x090a08);
  const waves = splitWaves(dev, new THREE.MeshStandardMaterial({ color: 0x6f8512, roughness: 0.5 })), line = dev.front.children.find((m) => m.isMesh && m.material === M.glow);
  const bars = dev.front.children.filter((g) => g.isGroup && g.children[0].material === M.glow).map((g) => g.children[0]); M.glow.emissiveIntensity = 0; M.glow.color.set(0x55680f);
  const lamps = [...waves.map((m) => [m]), [line], bars];
  const ground = new THREE.Mesh(new THREE.PlaneGeometry(4000, 4000), new THREE.MeshLambertMaterial({ color: 0xffffff })); ground.position.z = -5.02; ground.receiveShadow = true;
  // The camera of the photograph: 55 degrees down. mm says how many pixels a millimetre is, at says where on the picture the reader lies.
  const el = (o.down * Math.PI) / 180, fov = 16, dist = H / 2 / o.mm / Math.tan((fov * Math.PI) / 360), cam = new THREE.PerspectiveCamera(fov, W / H, 40, 4000); cam.up.set(0, 0, 1);
  cam.position.set(0, -Math.cos(el) * dist, Math.sin(el) * dist); cam.lookAt(0, 0, 0); const ox = W / 2 - o.at[0], oy = H / 2 - o.at[1];
  const lamp = (sm) => { const l = new THREE.DirectionalLight(0xffffff, 1); l.castShadow = true; l.shadow.mapSize.set(sm, sm); const c = l.shadow.camera; c.left = c.bottom = -95; c.right = c.top = 95; c.near = 1; c.far = 700; l.shadow.bias = -0.0006; l.shadow.normalBias = 0.12; scene.add(l, l.target); return l; };
  const key = lamp(1024), dome = lamp(512), kd = new THREE.Vector3(...o.light).normalize(), ku = new THREE.Vector3(0, 0, 1).cross(kd).normalize(), kv = kd.clone().cross(ku);
  const rt = (t, d) => new THREE.WebGLRenderTarget(W, H, { type: t, depthBuffer: d }), pass = rt(THREE.HalfFloatType, true), sum = rt(THREE.FloatType, false);
  const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2)), qs = new THREE.Scene(), qc = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1); quad.frustumCulled = false; qs.add(quad); const vs = 'varying vec2 v; void main(){v=uv;gl_Position=vec4(position.xy,0.,1.);}';
  const add = new THREE.ShaderMaterial({ uniforms: { t: { value: pass.texture } }, vertexShader: vs, fragmentShader: 'uniform sampler2D t;varying vec2 v;void main(){gl_FragColor=min(texture2D(t,v),vec4(12.));}', blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor, blendEquation: THREE.AddEquation, depthTest: false, depthWrite: false, transparent: true });
  const out = new THREE.ShaderMaterial({ uniforms: { t: { value: sum.texture }, n: { value: 1 }, raw: { value: 0 } }, vertexShader: vs, depthTest: false, blending: THREE.NoBlending, transparent: true,
    fragmentShader: `uniform sampler2D t;uniform float n,raw;varying vec2 v;vec3 srgb(vec3 c){return mix(c*12.92,1.055*pow(max(c,0.),vec3(1./2.4))-.055,step(.0031308,c));}
    void main(){vec4 c=texture2D(t,v)/n;float a=clamp(c.a,0.,1.);if(raw>.5){gl_FragColor=vec4(clamp(c.rgb*raw,0.,1.),1.);return;}vec3 k=a>0.?c.rgb/a:vec3(0.);gl_FragColor=vec4(clamp(srgb(k),0.,1.),a);}` });
  /** The scene as it is now, averaged over n passes. raw: straight numbers and no see-through. */
  const shoot = async (n, raw = 0) => {
    R.setRenderTarget(sum); R.setClearColor(0, 0); R.autoClear = true; R.clear();
    for (let i = 0; i < n; i++) {
      cam.setViewOffset(W, H, ox + (halton(i + 1, 2) - 0.5) * 1.2, oy + (halton(i + 1, 3) - 0.5) * 1.2, W, H);
      const a = halton(i + 1, 5) * 6.2832, r = Math.sqrt(halton(i + 1, 7)) * o.soft, u = halton(i + 1, 11), p = halton(i + 1, 13) * 6.2832, c = Math.sqrt(1 - u * 0.95), s = Math.sqrt(1 - c * c);
      key.position.copy(kd).addScaledVector(ku, r * Math.cos(a)).addScaledVector(kv, r * Math.sin(a)).normalize().multiplyScalar(350); dome.position.set(s * Math.cos(p), s * Math.sin(p), c).multiplyScalar(350);
      R.autoClear = true; R.setRenderTarget(pass); R.render(scene, cam); quad.material = add; R.autoClear = false; R.setRenderTarget(sum); R.render(qs, qc);
      if (i % 4 === 3) { R.getContext().finish(); await new Promise((f) => setTimeout(f)); }
    }
    out.uniforms.n.value = n; out.uniforms.raw.value = raw; quad.material = out; R.setRenderTarget(null); R.autoClear = true; R.clear(); R.render(qs, qc); return canvas.toDataURL('image/png');
  };
  key.color.set(o.warm); key.intensity = o.key; dome.color.set(o.warm); dome.intensity = o.dome; const reader = await shoot(o.passes);
  // Its shadow: a white counter with the reader itself not drawn. Lambert gives back light/pi per lamp.
  key.color.set(0xffffff); dome.color.set(0xffffff); key.intensity = o.shade * Math.PI / kd.z; dome.intensity = (1 - o.shade) * Math.PI * 1.35; scene.environment = null; scene.add(ground);
  const keep = new Map(); dev.root.traverse((m) => { if (m.isMesh) { keep.set(m, m.material); m.material = new THREE.MeshBasicMaterial({ colorWrite: false, depthWrite: false }); } }); const shadow = await shoot(o.passes, 0.8);
  // Its lights, one picture each: white where that light is.
  scene.remove(ground); const black = new THREE.MeshBasicMaterial({ color: 0 }), white = new THREE.MeshBasicMaterial({ color: 0xffffff }), masks = [];
  for (const l of lamps) { dev.root.traverse((m) => { if (m.isMesh) m.material = l.includes(m) ? white : black; }); masks.push(await shoot(12, 1)); }
  R.dispose(); return { reader, shadow, masks };
};
window.ready = true;
