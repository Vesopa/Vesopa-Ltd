/**
 * The three Alexa skills' files, written from one voice model (owner,
 * 2026-12-23: "Alexa open Customer Display, Alexa open Kitchen Display, Alexa
 * open Display Music"). Amazon gives a skill one spoken name, so each name is a
 * skill of its own; all three talk to the same address and understand the same
 * words.
 *
 *   vesopa-play/       "customer display", the skill called Vesopa Play
 *   kitchen-display/   "kitchen display"
 *   display-music/     "display music", and with-spotify-voice/ for when music
 *                      by voice is on (ALEXA_SPOTIFY_VOICE)
 *
 * To change what people can say, edit
 * vesopa-play/skill-package/interactionModels/custom/en-GB.json, then
 *
 *   node vesopa_server/alexa/make-skills.js
 *
 * and paste each changed file into its skill in Amazon's console. The test
 * (test/play-alexa.test.js) fails while a file differs from what this makes.
 */
'use strict';

const fs = require('fs');
const path = require('path');

const at = (...p) => path.join(__dirname, ...p);
const read = (...p) => JSON.parse(fs.readFileSync(at(...p), 'utf8'));
const copy = (x) => JSON.parse(JSON.stringify(x));
const LOCALES = ['en-GB', 'en-US'];
const MODEL = 'skill-package/interactionModels/custom';

const NAMES = { 'vesopa-play': 'customer display', 'kitchen-display': 'kitchen display', 'display-music': 'display music' };

// "Alexa, ask Display Music what's next" means the next song, not the next
// order. Asked for by the word "order" it still answers.
const NOT_IN_MUSIC = ["what's next", 'what is next', 'what do I make next', 'what should I cook next'];

/** One skill's voice model. */
function model(skill, { voiceMusic = false } = {}) {
  const m = read('vesopa-play', MODEL, 'en-GB.json');
  const l = m.interactionModel.languageModel;
  l.invocationName = NAMES[skill];
  if (skill === 'display-music') for (const i of l.intents) if (i.name === 'NextOrderIntent') i.samples = i.samples.filter((s) => !NOT_IN_MUSIC.includes(s));
  if (voiceMusic) {
    const more = read('display-music/music-by-voice.json');
    l.intents.push(...more.intents);
    l.types.push(...more.types);
  }
  return m;
}

// The store pages of the two newer skills. Vesopa Play's own is written by hand.
const PAGES = {
  'kitchen-display': {
    name: 'Vesopa Kitchen Display',
    summary: 'Your open kitchen orders on an Echo Show, for venues that use Vesopa.',
    description: 'See the open kitchen orders on an Echo Show and mark them ready by touch or by voice. On an Echo with no screen, a bell rings for each new order. For venues that use Vesopa. Link the Echo from Vesopa Go: Vesopa Play, Kitchen Display, Link an Echo with a code.',
    examplePhrases: ['Alexa, open Kitchen Display', 'Alexa, ask Kitchen Display what\'s next', 'Alexa, tell Kitchen Display order 12 is ready'],
    keywords: ['Vesopa', 'kitchen display', 'restaurant', 'orders', 'kitchen'],
    testing: 'Make a link code in Vesopa Go (Vesopa Play > Kitchen Display > Link an Echo), then say: open Kitchen Display, and the six-digit code.',
  },
  'display-music': {
    name: 'Vesopa Display Music',
    summary: 'The song playing in your venue on an Echo Show, with buttons, for venues that use Vesopa.',
    description: 'See the song playing in your venue on an Echo Show, and pause, skip, choose a playlist or change the speaker by touch. For venues that use Vesopa. Link the Echo from Vesopa Go: Vesopa Play, Now playing screen, Link an Echo with a code.',
    examplePhrases: ['Alexa, open Display Music', 'Alexa, ask Display Music to show the music', 'Alexa, ask Display Music for help'],
    keywords: ['Vesopa', 'music', 'now playing', 'restaurant', 'bar'],
    testing: 'Make a link code in Vesopa Go (Vesopa Play > Now playing screen > Link an Echo), then say: open Display Music, and the six-digit code.',
  },
};

function manifest(skill) {
  const m = read('vesopa-play/skill-package/skill.json');
  const { testing, ...page } = PAGES[skill];
  const info = m.manifest.publishingInformation;
  for (const l of LOCALES) Object.assign(info.locales[l], copy(page), { smallIconUri: 'file://assets/images/en-GB_smallIcon.png', largeIconUri: 'file://assets/images/en-GB_largeIcon.png' });
  info.testingInstructions = testing;
  return m;
}

/** Every file this makes: path here -> what it holds. */
function files() {
  const out = {};
  for (const l of LOCALES) {
    for (const skill of Object.keys(NAMES)) out[`${skill}/${MODEL}/${l}.json`] = model(skill);
    out[`display-music/with-spotify-voice/${l}.json`] = model('display-music', { voiceMusic: true });
  }
  for (const skill of Object.keys(PAGES)) out[`${skill}/skill-package/skill.json`] = manifest(skill);
  return out;
}
const text = (json) => `${JSON.stringify(json, null, 2)}\n`;

if (require.main === module) {
  for (const [f, json] of Object.entries(files())) {
    fs.mkdirSync(path.dirname(at(f)), { recursive: true });
    fs.writeFileSync(at(f), text(json));
  }
  for (const skill of Object.keys(PAGES)) {
    const dir = at(skill, 'skill-package/assets/images');
    fs.mkdirSync(dir, { recursive: true });
    for (const i of ['en-GB_smallIcon.png', 'en-GB_largeIcon.png']) fs.copyFileSync(at('vesopa-play/skill-package/assets/images', i), path.join(dir, i));
  }
}

module.exports = { files, text, NAMES };
