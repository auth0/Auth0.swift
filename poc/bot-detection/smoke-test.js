'use strict';

// Plays the part of the SDK against the mock server and checks the wire shapes of the bot detection flow.
// Run with: node --test smoke-test.js

const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { createServer } = require('./server');

const CLIENT = 'mock-client';
const CAPTCHA = 'action:verify:captcha:v1';
const IDENTIFY = 'action:identify:email:v1';
const PASSWORD = 'action:verify:password:v1';
const CAPABILITIES = [IDENTIFY, PASSWORD, CAPTCHA];
const CALLBACK = 'com.auth0.OAuth2://localhost/ios/com.auth0.OAuth2/callback';

async function withServer(options, run) {
  const server = createServer(options);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    await run(base);
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }
}

async function post(base, path, body) {
  const response = await fetch(base + path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
  const text = await response.text();
  return { status: response.status, json: text ? JSON.parse(text) : null };
}

const step = (base, session, action, extra = {}) => post(base, '/e/authorize', { client_id: CLIENT, auth_session: session, action, ...extra });

/** Starts a flow like the SDK does, with a fresh PKCE pair. */
async function initiate(base, capabilities = CAPABILITIES) {
  const verifier = crypto.randomBytes(32).toString('base64url');
  const challenge = crypto.createHash('sha256').update(verifier).digest('base64url');
  const response = await post(base, '/e/authorize', { client_id: CLIENT, connection: 'db', capabilities,
    scope: 'openid', code_challenge: challenge, code_challenge_method: 'S256' });
  return { ...response, verifier, session: response.json.auth_session };
}

/** The page the SDK opens: the `href` of the challenge with the `callback_url` added. */
const pageUrl = (href, callback = CALLBACK) => `${href}&callback_url=${encodeURIComponent(callback)}`;

async function submitPage(url, outcome) {
  return fetch(url, { method: 'POST', redirect: 'manual', headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ outcome }) });
}

/** Identifies and sends the password, which the default gate challenges. Returns the challenge response. */
async function reachChallenge(base) {
  const start = await initiate(base);
  const identified = await step(base, start.session, IDENTIFY, { email: 'user@example.com' });
  const challenged = await step(base, identified.json.auth_session, PASSWORD, { password: 'hunter2' });
  return { start, identified, challenged };
}

test('a client that does not advertise the captcha capability is refused when bot detection is on', async () => {
  await withServer({}, async (base) => {
    const { status, json } = await initiate(base, [IDENTIFY, PASSWORD]);
    assert.equal(status, 403);
    assert.deepEqual(json, { error: 'access_denied', error_description: 'no_next_steps' });
  });
});

test('initiate offers identify:email and a session', async () => {
  await withServer({}, async (base) => {
    const { status, json } = await initiate(base);
    assert.equal(status, 403);
    assert.equal(json.error, 'insufficient_authorization');
    assert.deepEqual(json.next, [{ action: IDENTIFY }]);
    assert.match(json.auth_session, /^sess_/);
  });
});

test('the password step is answered with the challenge, whose link points at the web page', async () => {
  await withServer({}, async (base) => {
    const { identified, challenged } = await reachChallenge(base);
    assert.deepEqual(identified.json.next.map((n) => n.action), [PASSWORD, 'action:challenge:email:v1']);

    assert.equal(challenged.status, 403);
    assert.equal(challenged.json.error, 'insufficient_authorization');
    assert.equal(challenged.json.error_description, undefined);
    assert.equal(challenged.json.next.length, 1);
    const [entry] = challenged.json.next;
    assert.equal(entry.action, CAPTCHA);
    assert.equal(entry.expires_in, 270);
    assert.match(entry.href, new RegExp(`^${base}/e/captcha\\?client_id=${CLIENT}&challenge_id=ch_[\\w-]+$`));
    assert.notEqual(challenged.json.auth_session, identified.json.auth_session, 'the session rotates');

    // The session the refused step came with is no longer valid.
    const stale = await step(base, identified.json.auth_session, PASSWORD, { password: 'hunter2' });
    assert.equal(stale.status, 400);
    assert.equal(stale.json.error, 'invalid_grant');
  });
});

test('the full flow: solve the page, verify:captcha, retry, the password goes through, tokens are issued', async () => {
  await withServer({}, async (base) => {
    const { start, identified, challenged } = await reachChallenge(base);
    const href = challenged.json.next[0].href;

    // The page.
    const shown = await fetch(pageUrl(href));
    assert.equal(shown.status, 200);
    const html = await shown.text();
    assert.match(html, /I am not a robot/);
    assert.ok(html.includes(CALLBACK), 'the page shows the callback it will go to');

    // The server doesn't take the SDK's word for it: nothing was solved yet.
    const early = await step(base, challenged.json.auth_session, CAPTCHA);
    assert.equal(early.status, 403);
    assert.equal(early.json.next[0].action, CAPTCHA);

    // The button: a POST that the server answers with a redirect to the callback.
    const solved = await submitPage(pageUrl(href), 'success');
    assert.equal(solved.status, 302);
    assert.equal(solved.headers.get('location'), `${CALLBACK}?result=success`);

    // verify:captcha: only the session and the action, answered with the retry hint and the choices of before.
    const retry = await step(base, early.json.auth_session, CAPTCHA);
    assert.equal(retry.status, 403);
    assert.equal(retry.json.error, 'insufficient_authorization');
    assert.equal(retry.json.error_description, 'retry');
    assert.deepEqual(retry.json.next, identified.json.next);

    // The refused step, sent again, now goes through.
    const accepted = await step(base, retry.json.auth_session, PASSWORD, { password: 'hunter2' });
    assert.equal(accepted.status, 200);
    assert.match(accepted.json.authorization_code, /^code_/);

    // Token exchange with the PKCE verifier.
    const grant = { client_id: CLIENT, grant_type: 'authorization_code', code: accepted.json.authorization_code, code_verifier: start.verifier };
    const tokens = await post(base, '/oauth/token', grant);
    assert.equal(tokens.status, 200);
    assert.equal(tokens.json.token_type, 'Bearer');
    assert.equal(tokens.json.id_token.split('.').length, 3);
    const claims = JSON.parse(Buffer.from(tokens.json.id_token.split('.')[1], 'base64url').toString());
    assert.equal(claims.email, 'user@example.com');
    assert.equal(claims.aud, CLIENT);

    // A code works once.
    assert.equal((await post(base, '/oauth/token', grant)).status, 400);
  });
});

test('a wrong PKCE verifier is refused', async () => {
  await withServer({ botDetection: false }, async (base) => {
    const start = await initiate(base);
    const identified = await step(base, start.session, IDENTIFY, { email: 'user@example.com' });
    const accepted = await step(base, identified.json.auth_session, PASSWORD, { password: 'hunter2' });
    const tokens = await post(base, '/oauth/token', { client_id: CLIENT, grant_type: 'authorization_code',
      code: accepted.json.authorization_code, code_verifier: 'not-the-verifier' });
    assert.equal(tokens.status, 400);
    assert.equal(tokens.json.error, 'invalid_grant');
  });
});

test('a failed page redirects with result=failed and the server keeps asking for the challenge', async () => {
  await withServer({}, async (base) => {
    const { challenged } = await reachChallenge(base);
    const href = challenged.json.next[0].href;
    const failed = await submitPage(pageUrl(href), 'failed');
    assert.equal(failed.status, 302);
    assert.equal(failed.headers.get('location'), `${CALLBACK}?result=failed&error_description=invalid_challenge`);
    // Asking the server to verify anyway gets the challenge again.
    const again = await step(base, challenged.json.auth_session, CAPTCHA);
    assert.equal(again.json.next[0].action, CAPTCHA);
  });
});

test('a callback that already has a query keeps it', async () => {
  await withServer({}, async (base) => {
    const { challenged } = await reachChallenge(base);
    const callback = `${CALLBACK}?state=abc`;
    const solved = await submitPage(pageUrl(challenged.json.next[0].href, callback), 'success');
    assert.equal(solved.headers.get('location'), `${callback}&result=success`);
  });
});

test('the page refuses a missing client, an unknown client and callbacks that are not the app\'s', async () => {
  await withServer({}, async (base) => {
    const { challenged } = await reachChallenge(base);
    const { href } = challenged.json.next[0];
    const cases = [
      [`${base}/e/captcha?challenge_id=x&callback_url=${encodeURIComponent(CALLBACK)}`, 'missing_client_id'],
      [`${base}/e/captcha?client_id=nobody&challenge_id=x&callback_url=${encodeURIComponent(CALLBACK)}`, 'invalid_client_id'],
      [href, 'missing_callback_url'],
      [pageUrl(href, 'javascript://x/ios/a/callback'), 'invalid_callback_url'],
      [pageUrl(href, 'https://evil.example.com/ios/a/callback'), 'invalid_callback_url'],
      [pageUrl(href, 'com.auth0.OAuth2://localhost/somewhere/else'), 'invalid_callback_url']
    ];
    for (const [url, description] of cases) {
      const response = await fetch(url, { redirect: 'manual' });
      assert.equal(response.status, 422, description);
      const json = await response.json();
      assert.equal(json.error_description, description);
      assert.ok(json.request_id && json.timestamp);
    }
  });
});

test('an unknown challenge redirects with result=failed and invalid_challenge', async () => {
  await withServer({}, async (base) => {
    const { challenged } = await reachChallenge(base);
    const url = pageUrl(challenged.json.next[0].href).replace(/challenge_id=[^&]+/, 'challenge_id=ch_unknown');
    const response = await fetch(url, { redirect: 'manual' });
    assert.equal(response.status, 302);
    assert.equal(response.headers.get('location'), `${CALLBACK}?result=failed&error_description=invalid_challenge`);
  });
});

test('gate identify: identify is challenged, and the solved challenge carries over to the password', async () => {
  await withServer({ gate: 'identify' }, async (base) => {
    const start = await initiate(base);
    const challenged = await step(base, start.session, IDENTIFY, { email: 'user@example.com' });
    assert.equal(challenged.json.next[0].action, CAPTCHA);
    await submitPage(pageUrl(challenged.json.next[0].href), 'success');
    const retry = await step(base, challenged.json.auth_session, CAPTCHA);
    assert.equal(retry.json.error_description, 'retry');
    assert.deepEqual(retry.json.next, [{ action: IDENTIFY }], 'the choices of before the challenge');
    const identified = await step(base, retry.json.auth_session, IDENTIFY, { email: 'user@example.com' });
    assert.equal(identified.json.next[0].action, PASSWORD, 'identify now goes through');
    const accepted = await step(base, identified.json.auth_session, PASSWORD, { password: 'hunter2' });
    assert.equal(accepted.status, 200, 'the password is not challenged again');
  });
});

test('a wrong password uses up the solved challenge', async () => {
  await withServer({}, async (base) => {
    const { challenged } = await reachChallenge(base);
    await submitPage(pageUrl(challenged.json.next[0].href), 'success');
    const retry = await step(base, challenged.json.auth_session, CAPTCHA);
    const wrong = await step(base, retry.json.auth_session, PASSWORD, { password: 'wrong' });
    assert.equal(wrong.json.error_description, 'invalid_identifier_or_password');
    const again = await step(base, wrong.json.auth_session, PASSWORD, { password: 'hunter2' });
    assert.equal(again.json.next[0].action, CAPTCHA, 'a new challenge is needed');
  });
});

test('solves 2: the first solve is answered with another challenge', async () => {
  await withServer({ solvesRequired: 2 }, async (base) => {
    const { challenged } = await reachChallenge(base);
    const href = challenged.json.next[0].href;
    await submitPage(pageUrl(href), 'success');
    const second = await step(base, challenged.json.auth_session, CAPTCHA);
    assert.equal(second.json.error_description, undefined);
    assert.equal(second.json.next[0].action, CAPTCHA);
    assert.equal(second.json.next[0].href, href, 'same challenge id, the link is issued again');
    await submitPage(pageUrl(second.json.next[0].href), 'success');
    const retry = await step(base, second.json.auth_session, CAPTCHA);
    assert.equal(retry.json.error_description, 'retry');
  });
});

test('with bot detection off there is no capability check and no challenge', async () => {
  await withServer({ botDetection: false }, async (base) => {
    const start = await initiate(base, [IDENTIFY, PASSWORD]);
    assert.equal(start.status, 403);
    const identified = await step(base, start.session, IDENTIFY, { email: 'user@example.com' });
    const accepted = await step(base, identified.json.auth_session, PASSWORD, { password: 'hunter2' });
    assert.equal(accepted.status, 200);
  });
});

test('with --auto-solve-ms the page presses its own button', async () => {
  await withServer({ autoSolveMs: 1500 }, async (base) => {
    const { challenged } = await reachChallenge(base);
    const html = await (await fetch(pageUrl(challenged.json.next[0].href))).text();
    assert.match(html, /var autoSolveMs = 1500;/);
  });
});

test('with --auto-outcome failed the page presses the failure button', async () => {
  await withServer({ autoSolveMs: 1500, autoOutcome: 'failed' }, async (base) => {
    const { challenged } = await reachChallenge(base);
    const html = await (await fetch(pageUrl(challenged.json.next[0].href))).text();
    assert.match(html, /var autoOutcome = "failed";/);
  });
});

test('a callback outside the default shape is refused unless the application lists it, and code schemes never are', async () => {
  const universalLink = 'https://assoc.example.org/anything/here';
  const otherScheme = 'captcha-poc://done';
  await withServer({}, async (base) => {
    const { challenged } = await reachChallenge(base);
    for (const callback of [universalLink, otherScheme]) {
      const response = await fetch(pageUrl(challenged.json.next[0].href, callback), { redirect: 'manual' });
      assert.equal(response.status, 422, callback);
      assert.equal((await response.json()).error_description, 'invalid_callback_url');
    }
  });
  await withServer({ allowedCallbacks: ['https://assoc.example.org/', 'captcha-poc://'] }, async (base) => {
    const { challenged } = await reachChallenge(base);
    for (const callback of [universalLink, otherScheme]) {
      const solved = await submitPage(pageUrl(challenged.json.next[0].href, callback), 'success');
      assert.equal(solved.status, 302, callback);
      assert.equal(solved.headers.get('location'), `${callback}?result=success`);
    }
  });
  await withServer({ allowedCallbacks: ['javascript:', 'data:'] }, async (base) => {
    const { challenged } = await reachChallenge(base);
    for (const callback of ['javascript://x/%0aalert(1)', 'data://x/y']) {
      const response = await fetch(pageUrl(challenged.json.next[0].href, callback), { redirect: 'manual' });
      assert.equal(response.status, 422, callback);
    }
  });
});
