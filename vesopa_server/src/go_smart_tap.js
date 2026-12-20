'use strict';

/**
 * Google Wallet Smart Tap for Vesopa Go on Android (owner, 2026-12-20:
 * "smarttap means Google wallet tap would be used here").
 *
 * A Go phone reads a member's Google Wallet card by NFC the way a certified
 * Smart Tap reader does (Google's Apache-2.0 sample terminal,
 * google-pay/smart-tap-sample-app): it signs the session with Vesopa
 * Software Ltd's Smart Tap key and decrypts the card's
 * smartTapRedemptionValue, which wallet_google.js sets to the card number.
 *
 * The key is issuer-wide (Google Pay & Wallet Console, Smart Tap: key version
 * 1, Collector ID 55414480), so every commissioned Go device gets it; Go keeps
 * it in Android's Keystore-backed storage. What it unlocks is the card number,
 * which the card's own QR already shows.
 *
 * .env (set by Back office - patch, settings google-smart-tap):
 *   GOOGLE_SMART_TAP_KEY            the private key: PEM, PEM with \n escaped,
 *                                   or base64 of PKCS#8 DER
 *   GOOGLE_SMART_TAP_KEY_VERSION    default 1
 *   GOOGLE_SMART_TAP_COLLECTOR_ID   default 55414480
 */

const crypto = require('crypto');

const DEFAULT_COLLECTOR_ID = 55414480;

/** The private key as base64 PKCS#8 DER, or null if unset or not a P-256 key. */
function pkcs8Of(raw) {
  const text = String(raw || '').trim();
  if (!text) return null;
  const tries = [];
  const pem = text.includes('\\n') ? text.replace(/\\n/g, '\n') : text;
  if (pem.includes('-----BEGIN')) tries.push({ key: pem, format: 'pem' });
  else {
    const bytes = Buffer.from(text.replace(/\s+/g, ''), 'base64');
    const decoded = bytes.toString('utf8');
    if (decoded.includes('-----BEGIN')) tries.push({ key: decoded, format: 'pem' });
    tries.push({ key: bytes, format: 'der', type: 'pkcs8' });
    tries.push({ key: bytes, format: 'der', type: 'sec1' });
  }
  for (const t of tries) {
    try {
      const key = crypto.createPrivateKey(t);
      if (key.asymmetricKeyType !== 'ec' || key.asymmetricKeyDetails?.namedCurve !== 'prime256v1') continue;
      return key.export({ format: 'der', type: 'pkcs8' }).toString('base64');
    } catch { /* next form */ }
  }
  return null;
}

/** The public half, base64 SPKI DER (what was uploaded to Google). */
function publicOf(pkcs8b64) {
  const key = crypto.createPrivateKey({ key: Buffer.from(pkcs8b64, 'base64'), format: 'der', type: 'pkcs8' });
  return crypto.createPublicKey(key).export({ format: 'der', type: 'spki' }).toString('base64');
}

function readConfig(env = process.env) {
  const key = pkcs8Of(env.GOOGLE_SMART_TAP_KEY);
  const keyVersion = Number.parseInt(env.GOOGLE_SMART_TAP_KEY_VERSION || '1', 10);
  const collectorId = Number.parseInt(env.GOOGLE_SMART_TAP_COLLECTOR_ID || String(DEFAULT_COLLECTOR_ID), 10);
  const ok = Boolean(key) && keyVersion > 0 && keyVersion < 2 ** 32 && collectorId > 0 && collectorId < 2 ** 32;
  return ok ? { enabled: true, key, keyVersion, collectorId, publicKey: publicOf(key) } : { enabled: false };
}

function goSmartTapRoutes({ secret, env = process.env }) {
  // Here, not at the top: the key helpers above also run on the GitHub runner
  // (Back office - patch, settings google-smart-tap), which has no node_modules.
  const express = require('express');
  const { requireTerminal } = require('./auth');
  const router = express.Router();
  const terminal = requireTerminal(secret);
  const config = readConfig(env);

  router.get('/api/go/smart-tap', terminal, (req, res) => {
    res.set('Cache-Control', 'no-store');
    if (!config.enabled) return res.json({ enabled: false });
    res.json({
      enabled: true,
      collectorId: config.collectorId,
      keyVersion: config.keyVersion,
      key: config.key,
    });
  });
  return router;
}

module.exports = { goSmartTapRoutes, readConfig, pkcs8Of, publicOf, DEFAULT_COLLECTOR_ID };
