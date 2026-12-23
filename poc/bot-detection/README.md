# Bot detection (CAPTCHA) in Embedded Auth: proof of concept

A throwaway proof of concept of the **web redirection** part of Embedded Bot Detection: how the SDK sends the user to a web page from inside the app, and how the redirect from that page gets back to the SDK, with either an `ASWebAuthenticationSession` or an `SFSafariViewController`. Nothing here is meant to merge as it is.

The real server isn't involved. `server.js` is a mock of `POST /e/authorize` and `POST /oauth/token` that answers like the design docs say, and it serves the challenge page. The SDK is the real one, on the branch `poc/embedded-bot-detection`.

## What happens

```
App (demo)              Auth0.swift                      Mock server (this folder)
   |  verifyPassword("…")  |                                     |
   |---------------------->|  POST /e/authorize verify:password  |
   |                       |------------------------------------>|
   |                       |  403 insufficient_authorization     |
   |                       |  next: [{ action: verify:captcha,   |
   |                       |           href: http://localhost:8787/e/captcha?client_id=…&challenge_id=…,
   |                       |           expires_in: 270 }]        |
   |                       |<------------------------------------|
   |                       |  opens href + &callback_url=…  in a browser inside the app
   |        browser sheet  |  GET /e/captcha  ---------------------------------->|  the page with the button
   |        (button tap)   |  POST /e/captcha ---------------------------------->|
   |                       |  <-- 302  <callback_url>?result=success -------------|
   |                       |  the redirect reaches the SDK (see "How the redirect gets back" below)
   |                       |  POST /e/authorize { client_id, auth_session, action: verify:captcha }
   |                       |<-- 403 error_description: retry, next: (the choices of before)
   |                       |  POST /e/authorize verify:password again, with the new auth_session
   |                       |<-- 200 { authorization_code }  →  POST /oauth/token (PKCE)  →  Credentials
   |<----------------------|  the app just sees verifyPassword succeed
```

The app never handles the challenge: the SDK solves it inside the step that was refused. If the user closes the browser, `verifyPassword` fails with `EmbeddedAuthErrorReason.captchaCancelled`. If the page reports anything but `result=success`, it fails with `.captchaFailed`. In both cases the flow stays open and the same step can be sent again.

## How the redirect gets back to the SDK

The page ends by redirecting to the `callback_url` the SDK added to the link, for example `com.auth0.OAuth2://localhost/ios/com.auth0.OAuth2/callback?result=success`. What happens next depends on the browser. You choose it with `captchaBrowser` when you create the client:

```swift
Auth0.embeddedAuth(clientId: "…", domain: "…")                                          // ASWebAuthenticationSession (default)
Auth0.embeddedAuth(clientId: "…", domain: "…", captchaBrowser: .safariViewController)   // SFSafariViewController (iOS)
```

| | `ASWebAuthenticationSession` | `SFSafariViewController` |
|---|---|---|
| Who catches the redirect | the session itself: it watches for the callback scheme and ends | nobody in the browser: the system opens the **app** with the URL |
| What the app has to do | nothing | register the callback's scheme in `Info.plist` (`CFBundleURLTypes`, here the bundle id) and hand the URL to the SDK: `.onOpenURL { WebAuthentication.resume(with: $0) }` (see `App/Auth0DemoApp.swift`). This is the same call Web Auth already needs for `WebAuthentication.safariProvider()`. |
| How the SDK learns about it | the session's completion handler gives it the URL | `WebAuthentication.resume(with:)` reaches the SDK's transaction store, where the presenter waits as a transaction |
| User closes the browser | the session reports "cancelled" | the Cancel button, or a swipe down, calls the delegate: "cancelled" |
| Callback as a Universal Link | yes, on iOS 17.4 and later | no |
| Extra setup in the app | none | the URL scheme and the `onOpenURL` hand-off |

Either way the SDK then sends `verify:captcha`, and the step again. The redirect URL is only a signal that the page is done: the server decides whether the challenge was solved.

**On the simulator** I saw the `SFSafariViewController` redirect open the app with no confirmation. I haven't tried it on a device, where iOS may behave differently.

## Which callback URLs work

The page opens from a `localhost` URL, but the callback it redirects to is what has to reach the app, so that is what you can vary. In the demo, type it in **Callback URL** (empty uses `<bundle id>://<host>/ios/<bundle id>/callback`), and start the mock with `--allowed-callback <URL prefix>` for any shape other than the default: the real server only redirects to the application's Allowed Callback URLs.

| Callback | `ASWebAuthenticationSession` | `SFSafariViewController` |
|---|---|---|
| Custom scheme with the bundle id, `com.auth0.OAuth2://localhost/ios/com.auth0.OAuth2/callback` | works (run) | works (run) |
| A custom scheme that is **not** the bundle id, `captcha-poc://done` | works (run), nothing to register | works (run), the scheme has to be in `CFBundleURLTypes` (the demo registers `captcha-poc`) |
| An **associated domain**, `https://<your domain>/<path>` (Universal Link) | iOS 17.4+ only, see below. Not run: it needs your signing and domain | not supported (the SDK's docs say so). See below for what I ran |

**The bundle id is not needed in the callback.** The SDK uses it by default because it makes a scheme unique to the app. Any scheme works, and so does an associated domain with `ASWebAuthenticationSession`.

**An associated domain with `ASWebAuthenticationSession`** (`.https(host:path:)`, iOS 17.4+, macOS 14.4+). Apple's header says "the host must be associated with the app using associated web credentials domains". That takes four things, the same as `useHTTPS()` for Web Auth in the README:

1. The domain serves `/.well-known/apple-app-site-association` with your app under `webcredentials` (`"apps": ["<TEAM ID>.<bundle id>"]`). For an Auth0 domain, set **Team ID** and **App ID** under *Advanced Settings > Device Settings > iOS* of the application, which adds the app to the tenant's file.
2. The app has the **Associated Domains** capability with `webcredentials:<your domain>` (add `?mode=developer` while developing).
3. The app is **signed with your team, even for the simulator**.
4. The callback is in the application's Allowed Callback URLs (here: `--allowed-callback https://<your domain>/`).

The page doesn't have to be on that domain: the session watches every navigation and takes the one that matches host and path, so the page can stay on `localhost`. To try it: sign the **OAuth2** target with your team, add the capability, start the mock with `--allowed-callback https://<your domain>/`, type `https://<your domain>/ios/callback` in **Callback URL**, pick `ASWebAuthenticationSession`, and run the flow. The sheet should close by itself when the button is pressed.

*What failing looks like.* I ran it on the simulator with an unsigned build, so without an association: the page was **never loaded** and the session ended at once as "cancelled" (the demo shows "The CAPTCHA was cancelled"). If your browser sheet closes at once without showing the page, the association isn't active.

**`SFSafariViewController` with an `https` callback** isn't supported by the SDK ("`SFSafariViewController` does not support using Universal Links as callback URLs", `Documentation.docc/WebAuth/UserAgents.md`). To see what that looks like, type an `https` callback with the Safari browser: the page redirects, and the sheet then tries to load that address like any web page instead of handing it to the app.

The POC doesn't implement the fallback Web Auth has for iOS before 17.4, where an `https` callback has to become a custom scheme.

## Run it on the simulator

### One command

```sh
poc/bot-detection/run-on-simulator.sh                                  # ASWebAuthenticationSession, the SDK's default callback
poc/bot-detection/run-on-simulator.sh --browser safari --callback captcha-poc://done
poc/bot-detection/run-on-simulator.sh --press manual --keep-server      # you press the page's button in the simulator
```

It starts the mock, builds the demo unsigned, installs it cleanly, runs the whole flow and prints what the server saw. The recording and the screenshots (`run.mov`, `1-page.png` with the browser, `2-end.png`) go to `/tmp/auth0-bot-detection-run`. `--help` lists the options. I ran all four combinations of the two browsers and the two custom schemes with it: each ended with the callback reaching the SDK and one token exchange.

### By hand

1. Start the mock server (Node 18+, no install step):
   ```sh
   node poc/bot-detection/server.js
   ```
   It prints `simulator: http://localhost:8787` and one `device:` address per network interface.
2. Open `Auth0.xcodeproj`, pick the **OAuth2** scheme and an iPhone simulator, and run it. (I built and ran it from the command line with signing turned off, see below. If Xcode complains about signing for a simulator, use that route.)
3. In the app, on the first screen:
   - type any email in **Email**;
   - leave **Mock server URL** as `http://localhost:8787`;
   - choose the **Browser**: `ASWebAuthenticationSession` or `SFSafariViewController`;
   - tap **Login with Bot Detection (mock)**;
   - the mock offers the password step: type **any password** (except `wrong`) and tap **Verify**.
4. The SDK opens the challenge page in a browser sheet over the app. Tap **I am not a robot**.
5. The sheet closes, and the app shows **✓ Authenticated**. The server window shows every request, in order.

Other things to try on the same screen:

| Do this | You get |
|---|---|
| Tap **Simulate a failed challenge** on the page | the page redirects with `result=failed`; the app stays on the password screen with "The CAPTCHA was not solved" (`captchaFailed`) |
| Close the sheet with the **X** | "The CAPTCHA was cancelled" (`captchaCancelled`); tap **Verify** again to get the page again (the mock shows it again; what the real server does is not specified). Covered by the unit tests, not run in a real browser here: there is no tap automation |
| Turn off **Advertise the CAPTCHA capability** and log in again | the mock refuses the flow at the start, like a tenant with Bot Detection on: `403 access_denied / no_next_steps` |
| Type the password `wrong` | the password is refused, and the solved challenge is used up: the next attempt shows the page again |

### From the command line, step by step

The script does this for you. There is no tap automation here, so the mock can press the page's button:

```sh
node poc/bot-detection/server.js --auto-solve-ms 3000          # the page presses "I am not a robot" after 3 s
node poc/bot-detection/server.js --auto-solve-ms 3000 --auto-outcome failed   # or the failure button
```

```sh
xcodebuild build -project Auth0.xcodeproj -scheme OAuth2 -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/auth0swift-derived CODE_SIGNING_ALLOWED=NO
xcrun simctl boot "iPhone 17"            # skip if one is already booted
xcrun simctl install booted /tmp/auth0swift-derived/Build/Products/Debug-iphonesimulator/OAuth2.app
SIMCTL_CHILD_BOT_DETECTION_AUTORUN=1 xcrun simctl launch booted com.auth0.OAuth2
# the same with the Safari view controller:
SIMCTL_CHILD_BOT_DETECTION_AUTORUN=1 SIMCTL_CHILD_BOT_DETECTION_BROWSER=safari xcrun simctl launch booted com.auth0.OAuth2
xcrun simctl io booted screenshot /tmp/shot.png      # while the sheet is showing, or at the end
```

`BOT_DETECTION_AUTORUN=1` makes the app run the whole flow on launch, once (email `user@example.com`, password `hunter2`). `BOT_DETECTION_URL`, `BOT_DETECTION_EMAIL`, `BOT_DETECTION_PASSWORD`, `BOT_DETECTION_BROWSER` (`safari` for the Safari view controller) and `BOT_DETECTION_CALLBACK` override them, passed as `SIMCTL_CHILD_…` variables.

## Run it on a physical device

The device has to reach the mock server, so it is an address on your network and not `localhost`.

1. Put the Mac and the device on the same Wi-Fi network.
2. Start the server (`node poc/bot-detection/server.js`). It listens on every interface. Note the `device:` address it prints, for example `http://192.168.29.10:8787`. If macOS asks whether `node` may accept incoming connections, choose **Allow**.
3. Check from the device: open `http://192.168.29.10:8787/health` in Safari on it. You should see `{"ok":true,…}`.
4. In Xcode, select the **OAuth2** target, then **Signing & Capabilities**, and choose your team and a bundle identifier of your own. This is a local change: don't commit it.
   The callback URL follows the bundle identifier (`<bundle id>://<host>/ios/<bundle id>/callback`), and the mock accepts any bundle identifier.
5. Run on the device. The first time, iOS asks whether the app may find devices on the local network: choose **Allow**.
6. In the app, set **Mock server URL** to the device address from step 2, then continue as in the simulator steps 3 to 5.

## What the mock does

| Request | Answer |
|---|---|
| `POST /e/authorize` without `action` (start) | `403 insufficient_authorization`, `auth_session`, `next: [identify:email]`. Without the `action:verify:captcha:v1` capability: `403 access_denied` / `no_next_steps`. |
| `identify:email` | `403` with `next: [verify:password, challenge:email]` and a new `auth_session` |
| `verify:password` (the gated step) | `403 insufficient_authorization` with a new `auth_session` and **only** `next: [{ action: "action:verify:captcha:v1", href, expires_in: 270 }]`. The request did not run. |
| `GET /e/captcha?client_id&challenge_id&callback_url` | the page. `422` JSON for a missing or unknown `client_id`, or a missing or not allowed `callback_url`. A challenge that doesn't exist: `302` to the callback with `result=failed&error_description=invalid_challenge`. |
| `POST /e/captcha` (the button) | `302 Location: <callback_url>?result=success` (or `result=failed&error_description=invalid_challenge`) |
| `verify:captcha` | not solved yet: the challenge again. Solved: `403` with `error_description: "retry"`, a new `auth_session`, and the `next` from before the challenge. |
| the refused step, sent again | goes through: `200 { authorization_code }` |
| `POST /oauth/token` | credentials, if the PKCE `code_verifier` matches. A code works once. |

Every response that continues the flow gives a new `auth_session`, and the old one stops working (`400 invalid_grant`).

The allowed `callback_url` has the shape the SDK uses, `<scheme>://<host>/(ios|macos|visionos)/<bundle id>/callback`. Schemes such as `javascript:` are never allowed, and a web link has to be on the server's own host.

Options (flags or environment variables):

| Flag | Default | Meaning |
|---|---|---|
| `--port` (`PORT`) | `8787` | |
| `--gate` (`GATE`) | `password` | the step bot detection interrupts: `password` or `identify` |
| `--solves` (`SOLVES`) | `1` | how many times the page has to be solved: with `2` the SDK shows it twice (the SDK stops at two per step) |
| `--bot-detection` (`BOT_DETECTION`) | `on` | `off`: no capability check and no challenge |
| `--auto-solve-ms` (`AUTO_SOLVE_MS`) | off | the page presses a button by itself after this many ms |
| `--auto-outcome` (`AUTO_OUTCOME`) | `success` | which one: `success` or `failed` |
| `--public-url` (`PUBLIC_URL`) | the request's own host | the base of the `href` it returns |
| `--allowed-callback` (`ALLOWED_CALLBACKS`, comma separated) | none | a callback URL prefix to allow besides the default shape, for example `captcha-poc://` or `https://your.domain/`. Repeat it for several. `javascript:`, `data:` and the like are never allowed. |

## Checks

```sh
node --test poc/bot-detection/smoke-test.js     # the mock against the wire shapes of the docs (16 tests)
swift test --disable-xctest                     # the SDK, including Auth0Tests/EmbeddedAuth/EmbeddedAuthCaptchaTests.swift
```

## Where the SDK code is

| File | What |
|---|---|
| `Auth0/EmbeddedAuth/Auth0EmbeddedAuth+Captcha.swift` | the interception: recognise the challenge, validate and open the page, `verify:captcha`, send the step again |
| `Auth0/EmbeddedAuth/EmbeddedAuthCaptchaPresenter.swift` | the two browsers: an ephemeral `ASWebAuthenticationSession`, and an `SFSafariViewController` that waits for the redirect as a transaction in the store `WebAuthentication.resume(with:)` feeds |
| `Auth0/EmbeddedAuth/Auth0EmbeddedAuth+Requests.swift` | every step goes through the interception |
| `EmbeddedAuth.swift`, `EmbeddedAuthNextAction.swift` | `EmbeddedCapability.verifyCaptcha` (in `.all`) and the action |
| `EmbeddedAuthErrorReason.swift`, `EmbeddedAuthError.swift` | `.captchaCancelled`, `.captchaFailed` |
| `Auth0/NSURL+Auth0.swift`, `Auth0/Auth0.swift` | `Auth0.embeddedAuth(domain:)` takes `http://` for localhost and private networks, and the `captchaBrowser` choice |
| `Auth0/SensitiveDataRedactor.swift` | `href` is redacted in logs |
| `App/ContentViewModel.swift`, `ContentView.swift` | the demo: the mock login button, the server URL, the browser picker |
| `App/Auth0DemoApp.swift`, `App/Info.plist` | the redirect hand-off (`onOpenURL`), the URL scheme, local networking |

## Choices that are the POC's, not the docs'

- **Browser:** `ASWebAuthenticationSession` by default, and `SFSafariViewController` as an option, as asked. The older SDK spec describes an SDK-owned `WKWebView` instead, and the newer docs say "browser" in one place and "webview" in another. Neither browser lets the SDK see the HTTP status of the pages it shows, so the `422` error pages of the recovery doc can't be told apart from the user closing it. The server only redirects to a callback it knows: add the callback URL to the application's allowed callback URLs, or the page never redirects.
- **Callback URL:** `<bundle id>://<host>/ios/<bundle id>/callback` by default, the shape of Web Auth, and it can be set with `captchaCallbackURL`. The docs leave the format open.
- **Capability string:** `action:verify:captcha:v1`, the same as the action. The docs don't give one.
- **Resend:** the SDK keeps the refused request in memory and sends it again after the retry hint, with at most two challenges per step. The newer docs leave "resend or return to the app" open.
- **Plain `http://`:** only for `localhost`, `*.local`, loopback and private network addresses. Not something to ship as it is.
- **Not done:** README or `examples/` updates, a CHANGELOG entry, tests for the Safari view controller presenter (only the redirect matching is unit tested; the browser code runs on iOS only), and a decision on what the real server answers to another step while a challenge is pending. The mock shows the challenge again.
