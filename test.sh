#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/gate-test.XXXXXXXX")
trap 'rm -r "$tmp"' EXIT
export HOME="$tmp" CLAUDE_CODE_SESSION_ID=test
check() {
  expected=$1; shift
  status=0
  bash gate/gate-run.sh --cwd "$tmp" --phase validate "$@" || status=$?
  [ "$status" = "$expected" ] || { echo "Expected $expected, saw $status"; exit 1; }
}
echo 'export const slug = x => x;' > "$tmp/slug.mjs"
check 1 --gate example/check.mjs --phase baseline
echo 'export const slug = x => x.trim().toLowerCase().replaceAll(" ", "-");' > "$tmp/slug.mjs"
check 0 --gate example/check.mjs
check 65 --gate example/check.mjs --sha256 bad
echo 'process.exit(1)' > "$tmp/check.mjs"
check 2 --gate "$tmp/check.mjs"
echo 'process.exit(0)' > "$tmp/check.mjs"
check 2 --gate "$tmp/check.mjs"
echo 'setInterval(()=>{}, 1000)' > "$tmp/check.mjs"
check 124 --gate "$tmp/check.mjs" --timeout 1
echo 'All gate checks passed'
