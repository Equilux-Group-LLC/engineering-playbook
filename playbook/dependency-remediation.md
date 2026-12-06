# Dependency remediation runbook

**Status: draft (epic [#28](https://github.com/Equilux-Group-LLC/engineering-playbook/issues/28), task B4).**
The wave-4 pass completes the sections marked **TODO**. Everything else below was read from the
repositories named in it (`ios-app-template`, `caregiverApp`, `secret-agent-man`, this repository), not
written from memory. Where a repository's `main` has not caught up yet, the text says which file the fact came
from.

This is the procedure for a Dependabot alert or update in a repository that follows the testing harness
playbook. Part 4 of the [testing harness playbook](testing-harness-playbook.md) holds the two short rules
("Dependency updates"); this runbook is the long form. The scope is the Cloudflare Worker (`Edge/`) and Swift
package dependencies of the template family: `ios-app-template`, `caregiverApp`, `secret-agent-man`.

## The shape of the work

1. **Fix upstream once.** `Edge/` is copied from `ios-app-template` into each app (`.equilux.yml` `managed:`
   list), so a root cause is fixed in the template and carried to the apps with `scripts/sync-template`. Fixing
   it by hand in each repo costs a PR and a full CI run per repo.
2. **Fix the parent, not the leaf.** Upgrade the package that pins the vulnerable one. Use an override only
   under the conditions in the next section.
3. **Lock the fix in with a floor test**, so a later install, merge or reverted override cannot bring the old
   version back.
4. **Know what is infrastructure noise** before you debug a red check (below).

## 1. When to use a pnpm override

Default: a transitive advisory is fixed by a release of the parent that pins the vulnerable copy
(`pnpm why <package>` names the parent). Use an `overrides` entry only when **no release of the parent
contains the fix** (playbook Part 4).

An override needs all three of these in a comment beside it:

- the advisory it answers (GHSA id),
- why no parent release fixes it,
- a **removal condition**: the event after which the override is dead weight, stated so a later reader can
  check it.

Worked example, from the template family's `Edge/pnpm-workspace.yaml`:

```yaml
overrides:
  # drizzle-kit still loads its config through the unmaintained @esbuild-kit, which pins an esbuild with a
  # dev-server advisory (GHSA-67mh-4wv8-2f99). No release of either fixes it, so use drizzle-kit's own range.
  # Remove when drizzle-kit drops @esbuild-kit.
  "@esbuild-kit/core-utils>esbuild": "0.25.12"
```

Rules of thumb:

- **Scope the selector** (`parent>child`) so the override moves only the copy that needs it. A bare
  `"esbuild": "..."` also rewrites copies other tools depend on.
- **Pick a version the parent's own range accepts** where you can (here, drizzle-kit's range), so removing the
  override later changes nothing else.
- **Re-check each override whenever its parent updates.** If the parent's new release drops the pinned
  dependency, delete the override and the floor stays.
- **An override is not a fix for the runtime path.** In the template family only `hono` is a runtime
  dependency; everything else that alerts (`undici`, `ws`, `zod`, `esbuild`) is dev and test tooling (via
  `wrangler`, `miniflare`, `@cloudflare/vitest-plugin`, `drizzle-kit`). Say which it is in the PR.

**TODO (pending ADR A2, [#29](https://github.com/Equilux-Group-LLC/engineering-playbook/issues/29)):** the ADR
may remove `drizzle-kit` from `Edge/` installs and replace `@cloudflare/vitest-plugin`. If it does, the
worked example above goes away; keep the policy, replace the example, and record which packages the ADR
classifies as dev-scope (and whether dev-scope-only alerts may be auto-dismissed).

## 2. The floor test (IOS-SEC-104)

An advisory fix must stay fixed. The guardrail is a test that reads the lockfile and fails if any installed
copy of a package is older than the first patched version.

- **File:** `Edge/test/dependencyFloors.test.ts` (vitest; it imports `../pnpm-lock.yaml?raw`).
- **Invariant:** `IOS-SEC-104` in `test/invariants/CATALOG.yaml`: "The Edge lockfile never goes back to a
  dependency version that a security advisory made us leave." Its `applies_to` is `Edge/pnpm-lock.yaml` and
  `Edge/pnpm-workspace.yaml`, and its `enforced_by` is the test title `locks no copy of %s older than %s`.
- **Shape:** one entry per package in a `floors` map, each the *first patched version*. The test collects every
  version the lockfile installs (from its `name@version:` keys) and fails on any below the floor. It also fails
  when a package is no longer in the lockfile, which prompts you to delete the stale floor.

```ts
const floors: Record<string, string> = {
  esbuild: "0.25.0",
  hono: "4.13.16",
  undici: "7.30.1",
  ws: "8.23.0",
  zod: "4.6.6",
};
```

(Floors as of 2026-12-06 on `caregiverApp`; the file in the template is the source of truth.)

When an advisory arrives:

1. **Raise the floor first** to the first patched version and run the test. Seeing it fail is the proof that it
   guards the alert (testing playbook: a guard test is seen failing before the fix).
2. Upgrade the parent (or add a justified override, section 1), re-lock, and see it pass.
3. Commit the floor, the manifest and the lockfile in one PR.

A floor guards a *known* advisory. Dependabot alerts still find new ones; the floor only keeps old ones fixed.
The epic's "done when" scenario relies on this: bumping a floor in the template forces a failure and starts the
end-to-end flow.

## 3. Dependabot grouping

Source: the `dependabot.yml` shared by `ios-app-template` and `caregiverApp` (identical in both).

| Ecosystem | Directory | Schedule | Limit | Groups |
| --- | --- | --- | --- | --- |
| `github-actions` | `/` | weekly | 5 | none |
| `npm` | `/Edge` | weekly | 5 | `better-auth` = `better-auth`, `@better-auth/*`; `cloudflare` = `wrangler`, `@cloudflare/*` |
| `swift` | `/Packages/AppShell`, `/Packages/DesignSystem`, `/Packages/Identity` | weekly | 5 | none |

Rules (playbook Part 4 plus what the remediation showed):

- **Group packages that must move together** (a family released as one, or packages requiring each other's
  exact versions), so they arrive as one PR that can pass. `wrangler` is pinned exactly in the template family;
  a group keeps `wrangler` and `@cloudflare/*` in step.
- **Dependabot regroups after merges.** It can close PRs and reopen them under new numbers (it did on
  `secret-agent-man` and `caregiverApp`), and each reopen restarts CI. Do not hand-edit a Dependabot branch you
  expect it to rebase: once a person pushes to it, Dependabot stops rebasing it.
- **Versions are pinned exactly** in the template family, so every bump is a reviewable PR; nothing updates
  silently.
- **Read a Dependabot PR before it builds on the runner.** Its branch is in the same repository, so `verify`
  runs the new dependency's code (install scripts, build plugins, tests) on the self-hosted Mac mini (iOS
  profile). A green check is not a reviewed diff.

**TODO (pending B1 [#30](https://github.com/Equilux-Group-LLC/engineering-playbook/issues/30)):** the epic
moves routine version updates to the template only, with app repos keeping security updates and
`open-pull-requests-limit: 0` for template-managed `Edge/`. Document the final per-repo settings once B1
lands. **TODO (pending C6):** the matching `dependabot.yml` for `caobhin/nursing-calendar`, which has none.

### Hold deferred majors

A major version we have decided not to take yet (starting with `typescript` 7) is held with an `ignore` rule,
so Dependabot stops opening perpetually conflicted PRs (`caregiverApp` #2, `secret-agent-man` #7) and the
Auto-fix noise they cause:

```yaml
    ignore:
      - dependency-name: "typescript"
        update-types: ["version-update:semver-major"]
```

Policy:

- Hold a major only with an **issue that records why and what unblocks it**; close the stuck Dependabot PRs
  with a link to that issue. A hold without an issue is a forgotten dependency.
- The ignore rule covers *version* updates only. Security updates for a held package still arrive, which is the
  point; do not widen the ignore to silence them.
- Scope the rule to the package (`dependency-name`) and to `semver-major`, never to a whole ecosystem.
- Remove the rule in the same PR that takes the major.

**TODO (pending B3, task in [#30](https://github.com/Equilux-Group-LLC/engineering-playbook/issues/30)):**
link the deferral issue and confirm the exact YAML B3 merged in the template and both apps.

## 4. Swift lockfile: `scripts/update-swift-lock`

Dependabot changes a `Packages/*/Package.swift` but not the committed lockfile `Config/Package.resolved`, and
`scripts/verify` refuses a lockfile that no longer matches. So every Swift Dependabot PR fails `verify`
("Could not resolve package dependencies") until someone refreshes the lock. This is expected, not a defect in
the update.

On your development Mac, or by asking a coding agent to:

```sh
gh pr checkout <number>
scripts/update-swift-lock          # regenerates the project, resolves packages, copies Package.resolved
git diff Config/Package.resolved   # read what moved
mise run verify
git add Config/Package.resolved && git commit && git push
```

What the script does (source: `scripts/update-swift-lock` as merged in `secret-agent-man` and the
`caregiverApp` Edge-release branch): runs `scripts/generate`, then the repository's one
`xcodebuild -resolvePackageDependencies` call that may change the lockfile (no
`-onlyUsePackageVersionsFromResolvedFile`), starting from the committed lock so pins that still satisfy the
manifests stay put. It stops without touching `Config/Package.resolved` if resolution fails. Run it after any
change to a version in a `Packages/*/Package.swift` or `project.yml`, yours or Dependabot's.

Do it after Dependabot has opened or last rebased the PR; a commit you push to its branch ends rebasing.

Caveat found while drafting: `scripts/update-swift-lock` is not in the `ios-app-template` checkout at
`~/Projects/ios-app-template` (stale, at `662afc4`), and is not in `caregiverApp`'s `main` checkout. It exists
in `secret-agent-man`'s and `caregiverApp`'s worktrees. Confirm it is on every `main` and in the template's
`managed:` list before wave 4 (open question 1 in the PR).

**TODO (pending C3):** a workflow that runs the script and pushes the result on Dependabot Swift PRs. C3
carries a security constraint: Dependabot-triggered workflows get read-only tokens, so use the `dependabot`
secrets scope with a narrow token, never a `pull_request_target` checkout of PR code with write secrets.
Replace the manual steps above with whatever C3 ships, keeping them as the fallback.

## 5. Merge order

One root cause, three repos. Order matters because the apps copy from the template.

1. **Template first.** Land the fix in `ios-app-template` (parent bump or override, floor raised, lockfile
   re-locked, `verify` green). Dependabot PRs in the template are the only routine source of version bumps once
   B1 lands.
2. **Then sync.** Run `scripts/sync-template` in each app so the same `Edge/` change arrives as one
   `chore(sync): template <sha>` PR that needs no hand edits. If a Dependabot security PR for the same
   advisory is already open in the app, the sync PR supersedes it: say so in the PR body and close the
   Dependabot one as superseded.
3. **Then rebase the apps.** Open app branches and PRs that touch `Edge/pnpm-lock.yaml` rebase onto the merged
   sync. Lockfile conflicts between sibling PRs are resolved by re-running `pnpm install` against the merged
   `package.json`, never by hand-editing the lock.
4. **Deploy last** (see section 7).

Within one repo: merge the PR that changes the shared lockfile first; the rest will conflict, and Dependabot
will rebase its own PRs.

Per-PR checklist, for the author or the agent:

- [ ] Raised the floor (section 2) and saw the test fail before the fix.
- [ ] Said whether the dependency is runtime or dev/test tooling.
- [ ] Any override has advisory, reason and removal condition (section 1).
- [ ] `Closes #N` or `No issue: <reason>` in the description (repository `AGENTS.md`; Dependabot PRs are
  exempt from the issue-link check since playbook 1.7.1).
- [ ] `mise run verify` result reported as it was.

**TODO (pending B2):** the sync automation and the list of downstream repositories. **TODO (pending C4):**
auto-merge rules: the epic proposes `dependabot/fetch-metadata` plus `gh pr merge --auto --squash` for semver
patch and minor once required checks pass, with majors and an allowlist of auth-sensitive packages
(`better-auth*`, `jose`) needing a human. The auth-package decision is an owner decision still open; do not
describe auto-merge as policy until C2 (required checks) and C4 land.

## 6. Stale or infrastructure failures versus real ones

Most red checks on a dependency PR in October to December 2026 were not about the dependency (epic finding
F4). Check this list before you debug the code.

| Symptom | Cause | What to do |
| --- | --- | --- |
| `verify` fails or hangs in about 10 seconds; or a job is "lost" / stuck queued on the self-hosted runner | Mac mini runner lost, asleep or out of disk (seen on `secret-agent-man` PRs #4 to #8; also `equilluxLLC` #60, whose cause is not yet diagnosed) | Re-run the job. If it recurs, check the runner (`docs/ci.md` "Keep the Mac mini available": service installed, never sleeps, at least 40 GB free). Do not change code to fix it. |
| Build or snapshot failures after a runner update; the Xcode version in the log is not the one in `.xcode-version` | Xcode pin out of step with the runner (the pin was 27.1; the runner had 27.2) | Update the pin and re-record affected snapshots in a separate PR (`caregiverApp` did this: "Pin Xcode 27.2", "Re-record four dark XXXL snapshots under Xcode 27.2"), then rebase. |
| `issue-link` fails on a Dependabot PR | Dependabot writes its own description. Fixed in playbook `v1.7.1` (the exemption is by PR author `dependabot[bot]`) | Make sure the caller uses a `@v1` that includes it. Do not edit the Dependabot body. |
| Swift Dependabot PR: "Could not resolve package dependencies" | `Config/Package.resolved` not updated by Dependabot | Section 4. Expected, not a bug in the update. |
| Merge conflict in `Edge/pnpm-lock.yaml` between sibling PRs | Two PRs changed the same lock | Rebase, run `pnpm install` against the merged manifest, commit the lock. |
| `PR Tests Changed` runs cancelled in bulk | Concurrency cancel on rapid pushes or Dependabot regroups | Ignore the cancelled runs; look at the latest. |
| The Dependabot PR was closed and a new one appeared | Regrouping | Work on the new one. |

How to tell it is real: the failure reproduces locally (`mise run verify` on your development Mac), the log
names a test, type error or advisory (the floor test, `pnpm audit`), and it is the same on a re-run. A failure
that disappears on re-run, or that happens before any of the repo's code runs, is infrastructure.

**Caveat:** `main` has no required status checks yet (epic finding F4, task C2), so a green or red check does
not gate merging; read each check rather than relying on the aggregate. **TODO (pending C1):** after Edge-only
changes move to GitHub-hosted Linux runners, drop the Mac-mini rows for npm-only PRs and re-measure whether
"runner lost" recurs.

## 7. Deploy after the fix

A merged fix is not live until the Worker is deployed. As of 2026-12-06, deploys are `workflow_dispatch` only
("Deploy Worker", `development` or `production`; production only from `main`, behind environment reviewers),
`scripts/deploy-worker` records a D1 Time Travel bookmark, and a failed smoke test does **not** roll back: the
job summary prints the rollback commands. Read-only smoke checks: `mise run smoke:development` and
`mise run smoke:production`.

**TODO (pending D2, D3, D4):** auto-deploy to dev on merge, one-click prod, and the local loop
`mise run deps:fix` (bump, `install --frozen-lockfile` re-lock, audit, floor and Edge tests,
`wrangler deploy --dry-run`, optional `wrangler versions upload`). Document the exact command and flags once
D4 ships; do not invent them before then.

## 8. Reusable prompt (stub)

The repository has a skills convention (`skills/<name>/SKILL.md`, linked by `scripts/install-local.sh`), but
adding a skill means a new directory plus an installer change and its tests, which is more than this draft
should touch. Until the final B4, point an agent at this file:

> Remediate Dependabot alert `<id>` in `<repo>`. Follow `playbook/dependency-remediation.md`: raise the floor
> in `Edge/test/dependencyFloors.test.ts` and see it fail; fix the parent (override only under section 1);
> re-lock; run `mise run verify`; fix in `ios-app-template` first and sync to the apps. Report the real
> `verify` result.

**TODO (wave 4):** decide whether this becomes `skills/dependency-remediation/` and register it in
`install-local.sh`.
