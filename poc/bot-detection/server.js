#!/usr/bin/env node
'use strict';

/**
 * Mock of the Auth0 Embedded Authorize API with Bot Detection (CAPTCHA), for the Auth0.swift proof of concept.
 *
 * It answers `POST /e/authorize` and `POST /oauth/token` like the server does in the "Embedded Bot Detection" design,
 * and serves the web page of the challenge at `/e/captcha`: a page with a button that redirects to the `callback_url`
 * it was opened with, adding `result=success`.
 *
 * Throwaway: it keeps everything in memory, accepts any email, and accepts any password except `wrong`.
 * No dependencies: `node server.js`, then see README.md.
 */

const http = require('node:http');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const CAPTCHA_ACTION = 'action:verify:captcha:v1';
const IDENTIFY_EMAIL = 'action:identify:email:v1';
const VERIFY_PASSWORD = 'action:verify:password:v1';
const CHALLENGE_EMAIL = 'action:challenge:email:v1';
const SCHEMES_NEVER_ALLOWED = new Set(['javascript', 'data', 'vbscript', 'file', 'about', 'blob']);

const DEFAULTS = {
  gate: 'password',      // the step bot detection interrupts: `password` (verify:password) or `identify` (identify:email)
  solvesRequired: 1,     // how many times the page has to be solved before the server is satisfied
  botDetection: true,    // `false`: the tenant has Bot Detection off, so there is never a challenge
  autoSolveMs: 0,        // > 0: the page presses one of its buttons after this many ms (no taps needed)
  autoOutcome: 'success', // which button the page presses by itself: `success` or `failed`
  publicUrl: null,       // base URL used in `href`; by default the one the request came in on
  allowedCallbacks: []   // callback URL prefixes allowed besides the shape the SDK uses by default, like the application's Allowed Callback URLs
};

const random = (bytes = 9) => crypto.randomBytes(bytes).toString('base64url');
const sha256Base64Url = (value) => crypto.createHash('sha256').update(value).digest('base64url');
const escapeHtml = (value) => String(value).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

function createServer(options = {}) {
  const config = { ...DEFAULTS, ...options };
  const sessions = new Map(); // the current `auth_session` of each flow -> the flow
  const codes = new Map();    // `authorization_code` -> what the token exchange must match
  const flows = new Set();
  const log = options.log || (() => {});
  const pageTemplate = fs.readFileSync(path.join(__dirname, 'public', 'captcha.html'), 'utf8');

  // MARK: Helpers

  function sendJson(res, status, body) {
    const text = JSON.stringify(body);
    res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', 'Content-Length': Buffer.byteLength(text) });
    res.end(text);
  }

  function sendHtml(res, status, html) {
    res.writeHead(status, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(html);
  }

  function readBody(req) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      let size = 0;
      req.on('data', (chunk) => {
        size += chunk.length;
        if (size > 64 * 1024) { reject(new Error('body too large')); req.destroy(); return; }
        chunks.push(chunk);
      });
      req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
      req.on('error', reject);
    });
  }

  const baseUrl = (req) => config.publicUrl || `http://${req.headers.host}`;

  /** Gives the flow a new `auth_session`; the one it had before is no longer valid. */
  function rotate(flow) {
    sessions.delete(flow.session);
    flow.session = `sess_${random()}`;
    sessions.set(flow.session, flow);
    return flow.session;
  }

  /** A `403 insufficient_authorization`: the flow is alive, here is the next session and what to do. */
  function continuation(res, flow, next, description) {
    const body = { error: 'insufficient_authorization' };
    if (description) body.error_description = description;
    body.auth_session = rotate(flow);
    body.next = next;
    flow.lastNext = next;
    sendJson(res, 403, body);
  }

  /** The bot detection step: the refused request did not run, and only the challenge is offered. */
  function challenge(req, res, flow, interruptedAction) {
    const captcha = flow.captcha;
    if (!captcha.pending) {
      captcha.pending = true;
      captcha.savedNext = flow.lastNext;       // what to offer again once the challenge is solved
      captcha.interruptedAction = interruptedAction;
    }
    const href = `${baseUrl(req)}/e/captcha?client_id=${encodeURIComponent(flow.clientId)}&challenge_id=${captcha.challengeId}`;
    const body = { error: 'insufficient_authorization', auth_session: rotate(flow),
      next: [{ action: CAPTCHA_ACTION, href, expires_in: 270 }] };
    log(`  -> bot detection: challenge for ${captcha.interruptedAction}, page ${href}`);
    sendJson(res, 403, body);
  }

  const isGated = (action) => config.botDetection
    && ((config.gate === 'identify' && action === IDENTIFY_EMAIL) || (config.gate === 'password' && action === VERIFY_PASSWORD));

  // MARK: POST /e/authorize

  function authorize(req, res, body) {
    if (typeof body.client_id !== 'string' || !body.client_id) {
      return sendJson(res, 400, { error: 'invalid_request', error_description: 'client_id is required' });
    }
    if (body.action === undefined) return initiate(req, res, body);

    const flow = sessions.get(body.auth_session);
    if (!flow || flow.clientId !== body.client_id) {
      log('  -> invalid_grant: unknown, expired or already rotated auth_session');
      return sendJson(res, 400, { error: 'invalid_grant', error_description: 'The auth_session is invalid or expired.' });
    }
    const captcha = flow.captcha;

    if (body.action === CAPTCHA_ACTION) return verifyCaptcha(req, res, flow);

    // While a challenge is pending the session accepts nothing else: the challenge is offered again.
    if (captcha.pending) {
      log(`  -> ${body.action} refused: a challenge is pending`);
      return challenge(req, res, flow, captcha.interruptedAction);
    }
    // Bot detection decides on the gated steps, unless a solved challenge is still valid.
    if (isGated(body.action) && !captcha.clearance) return challenge(req, res, flow, body.action);

    switch (body.action) {
      case IDENTIFY_EMAIL: {
        if (typeof body.email !== 'string' || !body.email.includes('@')) {
          return sendJson(res, 400, { error: 'invalid_request', error_description: 'email is invalid' });
        }
        flow.email = body.email;
        // Identifying does not use up a solved challenge.
        return continuation(res, flow, [{ action: VERIFY_PASSWORD },
          { action: CHALLENGE_EMAIL, index: 0, identifier: body.email }]);
      }
      case VERIFY_PASSWORD: {
        if (typeof body.password !== 'string' || !body.password) {
          return sendJson(res, 400, { error: 'invalid_request', error_description: 'password is required' });
        }
        captcha.clearance = false; // a password attempt uses up the solved challenge, right or wrong
        if (body.password === 'wrong') {
          return continuation(res, flow, [{ action: VERIFY_PASSWORD }], 'invalid_identifier_or_password');
        }
        const code = `code_${random(12)}`;
        codes.set(code, { clientId: flow.clientId, codeChallenge: flow.codeChallenge, email: flow.email });
        sessions.delete(flow.session);
        log('  -> authorization_code issued');
        return sendJson(res, 200, { authorization_code: code });
      }
      default:
        return sendJson(res, 400, { error: 'invalid_request', error_description: `${body.action} is not supported by the mock` });
    }
  }

  function initiate(req, res, body) {
    const capabilities = body.capabilities;
    if (!Array.isArray(capabilities) || typeof body.connection !== 'string'
        || typeof body.code_challenge !== 'string' || body.code_challenge_method !== 'S256') {
      return sendJson(res, 400, { error: 'invalid_request', error_description: 'connection, capabilities and an S256 code_challenge are required' });
    }
    // A tenant with Bot Detection on refuses a client that can't show the challenge.
    if (config.botDetection && !capabilities.includes(CAPTCHA_ACTION)) {
      log('  -> access_denied/no_next_steps: the client did not advertise the captcha capability');
      return sendJson(res, 403, { error: 'access_denied', error_description: 'no_next_steps' });
    }
    const flow = {
      clientId: body.client_id, codeChallenge: body.code_challenge, session: null, email: null,
      lastNext: [{ action: IDENTIFY_EMAIL }],
      captcha: { challengeId: `ch_${random(12)}`, pending: false, cleared: false, clearance: false, solves: 0,
        savedNext: null, interruptedAction: null }
    };
    flows.add(flow);
    continuation(res, flow, flow.lastNext);
  }

  function verifyCaptcha(req, res, flow) {
    const captcha = flow.captcha;
    if (!captcha.pending) {
      return sendJson(res, 400, { error: 'invalid_request', error_description: 'There is no challenge to verify.' });
    }
    // The server doesn't trust the callback: it checks that the page was solved for this flow.
    if (!captcha.cleared) {
      log('  -> the page was not solved: challenge offered again');
      return challenge(req, res, flow, captcha.interruptedAction);
    }
    captcha.cleared = false;
    captcha.solves += 1;
    if (captcha.solves < config.solvesRequired) {
      log(`  -> solved ${captcha.solves} of ${config.solvesRequired}: challenge offered again`);
      return challenge(req, res, flow, captcha.interruptedAction);
    }
    captcha.pending = false;
    captcha.clearance = true;
    captcha.solves = 0;
    log(`  -> challenge accepted: retry ${captcha.interruptedAction}`);
    continuation(res, flow, captcha.savedNext, 'retry'); // the choices of before the challenge, restored
  }

  // MARK: GET and POST /e/captcha

  function callbackAllowed(req, value) {
    if (typeof value !== 'string' || value.length > 2048) return false;
    const match = /^([a-zA-Z][a-zA-Z0-9+.-]*):\/\/([^/?#]*)(\/[^?#]*)?(\?[^#]*)?(#.*)?$/.exec(value);
    if (!match || SCHEMES_NEVER_ALLOWED.has(match[1].toLowerCase())) return false;
    // The server only redirects to a callback it knows: the ones the application lists...
    if (config.allowedCallbacks.some((prefix) => value.toLowerCase().startsWith(prefix.toLowerCase()))) return true;
    // ...and the shape the SDK uses by default, `<scheme>://<host>/<platform>/<bundle id>/callback`.
    if (!/^\/(ios|macos|visionos)\/[^/]+\/callback$/.test(match[3] || '')) return false;
    // A web link (universal link) has to be on this server's own host.
    return !/^https?$/i.test(match[1]) || match[2].split(':')[0] === (req.headers.host || '').split(':')[0];
  }

  /** The callback with the outcome added as query parameters, keeping what the callback already had. */
  function callbackWith(callback, params) {
    const hashAt = callback.indexOf('#');
    const base = hashAt === -1 ? callback : callback.slice(0, hashAt);
    const hash = hashAt === -1 ? '' : callback.slice(hashAt);
    return `${base}${base.includes('?') ? '&' : '?'}${new URLSearchParams(params)}${hash}`;
  }

  async function captchaPage(req, res, url) {
    const q = url.searchParams;
    const problem = (description) => sendJson(res, 422, { error: 'invalid_request', error_description: description,
      request_id: random(8), timestamp: new Date().toISOString() });
    const clientId = q.get('client_id');
    const callback = q.get('callback_url');
    if (!clientId) return problem('missing_client_id');
    if (![...flows].some((f) => f.clientId === clientId)) return problem('invalid_client_id');
    if (!callback) return problem('missing_callback_url');
    if (!callbackAllowed(req, callback)) return problem('invalid_callback_url');

    const flow = [...flows].find((f) => f.clientId === clientId && f.captcha.challengeId === q.get('challenge_id'));
    const redirect = (params) => {
      res.writeHead(302, { Location: callbackWith(callback, params), 'Cache-Control': 'no-store' });
      res.end();
    };
    if (!flow) { log('  -> unknown or expired challenge: redirect with result=failed'); return redirect({ result: 'failed', error_description: 'invalid_challenge' }); }
    // Nothing to solve any more: straight to the callback.
    if (!flow.captcha.pending && req.method === 'GET') { log('  -> no challenge required: redirect with result=success'); return redirect({ result: 'success' }); }

    if (req.method === 'POST') {
      const form = new URLSearchParams(await readBody(req));
      if (form.get('outcome') === 'success') {
        flow.captcha.cleared = true;
        log('  -> page solved: redirect to the callback with result=success');
        return redirect({ result: 'success' });
      }
      log('  -> page failed: redirect to the callback with result=failed');
      return redirect({ result: 'failed', error_description: 'invalid_challenge' });
    }
    log('  -> challenge page shown');
    sendHtml(res, 200, pageTemplate
      .replaceAll('{{callback_url}}', escapeHtml(callback))
      .replaceAll('{{challenge_id}}', escapeHtml(flow.captcha.challengeId))
      .replaceAll('{{auto_solve_ms}}', String(Number(config.autoSolveMs) || 0))
      .replaceAll('{{auto_outcome}}', config.autoOutcome === 'failed' ? 'failed' : 'success'));
  }

  // MARK: POST /oauth/token

  function token(req, res, body) {
    const grant = codes.get(body.code);
    if (body.grant_type !== 'authorization_code' || !grant || grant.clientId !== body.client_id) {
      return sendJson(res, 400, { error: 'invalid_grant', error_description: 'Invalid authorization code' });
    }
    codes.delete(body.code); // a code works once
    if (typeof body.code_verifier !== 'string' || sha256Base64Url(body.code_verifier) !== grant.codeChallenge) {
      log('  -> PKCE verification failed');
      return sendJson(res, 400, { error: 'invalid_grant', error_description: 'code_verifier does not match code_challenge' });
    }
    const now = Math.floor(Date.now() / 1000);
    const part = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
    const idToken = `${part({ alg: 'HS256', typ: 'JWT' })}.${part({
      iss: `${baseUrl(req)}/`, sub: 'auth0|mock-user', aud: body.client_id, iat: now, exp: now + 86400,
      email: grant.email, name: 'Mock User' })}.${random(16)}`;
    log('  -> tokens issued');
    sendJson(res, 200, { access_token: `mock_access_${random(12)}`, token_type: 'Bearer', expires_in: 86400,
      scope: 'openid profile email offline_access', id_token: idToken });
  }

  // MARK: Server

  return http.createServer(async (req, res) => {
    const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
    try {
      if (url.pathname === '/health') return sendJson(res, 200, { ok: true, gate: config.gate, botDetection: config.botDetection });
      if (url.pathname === '/e/captcha' && (req.method === 'GET' || req.method === 'POST')) {
        log(`${req.method} /e/captcha`);
        return await captchaPage(req, res, url);
      }
      if (req.method === 'POST' && (url.pathname === '/e/authorize' || url.pathname === '/oauth/token')) {
        const text = await readBody(req);
        const contentType = req.headers['content-type'] || '';
        const body = contentType.includes('application/x-www-form-urlencoded')
          ? Object.fromEntries(new URLSearchParams(text)) : JSON.parse(text || '{}');
        log(`${req.method} ${url.pathname}${body.action ? ` ${body.action}` : body.grant_type ? ` ${body.grant_type}` : ' (initiate)'}`);
        return url.pathname === '/e/authorize' ? authorize(req, res, body) : token(req, res, body);
      }
      sendJson(res, 404, { error: 'not_found' });
    } catch (error) {
      log(`  -> error: ${error.message}`);
      sendJson(res, error instanceof SyntaxError ? 400 : 500, { error: 'invalid_request', error_description: error.message });
    }
  });
}

// MARK: - Command line

function parseArguments(argv, env = process.env) {
  const options = {
    port: Number(env.PORT) || 8787,
    host: env.HOST || '::',
    gate: env.GATE || DEFAULTS.gate,
    solvesRequired: Number(env.SOLVES) || DEFAULTS.solvesRequired,
    botDetection: env.BOT_DETECTION !== 'off',
    autoSolveMs: Number(env.AUTO_SOLVE_MS) || 0,
    autoOutcome: env.AUTO_OUTCOME || DEFAULTS.autoOutcome,
    publicUrl: env.PUBLIC_URL || null,
    allowedCallbacks: (env.ALLOWED_CALLBACKS || '').split(',').map((entry) => entry.trim()).filter(Boolean)
  };
  for (let i = 0; i < argv.length; i += 1) {
    const flag = argv[i];
    const value = () => argv[++i];
    if (flag === '--port') options.port = Number(value());
    else if (flag === '--host') options.host = value();
    else if (flag === '--gate') options.gate = value();
    else if (flag === '--solves') options.solvesRequired = Number(value());
    else if (flag === '--bot-detection') options.botDetection = value() !== 'off';
    else if (flag === '--auto-solve-ms') options.autoSolveMs = Number(value());
    else if (flag === '--auto-outcome') options.autoOutcome = value();
    else if (flag === '--public-url') options.publicUrl = value();
    else if (flag === '--allowed-callback') options.allowedCallbacks.push(value());
    else throw new Error(`Unknown option ${flag}`);
  }
  if (!['password', 'identify'].includes(options.gate)) throw new Error('--gate must be password or identify');
  if (!['success', 'failed'].includes(options.autoOutcome)) throw new Error('--auto-outcome must be success or failed');
  return options;
}

function localAddresses() {
  return Object.values(os.networkInterfaces()).flat().filter((a) => a && a.family === 'IPv4' && !a.internal).map((a) => a.address);
}

if (require.main === module) {
  let options;
  try {
    options = parseArguments(process.argv.slice(2));
  } catch (error) {
    console.error(`${error.message}\nUsage: node server.js [--port 8787] [--gate password|identify] [--solves 1] [--bot-detection on|off] [--auto-solve-ms 0] [--auto-outcome success|failed] [--public-url URL] [--allowed-callback URL-PREFIX]...`);
    process.exit(2);
  }
  const stamp = () => new Date().toISOString().slice(11, 19);
  const server = createServer({ ...options, log: (line) => console.log(`${stamp()} ${line}`) });
  server.listen(options.port, options.host, () => {
    console.log('Mock Auth0 Embedded Authorize server with bot detection');
    console.log(`  gate: ${options.gate}   solves required: ${options.solvesRequired}   bot detection: ${options.botDetection ? 'on' : 'off'}   auto-solve: ${options.autoSolveMs ? `${options.autoSolveMs} ms, presses ${options.autoOutcome}` : 'off'}`);
    if (options.allowedCallbacks.length) console.log(`  also allowed callbacks starting with: ${options.allowedCallbacks.join('  ')}`);
    console.log(`  simulator:  http://localhost:${options.port}`);
    for (const address of localAddresses()) console.log(`  device:     http://${address}:${options.port}`);
    console.log('Waiting for requests (Ctrl+C to stop)...');
  });
}

module.exports = { createServer, parseArguments, CAPTCHA_ACTION };
