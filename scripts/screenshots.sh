#!/usr/bin/env bash
# Drives the demo build through sign-in and a whole ride on an emulator and saves screenshots to shots/.
# APK=path/to.apk picks the build (default: the debug APK). It fails if the app crashed, stopped, or a step's button never appeared:
# android-ci.yml runs it on the minified release build (-Psmoke), where a class R8 removed or renamed shows up as a crash, not a build error.
set -u
PKG=com.bucks.app; mkdir -p shots; n=0; missed=""
APK=${APK:-app/build/outputs/apk/debug/app-debug.apk}
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml /tmp/ui.xml >/dev/null 2>&1; }
tap() { for _ in 1 2 3 4 5 6 7 8; do
    dump
    # Slow CI emulators sometimes show "<system app> isn't responding"; answer Wait and carry on.
    if grep -q "isn't responding" /tmp/ui.xml && xy=$(python3 scripts/ui_find.py "Wait" < /tmp/ui.xml); then adb shell input tap $xy; sleep 2; continue; fi
    if xy=$(python3 scripts/ui_find.py "$1" < /tmp/ui.xml); then adb shell input tap $xy; sleep 1.5; return 0; fi; sleep 1
  done; echo "::warning::not found on screen: $1"; missed="$missed $1;"; return 1; }
tap_any() { for _ in 1 2 3 4 5 6 7 8; do
    dump
    if grep -q "isn't responding" /tmp/ui.xml && xy=$(python3 scripts/ui_find.py "Wait" < /tmp/ui.xml); then adb shell input tap $xy; sleep 2; continue; fi
    for label in "$@"; do
      if xy=$(python3 scripts/ui_find.py "$label" < /tmp/ui.xml); then adb shell input tap $xy; sleep 1.5; return 0; fi
    done
    sleep 1
  done; echo "::warning::not found on screen: $*"; missed="$missed $1;"; return 1; }
# Taps a button that may or may not be there (first-run screens): never counts as a missed step.
tap_if() { for _ in 1 2 3; do dump; if xy=$(python3 scripts/ui_find.py "$1" < /tmp/ui.xml); then adb shell input tap $xy; sleep 1.5; return 0; fi; sleep 1; done; return 0; }
# Types into a field and closes the keyboard (ESC), so the keyboard never covers the next button.
type_in() { tap "$1" && adb shell input text "$2" && adb shell input keyevent 111; sleep 1; }
shot() { n=$((n+1)); f=$(printf "shots/%02d_%s.png" $n "$1"); adb exec-out screencap -p > "$f"; echo "saved $f"; }

# Let the emulator finish booting its own apps before we start.
adb wait-for-device; until [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ]; do sleep 2; done; sleep 25
adb shell input keyevent 3; sleep 3
adb install -r "$APK" || exit 1
adb logcat -c
for p in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION POST_NOTIFICATIONS; do adb shell pm grant $PKG android.permission.$p || true; done
adb emu geo fix 77.5938 12.9250   # Jayanagar, Bengaluru
# Not `monkey`: on newer emulator images it aborts ("SYS_KEYS has no physical keys") without opening anything.
act=$(adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER $PKG | tail -1 | tr -d '\r')
adb shell am start -W -n "$act" >/dev/null; sleep 8
# Slow CI emulators can take a while to bring the process up: give it up to 30 more seconds before calling it a failure.
for _ in $(seq 1 15); do [ -n "$(adb shell pidof $PKG | tr -d '\r')" ] && break; sleep 2; done
if [ -z "$(adb shell pidof $PKG | tr -d '\r')" ]; then
  echo "::error::the app did not start"; shot not_started
  adb logcat -d -b crash 2>/dev/null | tail -60; adb logcat -d -s AndroidRuntime:E ActivityManager:W 2>/dev/null | grep -iE "$PKG|FATAL|Exception|Caused by" | tail -40
  exit 1
fi
tap "Wait" >/dev/null 2>&1 || true; missed=""
# First run (FirstRun.kt): the intro cards come before the phone screen.
tap_if "Skip"

# Sign-in (demo code 1234: debug and -Psmoke builds without Firebase). Four digits verify by themselves.
shot phone
type_in "@edit:0" 9876543210; tap "I agree to the Terms and Privacy Policy."; tap "Get code"; sleep 2
shot code
type_in "@edit:0" 1234; sleep 3
type_in "@edit:0" Deepa; type_in "@edit:1" 15; type_in "@edit:2" 06; type_in "@edit:3" 1995
shot name_birthday
tap "Let's go"; sleep 4;                 shot profile_details
tap "Finish"; sleep 6
# First run on Home: the app tour (Skip) and the page/vehicle nudge (Not now) sit over the screen.
tap_if "Skip"; tap_if "Done"; tap_if "Not now"; shot home
# A ride with the demo driver, from booking to review.
tap "Services"; sleep 4;                 shot services
tap "Send parcel"; sleep 1;              shot coming_soon
adb shell input keyevent 4; sleep 1     # close the "coming soon" sheet
tap "Cab"; sleep 3; tap "MG Road";       shot destination
tap "Confirm"; sleep 3;                                       shot choose_vehicle
tap_any "Book cab" "Book auto" "Book bike"; sleep 4;          shot pickup
tap "Confirm pick-up"; sleep 2;          shot confirm_booking
tap "Confirm"; sleep 15;                 shot driver_here
tap "Driver has my PIN · Start trip"; sleep 3; shot arrived
tap "Pay cash"; sleep 3;                 shot review
tap "Recommend"; tap "Post"; sleep 3
tap "Feed"; sleep 3;                     shot feed
tap "You"; sleep 3;                      shot profile
ls -la shots

# Did the app crash or stop? A fatal exception in our process fails the run, with the stack trace in the log.
crash=$(adb logcat -d -b crash 2>/dev/null; adb logcat -d -s AndroidRuntime:E 2>/dev/null)
if echo "$crash" | grep -q "Process: $PKG"; then echo "::error::the app crashed"; echo "$crash" | grep -A40 "Process: $PKG" | head -60; exit 1; fi
if [ -z "$(adb shell pidof $PKG | tr -d '\r')" ]; then echo "::error::the app is no longer running"; exit 1; fi
# A step whose button never appeared means the flow broke even without a crash.
if [ -n "$missed" ]; then echo "::error::the walk got stuck; not found:$missed"; exit 1; fi
echo "ok: walked the whole flow, no crash, the app is still running"
