#!/usr/bin/env bash
# Code hygiene gate for both apps, run by .github/workflows/hygiene.yml and by hand: scripts/hygiene.sh
# It fails on things that must never ship: leftover debug output, unfinished-work markers, merge-conflict markers, crash-on-purpose
# calls in app code, private keys, and large binaries outside the seed data. Each rule prints the offending lines.
set -uo pipefail
cd "$(dirname "$0")/.."
KT=app/src/main/java
SW="ios/Sources/BucksCore ios/Sources/BucksUI ios/App"
fail=0
rule() {  # rule "<what>" <grep args...>
  local what="$1"; shift
  local out; out="$(grep -rnE "$@" 2>/dev/null || true)"
  if [ -n "$out" ]; then echo "✗ $what"; echo "$out" | cut -c1-200 | head -20; fail=1; else echo "✓ $what"; fi
}
rule "No TODO / FIXME / HACK / XXX markers in app code" '\b(TODO|FIXME|HACK|XXX)\b' $KT $SW
rule "No debug output on Android (println, Log.d, Log.v, printStackTrace)" 'println\(|Log\.[dv]\(|printStackTrace\(' $KT
rule "No debug output on iOS (print, NSLog, debugPrint, dump)" '(^|[^A-Za-z_.])(print|NSLog|debugPrint|dump)\(' $SW
rule "No fatalError / preconditionFailure in iOS app code" 'fatalError\(|preconditionFailure\(' $SW
rule "No merge-conflict markers" '^(<<<<<<<|>>>>>>>) ' app ios supabase docs scripts .github
rule "No private keys or live payment keys in the repo" -e '^-----BEGIN [A-Z ]*PRIVATE KEY-----$|sk_live_[A-Za-z0-9]|rzp_live_[A-Za-z0-9]' app ios supabase scripts .github docs
rule "No Supabase service-role key in app code" 'service_role' $KT $SW
# iOS must make every backend call Android makes, or say why not in docs/PARITY.md ("Backend calls only Android makes").
a="$(grep -rhoE 'rpc\("[a-z_0-9]+"' $KT | sed 's/rpc("//;s/"//' | sort -u)"
i="$(grep -rhoE 'rpc(List|Void)?\("[a-z_0-9]+"' $SW | sed -E 's/rpc(List|Void)?\("//;s/"//' | sort -u)"
missing=""
for r in $(comm -23 <(echo "$a") <(echo "$i")); do grep -q "\`$r\`" docs/PARITY.md || missing="$missing $r"; done
if [ -n "$missing" ]; then echo "✗ Backend calls Android makes that iOS doesn't, and docs/PARITY.md doesn't list:$missing"; fail=1; else echo "✓ Every Android-only backend call is listed in docs/PARITY.md"; fi
# The on-device intent model must be given exactly the tools it was trained on.
if cmp -s ml/intent/tools.json app/src/main/assets/intent_tools.json; then echo "✓ The app's intent tools match ml/intent/tools.json"; else echo "✗ app/src/main/assets/intent_tools.json differs from ml/intent/tools.json (the model's training tools)"; fail=1; fi
big="$(git ls-files -z | xargs -0 du -k 2>/dev/null | awk '$1 > 1024' | grep -v 'supabase/seed/' || true)"
if [ -n "$big" ]; then echo "✗ Files over 1 MB outside supabase/seed"; echo "$big"; fail=1; else echo "✓ No files over 1 MB outside the seed data"; fi
# SwiftUI .scaledToFill() / .aspectRatio(contentMode: .fill) must sit inside a Color.clear.overlay { ... }.clipped() anchor so hit-testing never leaks onto adjacent controls.
fill_bad="$(python3 - <<'PY'
import glob, os, re
pat = re.compile(r'scaledToFill\(\)|contentMode:\s*\.fill')
bad = []
for root in ('ios/Sources/BucksUI', 'ios/App'):
    for dirpath, _, files in os.walk(root):
        for fn in files:
            if not fn.endswith('.swift'): continue
            p = os.path.join(dirpath, fn)
            lines = open(p, encoding='utf-8').read().splitlines()
            for i, line in enumerate(lines):
                if pat.search(line):
                    ctx = '\n'.join(lines[max(0, i - 20):i + 1])
                    if 'Color.clear' not in ctx or 'overlay' not in ctx:
                        bad.append(f'{p}:{i+1}: {line.strip()}')
print('\n'.join(bad))
PY
)"
if [ -n "$fill_bad" ]; then echo "✗ Unanchored SwiftUI fill image (wrap in Color.clear.overlay { ... }.clipped())"; echo "$fill_bad"; fail=1; else echo "✓ Every SwiftUI fill image in active UI is anchored inside Color.clear.overlay"; fi
# A determinate Android progress bar draws Material's end dot unless told not to; an empty bar with a dot at its end reads as
# almost full. Every LinearProgressIndicator with a progress value passes drawStopIndicator = {} (and gapSize = 0.dp), like iOS's plain bars.
dot_bad="$(python3 - <<'PY'
import os
bad = []
for dirpath, _, files in os.walk('app/src/main/java'):
    for fn in files:
        if not fn.endswith('.kt'): continue
        p = os.path.join(dirpath, fn)
        src = open(p, encoding='utf-8').read()
        start = 0
        while True:
            k = src.find('LinearProgressIndicator(', start)
            if k < 0: break
            i = k + len('LinearProgressIndicator('); depth = 1; j = i
            while depth and j < len(src):
                c = src[j]
                if c in '([{': depth += 1
                elif c in ')]}': depth -= 1
                j += 1
            args = src[i:j - 1].lstrip()
            if (args.startswith('{') or args.startswith('progress')) and 'drawStopIndicator' not in args:
                bad.append(f'{p}:{src.count(chr(10), 0, k) + 1}')
            start = j
print('\n'.join(bad))
PY
)"
if [ -n "$dot_bad" ]; then echo "✗ Android progress bar with Material's end dot (pass gapSize = 0.dp, drawStopIndicator = {})"; echo "$dot_bad"; fail=1; else echo "✓ No Android progress bar draws Material's end dot"; fi
exit $fail
