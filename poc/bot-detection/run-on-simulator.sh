#!/bin/bash
#
# Runs the bot detection proof of concept on an iOS simulator, start to finish: the mock server, a build of the demo
# app, a clean install, and the flow, with a screen recording and screenshots of it.
#
#   poc/bot-detection/run-on-simulator.sh [options]
#
#     --browser as|safari        the browser that shows the page: ASWebAuthenticationSession or SFSafariViewController (default as)
#     --callback URL             the URL the page redirects to (default: the one of the SDK, <bundle id>://<host>/ios/<bundle id>/callback)
#     --press success|failed|manual
#                                what presses the button of the page: success (the page does, after 4 s), failed (the page presses the
#                                failure button), or manual (you do, in the simulator; waits up to 5 minutes) (default success)
#     --device NAME-OR-UDID      the simulator (default: the one that is booted, or else the first available iPhone)
#     --out DIR                  where the recording, the screenshots and the logs go (default /tmp/auth0-bot-detection-run)
#     --no-build                 reuse the app of an earlier run
#     --keep-server              leave the mock server running at the end
#
# Needs Xcode and Node. The app is built unsigned, which is enough for the simulator; DERIVED_DATA overrides where it is built.

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
BROWSER=as
CALLBACK=""
PRESS=success
DEVICE=""
OUT=/tmp/auth0-bot-detection-run
BUILD=1
KEEP=0
PORT=8787
DERIVED="${DERIVED_DATA:-/tmp/auth0-bot-detection-derived}"
BUNDLE_ID=com.auth0.OAuth2

while [ $# -gt 0 ]; do
  case "$1" in
    --browser) BROWSER="$2"; shift 2;;
    --callback) CALLBACK="$2"; shift 2;;
    --press) PRESS="$2"; shift 2;;
    --device) DEVICE="$2"; shift 2;;
    --out) OUT="$2"; shift 2;;
    --no-build) BUILD=0; shift;;
    --keep-server) KEEP=1; shift;;
    -h|--help) sed -n 2,19p "$0"; exit 0;;
    *) echo "Unknown option $1 (see --help)"; exit 2;;
  esac
done
case "$BROWSER" in as|safari) ;; *) echo "--browser must be as or safari"; exit 2;; esac
case "$PRESS" in success|failed|manual) ;; *) echo "--press must be success, failed or manual"; exit 2;; esac
mkdir -p "$OUT"
rm -f "$OUT"/*.png "$OUT"/run.mov "$OUT"/mock-server.log

UDID_PATTERN='[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}'

# 1. The simulator.
if [ -n "$DEVICE" ]; then
  UDID="$(xcrun simctl list devices available | grep -F "$DEVICE" | grep -Eo "$UDID_PATTERN" | head -1)"
  [ -z "$UDID" ] && UDID="$DEVICE"
else
  UDID="$(xcrun simctl list devices booted | grep iPhone | grep -Eo "$UDID_PATTERN" | head -1)"
  [ -z "$UDID" ] && UDID="$(xcrun simctl list devices available | grep iPhone | grep -Eo "$UDID_PATTERN" | head -1)"
fi
[ -z "$UDID" ] && { echo "No iPhone simulator found."; exit 1; }
echo "Simulator: $UDID ($(xcrun simctl list devices | grep "$UDID" | sed -E 's/ \(.*//; s/^ +//'))"
xcrun simctl bootstatus "$UDID" -b > /dev/null 2>&1

# 2. The demo app.
APP="$DERIVED/Build/Products/Debug-iphonesimulator/OAuth2.app"
if [ "$BUILD" = 1 ] || [ ! -d "$APP" ]; then
  echo "Building the demo app (scheme OAuth2, unsigned, for the simulator)..."
  xcodebuild build -project "$REPO/Auth0.xcodeproj" -scheme OAuth2 -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO > "$OUT/build.log" 2>&1 \
    || { echo "The build failed, see $OUT/build.log"; exit 1; }
fi

# 3. The mock server.
SERVER_ARGS=()
case "$PRESS" in
  success) SERVER_ARGS+=(--auto-solve-ms 4000);;
  failed) SERVER_ARGS+=(--auto-solve-ms 4000 --auto-outcome failed);;
esac
[ -n "$CALLBACK" ] && SERVER_ARGS+=(--allowed-callback "$CALLBACK")
lsof -ti "tcp:$PORT" -sTCP:LISTEN 2>/dev/null | xargs kill 2>/dev/null
sleep 0.5
node "$HERE/server.js" --port "$PORT" ${SERVER_ARGS[@]+"${SERVER_ARGS[@]}"} > "$OUT/mock-server.log" 2>&1 &
SERVER_PID=$!
for _ in $(seq 1 20); do curl -s "http://localhost:$PORT/health" > /dev/null && break; sleep 0.25; done
curl -s "http://localhost:$PORT/health" > /dev/null || { echo "The mock server did not start, see $OUT/mock-server.log"; exit 1; }
echo "Mock server: http://localhost:$PORT (pid $SERVER_PID, press: $PRESS)"

# 4. A clean install: the app keeps its settings, such as the callback URL, between runs otherwise.
xcrun simctl terminate "$UDID" "$BUNDLE_ID" > /dev/null 2>&1
xcrun simctl uninstall "$UDID" "$BUNDLE_ID" > /dev/null 2>&1
xcrun simctl install "$UDID" "$APP" || { echo "The install failed."; exit 1; }

# 5. The run, recorded.
xcrun simctl io "$UDID" recordVideo --codec h264 --force "$OUT/run.mov" > "$OUT/record.log" 2>&1 &
REC_PID=$!
sleep 1.5
LAUNCH_ENV=(SIMCTL_CHILD_BOT_DETECTION_AUTORUN=1 "SIMCTL_CHILD_BOT_DETECTION_BROWSER=$BROWSER")
[ -n "$CALLBACK" ] && LAUNCH_ENV+=("SIMCTL_CHILD_BOT_DETECTION_CALLBACK=$CALLBACK")
env "${LAUNCH_ENV[@]}" xcrun simctl launch "$UDID" "$BUNDLE_ID" > /dev/null
echo "Launched: browser=$BROWSER callback=${CALLBACK:-<SDK default>}"
[ "$PRESS" = manual ] && echo "Waiting for you to press the button in the simulator (up to 5 minutes)..."

wait_for() { # wait_for <extended regex> <seconds>
  for _ in $(seq 1 $(($2 * 2))); do grep -Eq "$1" "$OUT/mock-server.log" && return 0; sleep 0.5; done
  return 1
}
if wait_for "challenge page shown" 40; then
  sleep 1.5
  xcrun simctl io "$UDID" screenshot "$OUT/1-page.png" > /dev/null 2>&1
fi
case "$PRESS" in
  success) wait_for "tokens issued" 40;;
  failed) wait_for "page failed" 40;;
  manual) wait_for "tokens issued|page failed" 300;;
esac
sleep 3
xcrun simctl io "$UDID" screenshot "$OUT/2-end.png" > /dev/null 2>&1
kill -INT "$REC_PID" 2>/dev/null; wait "$REC_PID" 2>/dev/null

# 6. What happened.
echo
echo "What the server saw:"
grep -E "^[0-9:]+ (POST|GET)|->" "$OUT/mock-server.log" | sed -E 's/^([0-9:]+) /  /; s#(page )http://[^ ]+#\1(link)#'
echo
if grep -q "tokens issued" "$OUT/mock-server.log"; then
  echo "RESULT: the flow completed: the callback reached the SDK, and the step went through."
elif grep -q "page failed" "$OUT/mock-server.log" && ! grep -q "verify:captcha" "$OUT/mock-server.log"; then
  echo "RESULT: the page reported a failure and the SDK did not go on, as expected for --press failed."
else
  echo "RESULT: the flow did NOT complete. Look at the last screenshot: it shows where it stopped."
fi
echo "Files in $OUT: 1-page.png (the browser with the page), 2-end.png (the app at the end), run.mov (the recording), mock-server.log"
if [ "$KEEP" = 1 ]; then echo "The mock server is still running (pid $SERVER_PID)."; else kill "$SERVER_PID" 2>/dev/null; fi
