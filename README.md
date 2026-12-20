# Gate First

![A slug test fails before implementation and passes after the fix. A crashed check cannot count as a baseline.](docs/overview.svg)

Give one reviewer the acceptance criteria and a different agent the implementation. Prove the checks catch the missing behavior before asking anyone to fix it.

## Try it without an AI account

Use Bash, Node.js 22+, Git and `shasum` on macOS or Linux. From the checkout run `bash test.sh`. It uses disposable files and exercises a failing baseline, a passing implementation, a changed gate, empty output, a crash and a timeout. Failure messages during the test are expected.

For a hands-on example, create an empty directory and run these from the checkout.

```sh
demo=$(mktemp -d)
echo 'export const slug = x => x;' > "$demo/slug.mjs"
hash=$(shasum -a 256 example/check.mjs | cut -d ' ' -f1)
bash gate/gate-run.sh --phase baseline --cwd "$demo" --gate example/check.mjs --sha256 "$hash"
```

The check should exit 1. Keep the check fixed and change only the implementation.

```sh
echo 'export const slug = x => x.trim().toLowerCase().replaceAll(" ", "-");' > "$demo/slug.mjs"
bash gate/gate-run.sh --phase validate --cwd "$demo" --gate example/check.mjs --sha256 "$hash"
```

The second command exits 0. The example illustrates the runner protocol. A production check should also prove what stays unchanged.

## Use with agents

Copy the complete [gate directory](gate/) to an unused skill location or follow the [protocol](gate/SKILL.md) manually. The shell runner executes a Node program. Your agent host coordinates roles and permissions. The included prompts cover design, implementation, correction, triage and final review.

The most important distinction is between a broken implementation and a broken grader. A Node crash with no `FAIL:` line exits 2, so an agent cannot present it as proof of a failing baseline. The runner also rejects success without a `PASS:` line. See [the verdict logic](gate/gate-run.sh).

## Trust boundary

Review every check before running it. It inherits your process permissions. Use a disposable environment for unfamiliar code. Output may contain sensitive information. The optional session indicator writes under `~/.claude/gate-state` when a supported session ID exists. No model, cloud service or login is needed to use the runner.

The workflow draws on [disler/fusion-harness](https://github.com/disler/fusion-harness).
