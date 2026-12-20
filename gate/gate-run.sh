#!/usr/bin/env bash
# gate-run.sh — run the canonical gate and publish its verdict to the status line.
#
# Wraps `node <gate>` so that running the gate and reporting its state are the
# same action: the harness cannot run the gate and forget to update the light.
# Output is echoed VERBATIM (the harness routes FAIL lines to the builder
# unchanged) and the gate's exit code is preserved exactly.
#
# Usage:
#   gate-run.sh --gate <gate.mjs> --cwd <dir> --phase <baseline|validate>
#               [--round N] [--max N] [--timeout SECONDS] [--sha256 <hex>]
#
# --sha256: expected SHA-256 of the gate file, recorded by the harness when it
# copied the accepted draft to canonical. The gate lives in a scratchpad that
# subagents can technically reach, so "the harness runs its own copy" is made
# structural here rather than nominal: a mismatch refuses to run and exits 65.
#
# Exit codes (passed through from the gate, with output checks):
#   0 green · 1 checks failed · 2 gate cannot grade (self-test failure,
#   grading crash, or budget/environment fault — the note distinguishes them)
#   124 timed out · 64 bad invocation · 65 gate integrity mismatch (64/65 are
#   harness-side, never produced by the gate; neither consumes a builder round)
# Reclassification: an exit 1 that produced ZERO `FAIL:` lines is converted to
# exit 2 — node exits 1 on an uncaught throw too, and a crashed gate must never
# read as a legitimate builder round (or as a valid red baseline).
#
# A zero exit also requires at least one PASS and no FAIL lines.
# Targets bash 3.2 (macOS system bash): no arrays.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE="${HERE}/gate-state.sh"

# Default watchdog exceeds the ≥600s command-budget floor the validator prompt
# mandates — a wrapper tighter than the gate's own budgets manufactures false
# timeouts. Callers still pass --timeout (cmd-budget-total + 300 — the SUM of
# every command call site's declared budget, never just the largest) explicitly.
gate=""; run_cwd="."; phase=""; round=""; max=""; to=900; sha=""
while [ $# -gt 0 ]; do
  key="$1"
  case "$key" in
    --gate|--cwd|--phase|--round|--max|--timeout|--sha256)
      if [ $# -lt 2 ]; then echo "gate-run: $key needs a value" >&2; exit 64; fi
      val="$2"
      case "$key" in
        --gate)    gate="$val"    ;;
        --cwd)     run_cwd="$val" ;;
        --phase)   phase="$val"   ;;
        --round)   round="$val"   ;;
        --max)     max="$val"     ;;
        --timeout) to="$val"      ;;
        --sha256)  sha="$val"     ;;
      esac
      shift; shift ;;
    *) echo "gate-run: unknown arg '$key'" >&2; exit 64 ;;
  esac
done

[ -n "$gate" ]     || { echo "gate-run: --gate is required" >&2; exit 64; }
[ -f "$gate" ]     || { echo "gate-run: gate script not found: $gate" >&2; exit 64; }
[ -d "$run_cwd" ]  || { echo "gate-run: cwd not found: $run_cwd" >&2; exit 64; }
# --phase is REQUIRED and whitelisted: the old silent default of "validate"
# meant a baseline invocation that forgot the flag would light ✔ GREEN for the
# one exit-0 that is the protocol's HARD STOP. Fail loud instead of lying.
case "$phase" in
  baseline|validate) ;;
  '') echo "gate-run: --phase is required (baseline|validate)" >&2; exit 64 ;;
  *)  echo "gate-run: --phase must be baseline or validate, got '$phase'" >&2; exit 64 ;;
esac
case "$to" in ''|*[!0-9]*) echo "gate-run: --timeout must be an integer" >&2; exit 64 ;; esac
# Reject before use, mirroring gate-state.sh's ttl hardening — but here the
# stakes are a verdict, not a light: --timeout 0 arms an instant watchdog and a
# past-int-range value wraps in $(( )) until sleep fails fast, so both report a
# bogus 124 at t≈0, which steps 2/4 would then burn as a doubling and, on the
# third, a false "gate too slow for this machine" halt. 7 digits (≈115 days)
# is already absurdly generous.
[ "${#to}" -gt 7 ] && { echo "gate-run: --timeout too large (max 7 digits)" >&2; exit 64; }
# Normalise zero-padded input once: bash arithmetic would read 0900 as octal
# (an error) and 0600 as 384 — sleep parses decimal, so they must agree.
to=$(( 10#$to ))
[ "$to" -ge 1 ] || { echo "gate-run: --timeout must be >= 1 second" >&2; exit 64; }

# Integrity: refuse to run a canonical gate that no longer matches what the
# harness accepted. Loud and terminal-looking on purpose — a mismatch means
# something other than the harness wrote to the canonical path.
if [ -n "$sha" ]; then
  # Case-normalise: shasum emits lowercase, but the expected value passes
  # through the harness's record/re-record steps by hand — an uppercase
  # transcription must not halt a run over a byte-identical gate.
  sha=$(printf '%s' "$sha" | tr '[:upper:]' '[:lower:]')
  actual=$(shasum -a 256 "$gate" 2>/dev/null | cut -d' ' -f1)
  if [ "$actual" != "$sha" ]; then
    echo "gate-run: GATE INTEGRITY MISMATCH — canonical gate was modified outside the harness" >&2
    echo "gate-run:   expected sha256 $sha" >&2
    echo "gate-run:   actual   sha256 ${actual:-<unreadable>}" >&2
    [ -x "$STATE" ] && "$STATE" set integrity --light halt --note "canonical gate hash mismatch" >/dev/null 2>&1
    exit 65
  fi
fi

# Numeric flags are validated downstream by gate-state.sh; passing them
# unquoted here is safe and keeps this bash-3.2 clean (no arrays).
sargs=""
[ -n "$round" ] && sargs="$sargs --round $round"
[ -n "$max" ]   && sargs="$sargs --max $max"

state() { [ -x "$STATE" ] && "$STATE" "$@" >/dev/null 2>&1; return 0; }

# The in-flight stamp's staleness budget tracks the gate's own timeout — a gate
# legitimately allowed to run 20 minutes must not render "stale" at 15.
state set "$phase" $sargs --ttl $(( to + 300 ))

out_file="$(mktemp "${TMPDIR:-/tmp}/gate-run.XXXXXXXX")" || exit 2
trap 'rm -f "$out_file"' EXIT

# Absolutise before cd'ing, so a relative --gate still resolves.
gate_abs="$(cd "$(dirname "$gate")" && pwd)/$(basename "$gate")"

# Run node directly (not inside a subshell) so $! is the node process itself —
# otherwise the watchdog would kill a wrapper and leave node running.
cd "$run_cwd" || { echo "gate-run: cannot cd to $run_cwd" >&2; exit 64; }
# t0 lets the 137 normalisation below distinguish "our watchdog fired" from an
# out-of-band SIGKILL (jetsam, a stray pkill, the gate exiting 137 itself).
t0=$(date +%s)
# Job control on for both launches: it puts node — and separately the watchdog
# subshell + its sleep — in their OWN process groups, so a group kill reaches
# the gate's spawnSync children (a compiler grandchild survives a bare kill of
# node) and, symmetrically, reaches the watchdog's sleep (an orphaned sleep
# would otherwise linger for the full timeout).
set -m
node "$gate_abs" >"$out_file" 2>&1 &
gate_pid=$!
# macOS ships no coreutils `timeout`; supervise with a watchdog instead.
# Negative pid = the gate's whole process group (see set -m above). The
# watchdog's stdio is detached to /dev/null: it inherits our stdout otherwise,
# and its surviving sleep would hold any pipe reading us open for the FULL
# timeout after the gate already finished.
( sleep "$to"; kill -9 -"$gate_pid" 2>/dev/null ) >/dev/null 2>&1 &
watchdog=$!
set +m

if wait "$gate_pid" 2>/dev/null; then code=0; else code=$?; fi
# Group kill (negative pid): takes the subshell AND its sleep down together —
# killing only the subshell orphans the sleep, and killing the sleep first
# would let the subshell advance to its kill -9 against a possibly-reused pgid.
kill -15 -"$watchdog" 2>/dev/null
wait "$watchdog" 2>/dev/null

# 137 = SIGKILL. Only normalise to the conventional 124 when enough wall clock
# has passed for it to have been OUR watchdog; an early SIGKILL from elsewhere
# falls through to the gate-bug arm as "gate exited 137" instead of fabricating
# a timeout note for a run that died in milliseconds.
if [ "$code" -eq 137 ]; then
  elapsed=$(( $(date +%s) - t0 ))
  [ "$elapsed" -ge "$to" ] && code=124
fi

cat "$out_file"

n_fail=$(grep -cE '^[[:space:]]*FAIL:' "$out_file" 2>/dev/null || true)
n_pass=$(grep -cE '^[[:space:]]*PASS:' "$out_file" 2>/dev/null || true)
n_fail=$(echo "${n_fail:-0}" | tr -dc '0-9'); n_fail="${n_fail:-0}"
n_pass=$(echo "${n_pass:-0}" | tr -dc '0-9'); n_pass="${n_pass:-0}"

# Exit 1 with ZERO FAIL lines is not a builder round — it is node's exit code
# for an uncaught throw (or a gate that broke the output grammar). Every
# legitimate red prints at least one FAIL line, so reclassify to 2: the harness
# routes it as gate-cannot-grade, no round consumed, no empty correction sent.
if [ "$code" -eq 0 ] && { [ "$n_fail" -gt 0 ] || [ "$n_pass" -eq 0 ]; }; then
  echo "gate-run: success requires PASS lines and no failures" >&2
  code=2
fi
grammar_reclass=0
if [ "$code" -eq 1 ] && [ "$n_fail" -eq 0 ]; then
  echo "gate-run: GATE OUTPUT VIOLATION — exit 1 with zero FAIL: lines (gate crash or output-grammar breach, never a builder round); reclassified to exit 2" >&2
  code=2
  grammar_reclass=1
fi

# Non-terminal outcome stamps carry a long TTL: what follows a red/gate-bug/
# timeout verdict is the harness's longest silent stretch (composing the
# correction, a validator round trip), and a 900s default would dim the light
# mid-wait — the exact cry-wolf the per-phase TTL exists to end.
case "$code" in
  0)   if [ "$phase" = "baseline" ]; then
         # A green BASELINE is the protocol's HARD STOP (the work already
         # exists or the gate is vacuous) — lighting ✔ GREEN for it would
         # celebrate the one exit-0 that means the run must abort.
         state set baseline $sargs --pass "$n_pass" --light amber --note "baseline exit 0 - HARD STOP" --ttl 2700
       else
         state set green $sargs --pass "$n_pass"
       fi ;;
  1)   state set "$phase" $sargs --fail "$n_fail" --pass "$n_pass" --light red --ttl 2700 ;;
  2)   note="gate self-test failed"
       grep -q 'exceeded its .*budget' "$out_file" 2>/dev/null && note="budget/environment fault (load) - not an authoring bug"
       grep -q 'dependencies not installed' "$out_file" 2>/dev/null && note="deps not installed in working copy"
       grep -q 'CRASHED WHILE GRADING' "$out_file" 2>/dev/null && note="gate crashed while grading"
       [ "$grammar_reclass" -eq 1 ] && note="exit 1 with 0 FAIL lines - crash/grammar breach"
       state set gate-bug $sargs --note "$note" --ttl 2700 ;;
  124) state set timeout  $sargs --note "gate exceeded ${to}s" --ttl 2700 ;;
  *)   state set gate-bug $sargs --note "gate exited $code" --ttl 2700 ;;
esac

exit "$code"
