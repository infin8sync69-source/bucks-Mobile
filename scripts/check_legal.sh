#!/usr/bin/env bash
# Fails while the privacy policy, terms or account-deletion page still has a [[…]] blank to fill, or while their version line does not
# match the legal_version the database asks people to accept (supabase/migrations/consent.sql). Run before deploying web/ and before a
# store submission (docs/STORE_PRIVACY.md).
set -u
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
status=0
blanks=$(grep -n -o '\[\[[^]]*\]\]' "$root"/web/*.html || true)
if [ -n "$blanks" ]; then
  echo "Blanks still to fill in web/:"; echo "$blanks" | sed "s|$root/||"; status=1
fi
want=$(grep -o "('legal_version', [0-9]*)" "$root/supabase/migrations/consent.sql" | grep -o '[0-9]*' | head -1)
for f in privacy terms; do
  have=$(grep -o 'Version [0-9]*' "$root/web/$f.html" | grep -o '[0-9]*' | head -1)
  if [ "$have" != "$want" ]; then echo "web/$f.html says version $have; consent.sql's legal_version is $want"; status=1; fi
done
[ $status -eq 0 ] && echo "ok: no blanks, versions match ($want)"
exit $status
