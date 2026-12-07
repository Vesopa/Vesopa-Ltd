// Renders the café's own 3D food pictures into ../photos/*.webp.
//   node allsportcatering_website/render/render.js
// Uses the pre-installed Playwright Chromium (software WebGL) and the repo's
// three.js r128 copy; needs python3 with Pillow to write WebP.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

const HERE = __dirname;
const OUT = path.join(HERE, '..', 'photos');
const THREE_JS = path.join(HERE, '..', '..', '..', 'vesopasoftware', 'site', 'js', 'vendor', 'three.min.js');
const NAMES = process.argv.slice(2).length ? process.argv.slice(2) : ['burger', 'breakfast', 'pie', 'chips', 'coffee'];

(async () => {
  const b = await chromium.launch({ args: ['--use-gl=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'] });
  const p = await b.newPage();
  p.on('pageerror', e => console.error('page error:', e.message));
  await p.route('**/three.min.js', r => r.fulfill({ body: fs.readFileSync(THREE_JS), contentType: 'application/javascript' }));
  await p.goto('file://' + path.join(HERE, 'scenes.html'));
  fs.mkdirSync(OUT, { recursive: true });
  for (const n of NAMES) {
    const url = await p.evaluate(name => window.renderScene(name), n);
    const png = path.join(OUT, n + '.png');
    fs.writeFileSync(png, Buffer.from(url.split(',')[1], 'base64'));
    execFileSync('python3', ['-c',
      'import sys;from PIL import Image;im=Image.open(sys.argv[1]).convert("RGB").resize((560,700),Image.LANCZOS);im.save(sys.argv[2],"WEBP",quality=78)',
      png, path.join(OUT, n + '.webp')]);
    fs.unlinkSync(png);
    console.log('rendered', n);
  }
  await b.close();
})();
