#!/usr/bin/env bash
# gate-state.sh — publish /gate run state so the status line can show it.
#
# State lives at ~/.claude/gate-state/<session_id>.json, keyed by
# CLAUDE_CODE_SESSION_ID (exported into the Bash env by Claude Code, and equal
# to the .session_id the status line receives on stdin). That shared key is the
# whole integration: harness writes, status line reads, sessions stay isolated.
#
# Usage:
#   gate-state.sh set <phase> [--round N] [--max N] [--fail N] [--pass N]
#                             [--light red|green|amber|halt] [--note "text"]
#                             [--ttl SECONDS]   # staleness budget for this phase
#                                               # (status line dims after this;
#                                               # renderer defaults to 900 when unset)
#   gate-state.sh clear
#   gate-state.sh show
#   gate-state.sh path
#
# Phases: setup design build triage repair xcheck halt          (harness-written)
#         baseline validate green gate-bug timeout integrity  (written by gate-run.sh)
#
# Targets bash 3.2 (macOS system bash): no arrays, no `set -u`.
# NEVER fails the caller: `set` and `clear` always exit 0, so a display concern
# can't take down a gate run.

STATE_DIR="${HOME}/.claude/gate-state"
sid="${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-}}"

cmd="${1:-show}"
[ $# -gt 0 ] && shift

if [ -z "$sid" ]; then
  case "$cmd" in
    set|clear) exit 0 ;;
    *) echo "gate-state: no session id (CLAUDE_CODE_SESSION_ID unset)" >&2; exit 1 ;;
  esac
fi

case "$sid" in *[!a-zA-Z0-9_-]*) exit 1 ;; esac
umask 077
state_file="${STATE_DIR}/${sid}.json"

case "$cmd" in
  path)  echo "$state_file"; exit 0 ;;
  show)  if [ -f "$state_file" ]; then cat "$state_file"; else echo "(no gate state for this session)"; fi; exit 0 ;;
  clear) rm -f "$state_file" 2>/dev/null; exit 0 ;;
  set)   : ;;
  *)     echo "gate-state: unknown command '$cmd'" >&2; exit 1 ;;
esac

phase="${1:-}"
[ $# -gt 0 ] && shift
[ -z "$phase" ] && exit 0
phase="${phase:0:14}"
# Same hygiene as note below: the phase lands inside a JSON string, so control
# characters and quotes must never reach it raw. Backslashes are DELETED, not
# escaped: jq -r would decode an escaped one straight back to a raw backslash,
# and the status line emits via printf "%b", where \c truncates ALL remaining
# output and \t/\n break the single-line render. Display-only field — dropping
# a backslash costs nothing.
phase=$(printf '%s' "$phase" | tr -d '\000-\037\177\\')
phase="${phase//\"/\\\"}"

round=""; max=""; fail=""; pass=""; light=""; note=""; ttl=""
# `shift 2` on a lone trailing flag would fail and spin forever — require the
# value to exist before consuming it.
while [ $# -gt 0 ]; do
  key="$1"
  case "$key" in
    --round|--max|--fail|--pass|--light|--note|--ttl)
      if [ $# -lt 2 ]; then shift; continue; fi
      val="$2"
      case "$key" in
        --round) round="$val" ;;
        --max)   max="$val"   ;;
        --fail)  fail="$val"  ;;
        --pass)  pass="$val"  ;;
        --light) light="$val" ;;
        --note)  note="$val"  ;;
        --ttl)   ttl="$val"   ;;
      esac
      shift; shift ;;
    *) shift ;;
  esac
done

# Drop anything non-numeric rather than writing junk the renderer must defend
# against. Leading zeros are stripped: JSON forbids them on numbers (007 would
# make the file unparseable for any strict consumer, even though jq is lenient).
num_or_empty() {
  case "$1" in
    ''|*[!0-9]*) echo "" ;;
    *) v="$1"
       while [ "${#v}" -gt 1 ] && [ "${v#0}" != "$v" ]; do v="${v#0}"; done
       echo "$v" ;;
  esac
}
round=$(num_or_empty "$round")
max=$(num_or_empty "$max")
fail=$(num_or_empty "$fail")
pass=$(num_or_empty "$pass")
ttl=$(num_or_empty "$ttl")
# A digits-only value past int range would make the renderer's `[ -gt ]` error
# on every status-line paint; 7 digits (≈115 days) is already absurdly large.
[ "${#ttl}" -gt 7 ] && ttl=""

case "$light" in red|green|amber|halt) ;; *) light="" ;; esac

# Derive the light from the phase unless the caller was explicit.
if [ -z "$light" ]; then
  case "$phase" in
    green)                 light="green" ;;
    halt|integrity)        light="halt"  ;;   # both terminal-loud states
    setup|design|baseline) light="amber" ;;   # nothing proven yet
    gate-bug|timeout)      light="amber" ;;   # the gate's fault, not the build's
    xcheck)                light="amber" ;;   # post-green review in flight, not a regression
    *)                     light="red"   ;;   # red until the gate says otherwise
  esac
fi

mkdir -p "$STATE_DIR" 2>/dev/null || exit 1
# Order matters: first line only, then strip control chars AND backslashes
# (tabs/CRs are routine in the tsc/vitest output notes summarise and JSON
# forbids them raw; backslashes would survive the JSON round-trip via jq -r
# and detonate in the renderer's printf "%b" — \c truncates all remaining
# status-line output), TRUNCATE, and only then escape quotes — truncating
# after escaping can cut an escape pair in half and leave a dangling
# backslash that eats the closing quote of the JSON string.
note="${note%%$'\n'*}"
note=$(printf '%s' "$note" | tr -d '\000-\037\177\\')
note="${note:0:60}"
note="${note//\"/\\\"}"

# Staging path is per-writer ($$): a shared .tmp would let two concurrent
# writers interleave bytes into one file and mv would publish the mixture —
# the rename() is atomic, but only if each writer stages its own file.
tmpf=$(mktemp "${state_file}.XXXXXXXX") || exit 1
{
  printf '{"phase":"%s","light":"%s","ts":%s' "$phase" "$light" "$(date +%s)"
  [ -n "$round" ] && printf ',"round":%s' "$round"
  [ -n "$max" ]   && printf ',"max_rounds":%s' "$max"
  [ -n "$fail" ]  && printf ',"fail":%s' "$fail"
  [ -n "$pass" ]  && printf ',"pass":%s' "$pass"
  [ -n "$ttl" ]   && printf ',"ttl":%s' "$ttl"
  [ -n "$note" ]  && printf ',"note":"%s"' "$note"
  printf '}\n'
} > "$tmpf" 2>/dev/null

# Atomic swap: the status line may read at any instant and must never see a
# half-written file.
mv -f "$tmpf" "$state_file" 2>/dev/null

exit 0
