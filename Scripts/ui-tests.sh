#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# UI tests with screenshots (ArtemisUITests): every screen with the demo PCs, upright and in
# landscape, at the default and the largest accessibility text size, in light and dark mode;
# then a stream start and exit, the remote desktop's touch controls against the demo desktop
# (DesktopTests: each gesture and the input events it sends), waking a PC and the Mac app's PC and
# app actions (ComputerTests), a controller as the mouse (ControllerTests), the on-screen controller
# and the connected screen's layout (OnScreenGamepadTests), the microphone (MicrophoneTests), the shared clipboard (ClipboardTests), and the app icon on the home screen.
#
#   SIM=<udid> Scripts/ui-tests.sh            (else the turn's leased MERCURIUS_SIM, else the booted one)
#   APPEARANCES="dark" Scripts/ui-tests.sh    one appearance only
#   ONLY=testStreamStartsAndReturns Scripts/ui-tests.sh
#   ONLY=HomeScreenIconTests Scripts/ui-tests.sh   the app icon on the home screen
#   ONLY=DesktopTests Scripts/ui-tests.sh          the touch controls (or DesktopTests/testGesturesUpright)
#   ONLY=ComputerTests Scripts/ui-tests.sh         waking (tap and menu), rename, Get Info, connect automatically
#   ONLY=ControllerTests Scripts/ui-tests.sh       a controller as the mouse
#   ONLY=OnScreenGamepadTests Scripts/ui-tests.sh  the on-screen controller, the trackpad and bar layout
#   ONLY=MicrophoneTests Scripts/ui-tests.sh       the microphone: permission, Test microphone, the bar's mute
#   ONLY=ClipboardTests Scripts/ui-tests.sh        the shared clipboard with the stand-in PC, the setting
#   LIVE_HOST=<name>@<address> ONLY=LiveHostTests Scripts/ui-tests.sh   a real host: it shows up and
#                                             opens (games, or a PIN that the test cancels)
#   UI_TESTS=ScreenshotTests/testStreamStartsAndReturns,DesktopTests Scripts/ui-tests.sh
#                                             exactly these (Class or Class/test, comma-separated;
#                                             integrate's selection): fails if one of them didn't run
#
# Screenshots: build/ui-tests/shots/<appearance>-<orientation>-<text size>-<n>-<screen>.png.
# Logs: build/ui-tests/<appearance>.log. Exit code: the first failing xcodebuild's.
set -euo pipefail
# The Simulator comes with a sim-artemis turn: the gateway leases it and sets MERCURIUS_SIM (its
# UDID; mercurius-agent docs/RESOURCES.md "The shared Simulators"). A run outside its turn (by hand)
# takes the turn first, so it never shares the Simulator with integrate's ui check or another run.
# Inside the turn (integrate's check, `turn run sim-artemis`), MERCURIUS_TURNS names it already.
if [[ ",${MERCURIUS_TURNS:-}," != *",sim-artemis,"* ]] && command -v mercurius-agent >/dev/null; then
  exec mercurius-agent turn run sim-artemis --reason "Artemis UI tests" -- "$0" "$@"
fi
cd "$(dirname "$0")/.."

# UI_TESTS: the selected tests, each Class or Class/test of ArtemisUITests
SELECTED=()
if [[ -n "${UI_TESTS:-}" ]]; then
  [[ -z "${ONLY:-}" ]] || { echo "set ONLY or UI_TESTS, not both" >&2; exit 2; }
  IFS=',' read -ra SELECTED <<< "$UI_TESTS"
  [[ ${#SELECTED[@]} -gt 0 ]] || { echo "UI_TESTS: no tests in '$UI_TESTS'" >&2; exit 2; }
  for t in "${SELECTED[@]}"; do
    [[ "$t" =~ ^[A-Za-z0-9_]+(/test[A-Za-z0-9_]+)?$ && -f "ArtemisUITests/${t%%/*}.swift" ]] \
      && { [[ "$t" != */* ]] || grep -qE "func ${t#*/}\(" "ArtemisUITests/${t%%/*}.swift"; } \
      || { echo "UI_TESTS: no such test: $t" >&2; exit 2; }
  done
fi

SIM="${SIM:-${MERCURIUS_SIM:-$(xcrun simctl list devices booted | grep -oE '[0-9A-F-]{36}' | head -1)}}"
[[ -n "$SIM" ]] || { echo "no booted Simulator (set SIM=<udid>)" >&2; exit 2; }
OUT="$PWD/build/ui-tests"
DD="${DERIVED_DATA:-$OUT/dd}"
rm -rf "$OUT/shots" && mkdir -p "$OUT/shots"
xcrun simctl boot "$SIM" 2>/dev/null || true
xcrun simctl bootstatus "$SIM" -b >/dev/null
# A new or erased Simulator shows the keyboard's one-time "slide to type" intro over the key row
xcrun simctl spawn "$SIM" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
# A help link opened in an earlier run would leave a "◀ Safari" in the status bar
xcrun simctl terminate "$SIM" com.apple.mobilesafari 2>/dev/null || true

# Packages first, with a time limit (Scripts/resolve-packages.sh says why: a hang fails in minutes).
Scripts/resolve-packages.sh ArtemisUITests "$DD" "$OUT/resolve.log" || exit 1
xcodebuild build-for-testing -project Moonlight.xcodeproj -scheme ArtemisUITests -scmProvider system -packageAuthorizationProvider netrc \
  -onlyUsePackageVersionsFromResolvedFile \
  -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath "$DD" > "$OUT/build.log" 2>&1 \
  || {
    grep -E "error:|failed with a nonzero exit code" "$OUT/build.log" | head -20
    # Xcode's own log of the build (each step's full output) lives in the derived data, which
    # integrate removes after the run: kept next to build.log, so a step that failed without a
    # message (an actool run, 2026-11-14) can be looked into afterwards.
    cp "$DD"/Logs/Build/*.xcactivitylog "$OUT/" 2>/dev/null && echo "Xcode's build log: $OUT/$(cd "$OUT" && ls -t *.xcactivitylog | head -1)"
    exit 1
  }

# Every selected test ran (passed, failed or skipped) in this appearance's log or its result
# bundle (xcodebuild's output sometimes loses a stretch of lines, results and all); a whole class
# ran every test it declares.
check_selected() {
  local log="$1" bundle="$2" t class n declared missing=0
  local ran; ran=$(mktemp)
  cat "$log" > "$ran"
  [[ -d "$bundle" ]] && xcrun xcresulttool get test-results tests --path "$bundle" 2>/dev/null | python3 -c '
import json, sys
def walk(node, suite):
    if node.get("nodeType") == "Test Case" and suite:
        name = node.get("name", "").removesuffix("()")
        result = {"Passed": "passed", "Failed": "failed", "Skipped": "skipped", "Expected Failure": "passed"}.get(node.get("result"))
        if result: print(f"Test Case \x27-[ArtemisUITests.{suite} {name}]\x27 {result}")
        return
    if node.get("nodeType") == "Test Suite": suite = node.get("name")
    for child in node.get("children", []): walk(child, suite)
for node in json.load(sys.stdin).get("testNodes", []): walk(node, None)
' >> "$ran" || true
  log="$ran"
  for t in "${SELECTED[@]}"; do
    class="${t%%/*}"
    if [[ "$t" == */* ]]; then
      grep -qE "Test Case '-\[ArtemisUITests\.$class ${t#*/}\]' (passed|failed|skipped)" "$log" \
        || { echo "NOT RUN: $t"; missing=1; }
    else
      declared=$(grep -cE '^[[:space:]]*func test[A-Za-z0-9_]*\(' "ArtemisUITests/$class.swift")
      n=$(grep -oE "Test Case '-\[ArtemisUITests\.$class test[A-Za-z0-9_]+\]' (passed|failed|skipped)" "$log" | sort -u | wc -l | tr -d ' ')
      [[ $n -ge $declared && $n -gt 0 ]] || { echo "NOT RUN: $t ($n of its $declared tests ran)"; missing=1; }
    fi
  done
  rm -f "$ran"
  return $missing
}

ORIGINAL="$(xcrun simctl ui "$SIM" appearance)"
trap 'xcrun simctl ui "$SIM" appearance "$ORIGINAL" >/dev/null 2>&1 || true' EXIT
status=0
for appearance in ${APPEARANCES:-light dark}; do
  xcrun simctl ui "$SIM" appearance "$appearance"
  if [[ ${#SELECTED[@]} -gt 0 ]]; then
    ONLY_ARGS=(); for t in "${SELECTED[@]}"; do ONLY_ARGS+=(-only-testing:"ArtemisUITests/$t"); done
  else case "${ONLY:-}" in
    *Tests*) ONLY_ARGS=(-only-testing:"ArtemisUITests/$ONLY") ;;
    "") ONLY_ARGS=(-only-testing:ArtemisUITests/ScreenshotTests -only-testing:ArtemisUITests/DesktopTests
                   -only-testing:ArtemisUITests/ComputerTests -only-testing:ArtemisUITests/ControllerTests
                   -only-testing:ArtemisUITests/OnScreenGamepadTests -only-testing:ArtemisUITests/HomeScreenIconTests
                   -only-testing:ArtemisUITests/MicrophoneTests -only-testing:ArtemisUITests/TryDemoTests
                   -only-testing:ArtemisUITests/ClipboardTests) ;;
    *) ONLY_ARGS=(-only-testing:"ArtemisUITests/ScreenshotTests/$ONLY") ;;
  esac; fi
  rm -rf "$OUT/$appearance.xcresult"
  TEST_RUNNER_ARTEMIS_APPEARANCE="$appearance" TEST_RUNNER_ARTEMIS_SHOT_DIR="$OUT/shots" \
  TEST_RUNNER_ARTEMIS_LIVE_HOST="${LIVE_HOST:-}" \
    xcodebuild test-without-building -project Moonlight.xcodeproj -scheme ArtemisUITests \
      -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath "$DD" -collect-test-diagnostics never \
      -resultBundlePath "$OUT/$appearance.xcresult" \
      "${ONLY_ARGS[@]}" > "$OUT/$appearance.log" 2>&1 || { rc=$?; [[ $status == 0 ]] && status=$rc; }
  echo "== $appearance"
  grep -E "error:|Test Case .*(passed|failed|skipped)|\*\* TEST" "$OUT/$appearance.log" | sed 's/^.*error: //' | tail -60
  if [[ ${#SELECTED[@]} -gt 0 ]] && ! check_selected "$OUT/$appearance.log" "$OUT/$appearance.xcresult"; then
    [[ $status == 0 ]] && status=1
  fi
done
echo "$(ls "$OUT/shots" | wc -l | tr -d ' ') screenshots in $OUT/shots"
exit $status
