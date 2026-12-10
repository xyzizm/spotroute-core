#!/bin/zsh
# Builds the open core and runs its self-tests. Windows stay invisible (SPOTROUTE_INVISIBLE_TEST=1).
set -euo pipefail
ROOT="${0:A:h}"
export SPOTROUTE_INVISIBLE_TEST=1
"$ROOT/build-core.sh" >/dev/null
BIN="$ROOT/build/v015-core/SpotRoute.app/Contents/MacOS/SpotRoute"
for t in --engine-test --hardening-test --spectrum-test --visual-spectrum-test --gate-test; do
  "$BIN" $t | tail -1
done
for state in "" --no-access --empty --long-names --many --device-lost --reconnecting; do
  printf "ui %-14s " "${state:-default}"
  "$BIN" --ui-test ${state:+$state} | tail -1
done
echo "Open core verified."
