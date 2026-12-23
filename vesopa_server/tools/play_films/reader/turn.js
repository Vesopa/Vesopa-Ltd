// "Turn it in 3D" on play.vesopa.com: the reader in the film's place, turned with
// a finger, the mouse or the arrow keys. Fetched only when the button is pressed,
// and it draws only while something moves. window.vesopaReader3d(canvas) -> { stop }
import { THREE, buildDevice, studioEnv } from 'reader-design';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';

window.vesopaReader3d = (canvas) => {
  const box = canvas.parentElement, R = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true });
  R.toneMapping = THREE.NoToneMapping; R.setPixelRatio(Math.min(devicePixelRatio || 1, 2));
  const scene = new THREE.Scene(), dev = buildDevice(); scene.add(dev.root); scene.environment = studioEnv(R, 0.6); scene.environmentIntensity = 0.8;
  dev.M.body.normalMap = null; dev.M.body.color.set(0x1b1e18); dev.M.dim.color.set(0x9aa08f); dev.M.glow.emissiveIntensity = 1.3; dev.M.lime.emissive.set(0xa5c715); dev.M.lime.emissiveIntensity = 0.55;
  const key = new THREE.DirectionalLight(0xfff1dc, 2.1); scene.add(key, key.target);
  const cam = new THREE.PerspectiveCamera(24, 1, 20, 2500), ctl = new OrbitControls(cam, canvas);
  ctl.enablePan = ctl.enableZoom = false; ctl.enableDamping = true; ctl.dampingFactor = 0.08; ctl.rotateSpeed = 0.9;
  canvas.style.touchAction = 'pan-y'; // up and down still scrolls the page on a phone
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches, REST = [1.79, 0.46]; let far = 400, due = 0, over = false, came = performance.now();
  const put = (phi, theta) => cam.position.setFromSpherical(new THREE.Spherical(far, phi, theta));
  const ask = () => { if (!due && !over) due = requestAnimationFrame(draw); };
  function draw(now) {
    due = 0; const k = came === null ? 1 : still ? 1 : Math.min(1, (now - came) / 1100);
    if (came !== null) { const e = 1 - (1 - k) ** 3; put(REST[0], REST[1] - 1.5 * (1 - e)); if (k === 1) came = null; }
    const moved = ctl.update(); key.position.copy(cam.position).normalize().multiplyScalar(300).add(new THREE.Vector3(-150, 170, 60)); // the lamp stays with the viewer
    R.render(scene, cam); if (moved || came !== null) ask();
  }
  const size = () => { const w = box.clientWidth, h = box.clientHeight; if (!w || !h) return; R.setSize(w, h, false); cam.aspect = w / h; cam.updateProjectionMatrix(); const t = Math.tan((cam.fov * Math.PI) / 360); far = Math.max(66 / t, 41 / t / cam.aspect) * 1.16; if (came === null) cam.position.setLength(far); ask(); };
  const from = () => { came = null; canvas.dispatchEvent(new Event('turned')); };
  ctl.addEventListener('change', ask); canvas.addEventListener('pointerdown', () => { from(); ask(); });
  canvas.addEventListener('keydown', (e) => {
    const s = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[e.key]; if (!s) return; e.preventDefault(); from();
    const p = new THREE.Spherical().setFromVector3(cam.position); put(Math.min(3, Math.max(0.15, p.phi + s[1] * 0.12)), p.theta + s[0] * 0.15); ask();
  });
  const ro = new ResizeObserver(size); ro.observe(box); size();
  return { stop() { over = true; cancelAnimationFrame(due); ro.disconnect(); ctl.dispose(); R.dispose(); R.forceContextLoss(); } };
};
