/**
 * Which Alexa skills are ours, and the screen each one opens.
 *
 * ALEXA_SKILL_ID, with commas between:
 *
 *   amzn1.ask.skill.…              accepted, with no screen of its own: it asks
 *   amzn1.ask.skill.…=kitchen      "Alexa, open Kitchen Display" (customer,
 *                                  kitchen or nowplaying)
 *   amzn1.ask.skill.…=kitchen:link ... and account linking is saved for it in
 *                                  Amazon's console
 *
 * The first is the skill called Vesopa Play, which has account linking and is
 * the one "Connect Alexa" enables (alexa_amazon.js). The others link with a
 * six-digit code until they say `:link`: Amazon refuses a whole answer that
 * asks for account linking a skill does not have.
 *
 * Anything that is not an id, or names a screen there is not, is left out, so
 * a placeholder nobody replaced is never accepted.
 */
'use strict';

/** What people say to Alexa for each screen: English in every language. */
const NAMES = { customer: 'Customer Display', kitchen: 'Kitchen Display', nowplaying: 'Display Music' };
const spokenName = (role) => NAMES[role] || (role === 'sounds' ? NAMES.kitchen : NAMES.customer);

function parseSkills(value) {
  return String(value || '').split(',').map((entry, i) => {
    const m = /^\s*(amzn1\.ask\.skill\.[\w-]+)(?:=(\w+)(:link)?)?\s*$/.exec(entry);
    if (!m || (m[2] && !Object.hasOwn(NAMES, m[2]))) return null;
    return { id: m[1], role: m[2] || null, first: i === 0, link: i === 0 || Boolean(m[3]) };
  }).filter(Boolean);
}

module.exports = { parseSkills, spokenName, NAMES };
