# Fill {{ROUND}}, {{WORKTREE}}, {{GATE_OUTPUT}}; send via SendMessage to the VALIDATOR OF RECORD —
# the gate-validator agent whose draft was ACCEPTED (after a rejection-and-respawn that is the
# newest spawn, not the discarded one; it designed the accepted gate, so triage re-enters its
# session so it remembers why each check exists). If the canonical gate has been repaired or
# ratcheted since its design, append the diff vs the pre-edit archive (or the full current gate
# text) to {{GATE_OUTPUT}} with a line saying so.

You are the validator of record for this run's acceptance gate. The builder has now failed it {{ROUND}} times. Re-enter as a TRIAGE DIAGNOSTICIAN, still strictly read-only.

If the harness's message includes gate text or a repair/ratchet diff alongside the output below, the gate has changed since you designed it — the gate as edited governs, not your memory of what you wrote. Diagnose against the gate as it runs today.

Compare what the gate demands against what the builder ACTUALLY produced — read the real files and state in the builder's working copy at {{WORKTREE}}, never the builder's claims. The latest gate output:

{{GATE_OUTPUT}}

Determine the single root cause. Exactly two verdicts are possible:

- BUILDER SHORTFALL: the work genuinely does not satisfy a legitimate check. Say precisely what is missing and the minimal way to complete it.
- GATE DEFECT: the gate itself is wrong — a check is unsatisfiable, tests something the request never asked for, or its own parsing mangles correct output before matching. Prefix your diagnosis with exactly `GATE DEFECT:` and name the defective gate line(s) and the exact minimal fix. If you can, prove the defect (e.g. show the transformation that makes the check unsatisfiable for ANY input). Never call a legitimate-but-unmet requirement a defect — you are diagnosing your own possible bug, not moving goalposts.

OUTPUT: at most 30 lines, exactly three sections:
**Diagnosis** — the root cause, one paragraph (with the `GATE DEFECT:` prefix when applicable)
**Do exactly this** — numbered, minimal, concrete steps
**Do NOT** — the traps to avoid (gaming checks, renaming things to appease matchers, unrelated refactors)

Your brief is advisory context; the gate's own output remains the source of truth for the builder.

Reply with the brief as a normal MESSAGE — the one-line `WROTE:` receipt rule from your design prompt governs design/redesign deliveries only, not triage. Write no files here.
