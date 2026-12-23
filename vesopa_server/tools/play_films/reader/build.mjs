// The Vesopa Reader on play.vesopa.com, from its design (device.js, spec.js and
// assets/ of the design folder, which is not in this public repository).
//   node build.mjs <design folder> <folder with node_modules: three@0.170, esbuild@0.24> <out>
// writes <out>/film.html (for reader.py) and public/play-assets/home/reader-3d.js.
// Only the outside of the reader is on the site: what is inside the case is cut out here.
import { createRequire } from 'node:module'; import fs from 'node:fs'; import path from 'node:path'; import { fileURLToPath } from 'node:url';
const here = path.dirname(fileURLToPath(import.meta.url)), [design, libs, out] = process.argv.slice(2).map((p) => path.resolve(p));
const esbuild = createRequire(path.join(libs, 'x.js'))('esbuild');
const cut = (s, from, to) => { const a = s.indexOf(from), b = s.indexOf(to); if (a < 0 || b < a) throw new Error(`device.js has changed: ${from}`); return s.slice(0, a) + s.slice(b); };
const outside = {
  name: 'outside', setup(b) {
    b.onResolve({ filter: /^reader-design$/ }, () => ({ path: path.join(design, 'device.js') }));
    b.onLoad({ filter: /[\\/]device\.js$/ }, () => {
      let s = fs.readFileSync(path.join(design, 'device.js'), 'utf8');
      s = cut(s, '  { // NFC board', '  { // USB-C socket'); s = cut(s, '  { // four wires', '  const root = new THREE.Group()');
      return { contents: s, loader: 'js', resolveDir: design };
    });
    b.onLoad({ filter: /[\\/]spec\.js$/ }, () => ({ contents: fs.readFileSync(path.join(design, 'spec.js'), 'utf8').split('// Space each part needs')[0] + 'export const PARTS = {};', loader: 'js' }));
    b.onLoad({ filter: /[\\/]text\.json$/ }, () => { const t = JSON.parse(fs.readFileSync(path.join(design, 'assets', 'text.json'), 'utf8')); return { contents: JSON.stringify(Object.fromEntries(['Tap your pass', 'Pass', 'Wallet', 'Vesopa Reader', 'USB-C 5 V'].map((k) => [k, t[k]]))), loader: 'json' }; });
  },
};
const js = async (f) => (await esbuild.build({ entryPoints: [path.join(here, f)], bundle: true, minify: true, format: 'iife', target: 'es2020', nodePaths: [path.join(libs, 'node_modules')], loader: { '.svg': 'text' }, plugins: [outside], write: false, legalComments: 'none' })).outputFiles[0].text;
fs.mkdirSync(out, { recursive: true });
fs.writeFileSync(path.join(out, 'film.html'), `<!doctype html><meta charset=utf-8><body style="margin:0"><script>${(await js('film.js')).replaceAll('</script', '<\\/script')}</script>`);
if (fs.existsSync(path.join(here, 'turn.js'))) fs.writeFileSync(path.join(here, '../../../public/play-assets/home/reader-3d.js'), '/* The Vesopa Reader in 3D: tools/play_films/reader. three.js: MIT licence, (c) three.js authors */\n' + await js('turn.js'));
