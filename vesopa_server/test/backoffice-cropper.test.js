/**
 * The back office image cropper's geometry.
 *
 * The bug these were written for: the zoom slider bottomed out at *cover* —
 * the shortest side filling the frame — so a picture could only ever be
 * cropped, never fitted. A tall bottle shot lost its top and bottom and there
 * was no way to get them back, which is what "the images are too zoomed in"
 * actually meant. The floor was in the wrong place, not the zoom.
 *
 * No DOM and no canvas here: the arithmetic is lifted out of public/app.js and
 * run on its own, the same trick backoffice-kitchen-ui.test.js uses on the
 * editors. Everything below the crop helpers in that file is DOM; everything in
 * them is numbers.
 */

const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

/**
 * app.js, with its line endings normalised.
 *
 * `lift` below finds the end of a function by looking for a line containing
 * only `}`, spelled as a newline, a brace and a newline. On a Windows checkout
 * with `core.autocrlf=true` — the default, and what a fresh clone gets — every
 * line ends with a carriage return first, so that never matches and the whole
 * suite stopped on "could not find the end of cropGeometry" before reaching
 * anything else.
 *
 * Nothing was ever wrong with app.js: it is LF in the repository and converted
 * on the way out. Reading it the same way on every platform is the fix.
 */
const source = fs
  .readFileSync(path.join(__dirname, '..', 'public', 'app.js'), 'utf8')
  .replace(/\r\n/g, '\n');

/** Lift a named function, and whatever follows it, into a bare context. */
function lift(names) {
  const context = { Math };
  vm.createContext(context);
  for (const name of names) {
    const from = source.indexOf(`function ${name}(`);
    assert.ok(from > 0, `${name} not found in public/app.js`);
    // Up to the blank line before the next top-level comment or function.
    const rest = source.slice(from);
    const end = rest.indexOf('\n}\n');
    assert.ok(end > 0, `could not find the end of ${name}`);
    vm.runInContext(rest.slice(0, end + 3), context);
  }
  return context;
}

const {
  cropGeometry,
  clampCropOffset,
  cropRotatedSize,
  cropZoomAt,
  cropRotatePoint,
  cropKeyAction,
  cropWheelFactor,
} = lift([
  'cropGeometry',
  'clampCropOffset',
  'cropRotatedSize',
  'cropZoomAt',
  'cropRotatePoint',
  'cropKeyAction',
  'cropWheelFactor',
]);

// The product tile's frame, from CROP_SHAPES.landscape.
const VIEW_W = 320;
const VIEW_H = 180;

let passed = 0;
function check(name, fn) {
  try {
    fn();
    passed++;
    console.log(`  ok  ${name}`);
  } catch (e) {
    console.log(`FAIL  ${name}\n      ${e.message}`);
    process.exitCode = 1;
  }
}

console.log('Back office cropper\n');

// ---- The floor ------------------------------------------------------------

check('a tall picture can be zoomed out below the frame', () => {
  // A portrait bottle shot in a 16:9 tile — the case from the report.
  const { minZoom } = cropGeometry(1000, 2000, VIEW_W, VIEW_H);
  assert.ok(minZoom < 1, `minZoom was ${minZoom}, so it still cannot fit`);
});

check('zooming fully out shows the whole picture', () => {
  const imgW = 1000;
  const imgH = 2000;
  const { cover, minZoom } = cropGeometry(imgW, imgH, VIEW_W, VIEW_H);

  const scale = cover * minZoom;
  // Both sides inside the frame, give or take a rounding error.
  assert.ok(imgW * scale <= VIEW_W + 0.001, 'the width still overflows');
  assert.ok(imgH * scale <= VIEW_H + 0.001, 'the height still overflows');
  // And one of them touching it — "contain", not "shrunk to nothing".
  assert.ok(
    Math.abs(imgH * scale - VIEW_H) < 0.001 ||
      Math.abs(imgW * scale - VIEW_W) < 0.001,
    'it fits, but with slack on both sides'
  );
});

check('a wide panorama can be zoomed out a long way', () => {
  const { minZoom } = cropGeometry(4000, 1000, VIEW_W, VIEW_H);
  assert.ok(minZoom < 0.5, `minZoom was ${minZoom}`);
});

// The one case where there is genuinely nothing to zoom out to. It must come
// out as exactly 1 rather than as 0.9999-something, or the slider starts a
// hair below its own default and the picture looks subtly inset.
check('a picture already the frame’s shape has no room to zoom out', () => {
  const { minZoom } = cropGeometry(1600, 900, VIEW_W, VIEW_H);
  assert.strictEqual(minZoom, 1);
});

check('a square picture in a square frame is the same', () => {
  const { minZoom } = cropGeometry(512, 512, 320, 320);
  assert.strictEqual(minZoom, 1);
});

// ---- Cover still means cover ---------------------------------------------

// The default has not moved. Zoom 1 is still "fill the frame", so a manager who
// never touches the slider gets exactly the crop they got before this changed.
check('zoom 1 still fills the frame, on any shape', () => {
  for (const [w, h] of [[1000, 2000], [4000, 1000], [512, 512], [1600, 900]]) {
    const { cover } = cropGeometry(w, h, VIEW_W, VIEW_H);
    assert.ok(
      w * cover >= VIEW_W - 0.001 && h * cover >= VIEW_H - 0.001,
      `${w}x${h} left a gap at zoom 1`
    );
  }
});

// ---- Where it sits --------------------------------------------------------

check('a picture larger than the frame is pinned to it', () => {
  // Drawn 400 wide in a 320 frame, dragged 60px right: not allowed to expose
  // the left edge, so it pins at 0.
  assert.strictEqual(clampCropOffset(400, VIEW_W, 60), 0);
  // Dragged far left: pins at the right edge instead.
  assert.strictEqual(clampCropOffset(400, VIEW_W, -500), -80);
  // Somewhere legitimate in between is left alone.
  assert.strictEqual(clampCropOffset(400, VIEW_W, -40), -40);
});

check('a picture smaller than the frame is centred, not cornered', () => {
  // 200 wide in a 320 frame leaves 120 of clear space, half either side —
  // whatever the drag said. Before this, the old rule clamped it to 0 and the
  // fitted picture sat against the left edge looking like a bug.
  assert.strictEqual(clampCropOffset(200, VIEW_W, -999), 60);
  assert.strictEqual(clampCropOffset(200, VIEW_W, 999), 60);
  assert.strictEqual(clampCropOffset(200, VIEW_W, 0), 60);
});

check('a picture exactly the frame’s size sits flush', () => {
  assert.strictEqual(clampCropOffset(VIEW_W, VIEW_W, 37), 0);
});

// ---- Turning it (owner, 2026-12-11: "zoom, pinch, rotate, crop") ---------

check('a quarter turn swaps the sides; a half turn does not', () => {
  assert.deepStrictEqual({ ...cropRotatedSize(1000, 2000, 1) }, { w: 2000, h: 1000 });
  assert.deepStrictEqual({ ...cropRotatedSize(1000, 2000, 2) }, { w: 1000, h: 2000 });
  assert.deepStrictEqual({ ...cropRotatedSize(1000, 2000, 3) }, { w: 2000, h: 1000 });
  // Anticlockwise from upright is three quarters clockwise, not an error.
  assert.deepStrictEqual({ ...cropRotatedSize(1000, 2000, -1) }, { w: 2000, h: 1000 });
});

check('turning a tall picture into a wide frame changes what Fit can do', () => {
  // Upright, a portrait bottle has to zoom well out to fit a 16:9 frame;
  // turned on its side it is nearly the frame's shape already.
  const up = cropRotatedSize(1000, 2000, 0);
  const side = cropRotatedSize(1000, 2000, 1);
  const a = cropGeometry(up.w, up.h, VIEW_W, VIEW_H).minZoom;
  const b = cropGeometry(side.w, side.h, VIEW_W, VIEW_H).minZoom;
  assert.ok(b > a, `upright ${a}, turned ${b}`);
});

check('a quarter turn clockwise moves each corner one corner clockwise', () => {
  const r = (u, v) => ({ ...cropRotatePoint(u, v, 1) });
  assert.deepStrictEqual(r(0, 0), { u: 1, v: 0 }); // top left -> top right
  assert.deepStrictEqual(r(1, 0), { u: 1, v: 1 }); // top right -> bottom right
  assert.deepStrictEqual(r(1, 1), { u: 0, v: 1 }); // bottom right -> bottom left
  assert.deepStrictEqual(r(0.5, 0.5), { u: 0.5, v: 0.5 }); // the middle stays
});

check('turning right then left comes back to the same framing', () => {
  for (const [u, v] of [[0.2, 0.7], [0.9, 0.1], [0.5, 0.5]]) {
    const there = cropRotatePoint(u, v, 1);
    const back = cropRotatePoint(there.u, there.v, -1);
    assert.ok(Math.abs(back.u - u) < 1e-9 && Math.abs(back.v - v) < 1e-9, `${u},${v}`);
  }
});

// ---- Zooming about a point (wheel at the pointer, pinch at the fingers) --

check('the point under the fingers stays under them while zooming', () => {
  // A picture drawn from x = -40, its pixel at frame x 100 under a finger.
  const off = -40;
  const focus = 100;
  const scale = 2;
  const pictureX = (focus - off) / scale; // which pixel of the picture is there
  const ratio = 1.5;
  const next = cropZoomAt(off, focus, ratio);
  const after = (focus - next) / (scale * ratio);
  assert.ok(Math.abs(after - pictureX) < 1e-9, `${after} vs ${pictureX}`);
});

check('zooming by 1 leaves the picture where it was', () => {
  assert.strictEqual(cropZoomAt(-37, 120, 1), -37);
});

check('a wheel notch in and the same notch out come back to the start', () => {
  const zin = cropWheelFactor(-100, 0, false);
  const zout = cropWheelFactor(100, 0, false);
  assert.ok(zin > 1 && zout < 1);
  assert.ok(Math.abs(zin * zout - 1) < 1e-12);
});

check('a wheel counted in lines zooms like one counted in pixels', () => {
  assert.ok(Math.abs(cropWheelFactor(3, 1, false) - cropWheelFactor(48, 0, false)) < 1e-12);
});

check('a trackpad pinch (Ctrl + wheel) zooms more per pixel than a wheel', () => {
  assert.ok(cropWheelFactor(-10, 0, true) > cropWheelFactor(-10, 0, false));
});

check('one huge wheel event cannot fling the zoom', () => {
  assert.ok(cropWheelFactor(-100000, 0, false) < 1.25);
});

// ---- Keys -----------------------------------------------------------------

check('arrows move the picture, further with Shift', () => {
  assert.deepStrictEqual([...cropKeyAction('ArrowLeft', false).pan], [10, 0]);
  assert.deepStrictEqual([...cropKeyAction('ArrowDown', true).pan], [0, -40]);
});

check('plus and minus zoom; R and Shift+R turn opposite ways; 0 resets', () => {
  assert.ok(cropKeyAction('+', false).zoom > 1);
  assert.ok(cropKeyAction('=', false).zoom > 1);
  assert.ok(cropKeyAction('-', false).zoom < 1);
  assert.strictEqual(cropKeyAction('r', false).rotate, 1);
  assert.strictEqual(cropKeyAction('R', true).rotate, -1);
  assert.strictEqual(cropKeyAction('0', false).reset, true);
  assert.strictEqual(cropKeyAction('x', false), null);
});

console.log(`\n${passed} checks passed`);
