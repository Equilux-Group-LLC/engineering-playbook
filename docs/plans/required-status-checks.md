# Plan: required status checks on the default branch (epic #28, task C2)

**Status:** Dropped by the owner on 2026-12-23: not possible on GitHub Free, so C2 is no longer tracked. The plan is
kept in case the GitHub plan changes. Nothing in this document has been applied. Every write below needs the owner's explicit
approval, per repository.
**Decision D1 (2026-12-06): stay on the GitHub Free tier.** Sections 4 to 7 therefore stay *dormant*: they apply only
if the plan changes. Section 9 is the plan that works on Free, and it replaces what the table in section 1 says about
option c: C4 and workstream D go ahead in a form that needs no paid plan.
**Update (2027-01-01):** `nursing-calendar` moved from `caobhin` to `Equilux-Group-LLC`, which is also on the Free plan,
so D1 and its effect are unchanged. Where section 1 treats it as a personal repo, read it as an org repo: option b would
now cover it too, and option a would not need a paid plan for `caobhin`.
**Date:** 2026-12-06 (state read with read-only `gh api` calls on this date)
**Related:** Equilux-Group-LLC/engineering-playbook#28 (epic), #31 (workstream C); depends on task C1 (the
aggregate `PR Checks` job in the shared `verify.yml`); unblocks C4 and workstream D.

## 1. The blocker found: GitHub Free cannot enforce this on the private repos

Every private repo in scope returns HTTP 403 ("Upgrade to GitHub Pro or make this repository public") from both
the branch-protection and the rulesets endpoints. The org `Equilux-Group-LLC` is on the `free` plan with one seat;
`caobhin` has no paid plan. So on those repos:

- Required status checks cannot be configured, and any protection that existed from before cannot be read.
- Auto-merge cannot work either (it needs a branch rule with required checks), so C4 is blocked by the same thing.
- `allow_auto_merge` is `false` in all of them, and enabling the setting alone would not help.

Only `engineering-playbook` (public) has rulesets, and it already requires checks (see the table).

**Owner decision D1 (blocks C2 for 6 of 7 repos).** Pick one:

| Option | Effect | Cost / risk |
| --- | --- | --- |
| a. Org to GitHub Team, `caobhin` to GitHub Pro | Rulesets, required checks and auto-merge work on all private repos. | Paid; check current pricing. One seat today, so small. |
| b. Org to Team only | Covers the four org repos; `nursing-calendar` (personal repo) stays unenforced. | Cheaper; leaves one repo uncovered. |
| c. Stay on Free | No server-side enforcement. The only substitute is a convention: the agent or human merges only when `gh pr checks` is green. | C4 auto-merge and workstream D cannot ship. Not recommended. |

Owner chose **c** (Free); a and b are paid, so they are off the table for now. Sections 4 to 7 assume a or b and is written so the API calls are ready once the plan
changes. Before relying on any of it, re-run the "verify the plan" step in section 6: it is one read-only call.

## 2. Current state per repo

| Repo | Default branch | Protection / ruleset (readable?) | Required checks now | Auto-merge allowed | Admin |
| --- | --- | --- | --- | --- | --- |
| Equilux-Group-LLC/ios-app-template | `main` | Not readable (403, Free plan) | None enforceable | no | yes |
| Equilux-Group-LLC/caregiverApp | `main` | Not readable (403) | None enforceable | no | yes |
| Equilux-Group-LLC/secret-agent-man | `main` | Not readable (403) | None enforceable | no | yes |
| Equilux-Group-LLC/equilluxLLC | `main` | Not readable (403) | None enforceable | no | yes |
| Equilux-Group-LLC/engineering-playbook | `main` | Ruleset "protect main" (id 24399235), active; no legacy protection | `Lint and test toolkit`, `secrets / Secret scan (gitleaks)`, `PR closes its issue`; `strict: true` | **yes** | yes |
| Equilux-Group-LLC/nursing-calendar | **`develop`** (`main` also exists; PRs target `develop`) | Not readable (403) | None enforceable | no | yes |

`engineering-playbook` also has two tag rulesets ("Immutable version tags", "Protect major tags"). Its "protect main"
bypass actors are `OrganizationAdmin` and repository role 5 (admin), both with mode `pull_request`, and it requires
0 approving reviews. That is the model to copy for the other repos.

Merge methods are all enabled (merge, squash, rebase) everywhere. `delete_branch_on_merge` is on only in
`equilluxLLC`, `engineering-playbook` and `nursing-calendar`.

## 3. Check names that run on PRs today

Names below are the check-run names as they appear in the status rollup (`gh pr view N --json statusCheckRollup`),
which is the string a required-check rule matches on. The workflow name (left of the pipe in the rollup) is not part
of it.

| Repo | Checks on a normal PR | Notes |
| --- | --- | --- |
| ios-app-template, caregiverApp, secret-agent-man | `verify / Decide what verify runs`, `verify / Verify (build / lint / types / tests / coverage)`, `secrets / Secret scan (gitleaks)`, `conformance / Conformance (harness structure)`, `issue-link / PR closes its issue`, `tests-changed / Tests changed with code`, `review / Independent review` | On Dependabot PRs `review` reports a bare `review` check as SKIPPED. `tests-changed` and `issue-link` appear twice when a run was cancelled and re-run (the cancelled one stays in the rollup). |
| equilluxLLC | Same as above minus `conformance`, plus `E2E (Playwright)` | `review / Independent review` failed on PR 66; it must never be a required check. |
| engineering-playbook | `Lint and test toolkit`, `secrets / Secret scan (gitleaks)`, `PR closes its issue` | Does not use the shared `verify.yml`. |
| nursing-calendar | `Verify (build / lint / tests)`, `Secret scan (gitleaks)`, `tests-changed / Tests changed with code`, `Independent review`, `Issue links` | Does not use the shared `verify.yml` yet; names differ from every other repo. `Independent review` and `Issue links` are SKIPPED on Dependabot PRs. |

**The aggregate job now exists (updated 2026-12-23).** C1 shipped it in the shared `verify.yml`. In `ios-app-template`,
`caregiverApp` and `secret-agent-man` it reports as `verify / PR Checks`, which is the name a rule would use. The caller
*workflow* is also named `PR Checks`; that is a different thing. `equilluxLLC` pins an older playbook release and does
not have the job yet.

## 4. Proposed rule per repo

### 4.1 What to require

Require **one** check: the aggregate. Do not require the individual checks, for two reasons:

1. **Path filtering.** A *workflow* skipped by a `paths:` filter reports nothing, so a rule that names it waits forever.
   A *job* skipped by `if:` reports as skipped, which counts as passing. The aggregate must therefore be a job
   with `if: always()` and `needs:` on every real job, failing when any need is `failure` or `cancelled` and passing
   when needs are `success` or `skipped`.
2. **Flaky or optional jobs.** `review / Independent review` can fail or skip; `E2E (Playwright)` and the Swift
   job are path-dependent. They stay informational unless the aggregate includes them on purpose.

If the aggregate should cover `secrets`, `issue-link` and `tests-changed`, C1 must list them in its `needs:`. If it
does not, add those three as additional required checks (each is an always-running workflow; verify that before
requiring it). This is an open question for C1: **Q1.**

### 4.2 Ruleset JSON (the four private org repos on `main`)

Rulesets over legacy protection: `engineering-playbook` already uses them, they can bypass per actor, and they stack.
Save as `ruleset.json`; replace `CHECK_CONTEXT` with the observed name from section 3.

```json
{
  "name": "protect main",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "bypass_actors": [
    { "actor_id": null, "actor_type": "OrganizationAdmin", "bypass_mode": "pull_request" },
    { "actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "pull_request" }
  ],
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": false,
        "do_not_enforce_on_create": false,
        "required_status_checks": [
          { "context": "CHECK_CONTEXT", "integration_id": 15368 }
        ]
      }
    }
  ]
}
```

Notes on the choices:

- `integration_id: 15368` is GitHub Actions, as in the playbook's own ruleset. It stops another app from posting a
  fake status of the same name.
- There is deliberately **no `pull_request` rule** here. Requiring a PR would stop direct pushes to `main`; if the
  owner pushes to `main` directly in some repo, that is a separate decision (**Q2**). The playbook ruleset does
  require PRs with 0 reviews, so adding `{"type":"pull_request","parameters":{"required_approving_review_count":0,"dismiss_stale_reviews_on_push":false,"require_code_owner_review":false,"require_last_push_approval":false,"required_review_thread_resolution":false,"allowed_merge_methods":["merge","squash","rebase"]}}` copies it exactly.
- Bypass mode `pull_request` means admins can bypass only through a PR, not by pushing. That is the same as the
  playbook ruleset. It is the escape hatch if the check name is wrong.

Apply (one repo at a time, after approval):

```bash
gh api -X POST repos/Equilux-Group-LLC/<repo>/rulesets --input ruleset.json
```

### 4.3 `nursing-calendar` (target `develop`)

Same JSON, with one change: `"include": ["refs/heads/develop"]` (not `~DEFAULT_BRANCH`, so it is explicit, and a
second ruleset for `refs/heads/main` can be added later). Until the repo adopts the shared `verify.yml`, require
`Verify (build / lint / tests)` directly. Check first that this job always runs on PRs to `develop` (look for a
`paths:` filter in its workflow). Required context must be exactly the name in section 3.

### 4.4 `engineering-playbook`

Already enforced with `strict: true`. No change needed for C2. Optional follow-up: once the playbook's own CI has an
aggregate, replace the three checks with it. Out of scope here.

### 4.5 `strict` (require branches to be up to date)

Proposal: `strict_required_status_checks_policy: false` on the five private org repos; keep `true`
on the playbook as it is.

Why not `true` there: with it on, every merge makes each other open PR "out of date", and GitHub will not let it merge
until it is updated and CI is re-run. Dependabot behaves as follows:

- It rebases its own PR automatically when it conflicts with the base branch, and on `@dependabot rebase`. It does
  not rebase merely because the base moved, so a PR that is only behind (no conflict) sits blocked until someone
  updates it.
- Each rebase re-runs the whole workflow. The epic's finding F3 is that this already costs three CI runs per bump
  on one Mac mini. Strict mode would multiply it: N queued Dependabot PRs cost up to N(N-1)/2 re-runs.
- Lockfile conflicts between sibling PRs (`Edge/pnpm-lock.yaml`) are the common case, and for them Dependabot does
  rebase, so strict mode would not add a new failure there; it would add the "behind but clean" stall.

The cost of `false`: a PR can merge green against an old base and break `main`. This is already covered because
`main` runs `verify` after each merge. Revisit once C4 auto-merge is live; GitHub's merge queue (a Team feature) is
the better answer to "up to date" than strict mode. **Q3.**

### 4.6 Bypass actors

As in the playbook ruleset: org owner/admin and repo role admin, `pull_request` mode. No app or Dependabot bypass.
Dependabot PRs must pass the aggregate like everyone else, which is the point of C4.

## 5. Risks

| Risk | Effect | Mitigation |
| --- | --- | --- |
| Wrong check name (typo, or `verify / PR Checks` vs `PR Checks`) | Every PR waits forever for a check nobody reports. | Read the name from a real run; create the ruleset with `"enforcement": "evaluate"` first (needs Team on private repos), look at the "would have blocked" insight, then switch to `active`. Admin bypass stays available. |
| Aggregate never reports because the workflow itself is path-filtered | Same as above, only on some PRs (for example docs-only). | The caller workflow must have no `paths:` filter at all; filtering happens inside as job-level `if:`. Test with one docs-only and one code PR in each repo. |
| Aggregate treats `skipped` as failure | Docs-only PRs blocked. | C1 test: all needs skipped gives pass. |
| Aggregate treats `cancelled` as pass | A cancelled run (concurrency) lets a red PR merge. | C1 test: any `cancelled` or `failure` need gives fail. Note the rollups show cancelled duplicates today. |
| Required check is `review / Independent review` | Blocked by a failing or skipped reviewer. | Never require it. |
| Dependabot PR where `review` and `issue-link` are skipped | Fine if the aggregate allows skipped. | Same C1 test. |
| Adopt-before-release | Repo requires a check that its pinned `verify.yml@v1` cannot produce. | Rollout order below. |
| Reusable workflow pinned by tag (`@v1`) | Apps do not see C1 until the tag moves and each repo bumps its pin. | Step 3 of the rollout confirms the new name on a PR per repo. |

## 6. Rollout order

0. **Owner decision D1** (plan upgrade). Nothing below works on the private repos without it.
   Verify: `gh api repos/<repo>/rulesets` returns `[]` or a list, not 403.
1. **C1 released.** Aggregate merged to `engineering-playbook` `main` and the tag moved (this is the release
   process; no tag is created by this plan).
2. **Each repo adopts it:** bump its `verify.yml` pin, open a PR, and let it run. Read the observed check name from
   that PR's rollup: `gh pr view <n> --repo <repo> --json statusCheckRollup --jq '.statusCheckRollup[].name'`.
   Also run one docs-only PR and confirm the aggregate reports success. `nursing-calendar` first needs to adopt the
   shared workflow or accept the direct-name option in 4.3.
3. **Enable the ruleset** per repo, in this order (lowest risk first): `ios-app-template`, `secret-agent-man`,
   `caregiverApp`, `equilluxLLC`, `nursing-calendar`. Wait for one green PR merge in each before the next. The
   template goes first because the apps inherit from it and it has the least traffic.
4. Record the final names and the rollback line in each repo's README or in this file.
5. Only then C4 (turn on auto-merge) and D.

## 7. Rollback, per repo

Find the id, then disable or delete. Disabling keeps the rule for re-enabling and is the faster, lower-risk first
move.

```bash
id=$(gh api repos/<owner>/<repo>/rulesets --jq '.[] | select(.name=="protect main") | .id')
gh api -X PUT repos/<owner>/<repo>/rulesets/$id -f enforcement=disabled   # first move
gh api -X DELETE repos/<owner>/<repo>/rulesets/$id                         # full removal
```

One per repo: `Equilux-Group-LLC/ios-app-template`, `Equilux-Group-LLC/secret-agent-man`,
`Equilux-Group-LLC/caregiverApp`, `Equilux-Group-LLC/equilluxLLC`, `Equilux-Group-LLC/nursing-calendar`. For
`engineering-playbook` no change is applied, so no rollback. If a PR is already stuck, an admin can merge it with
the bypass (mode `pull_request`) before the ruleset is changed.

The rollback is the same API surface as the change, so it is blocked by the same 403 if the plan lapses. Keep admin
access to the settings UI as the fallback.

## 8. Approvals needed from the owner

1. ~~D1~~ Decided: stay on Free. Remaining approvals apply only if that changes, plus section 9.
2. Approval to create a ruleset in each of the five repos, one by one, after steps 1 and 2 of the rollout.
3. **Q1:** should the aggregate cover `secrets`, `issue-link` and `tests-changed`, or are those required separately?
4. **Q2:** may direct pushes to the default branch stay possible, or add the `pull_request` rule?
5. **Q3:** `strict` off on the app repos (recommended) or on?
6. **Q4:** include `nursing-calendar` and its `develop`-branch target, and adopt the shared `verify.yml` there first?
7. Whether the playbook stays out of C2's scope (recommended: it is already enforced).
8. Permission, per repo, to set `allow_auto_merge` when C4 starts (separate approval then).

## 9. The plan on the Free tier (current decision)

Policy: until the owner says otherwise, all code work and related platforms depend only on the free account tier
(recorded in `AGENTS.md`).

- **C2 for the five private repos: not applicable.** Nothing can be enforced server-side. Do not create rulesets or
  protections; the API refuses. Keep section 4's JSON for a future plan change.
- **`engineering-playbook`:** already enforced and free (public repo). No change.
- **C1 still ships.** The aggregate `PR Checks` job stays useful as the single signal a human, an agent or a workflow
  reads, even though GitHub cannot enforce it.
- **Convention in place of enforcement:** merge only when the aggregate (or `gh pr checks`) is green. The owner
  merges every PR by hand except the routine Dependabot PRs below, so this holds in practice.
- **C4 without GitHub auto-merge** (approved by the owner on 2026-12-06; on in `ios-app-template` since 2026-12-24).
  Native auto-merge needs a branch rule on private repos, so it is unavailable. Merging through the API needs no
  branch rule, so `.github/workflows/dependabot-merge.yml` does it, with its rules in `scripts/dependabot-merge.sh`:
  - It starts on `workflow_run`, after each pull request workflow completes, and never checks out pull request code.
  - It merges only a Dependabot PR of an allowed update type whose `verify / PR Checks` succeeded on the head SHA, with no
    other check red or unfinished, and passes that SHA to `gh pr merge --match-head-commit`.
  - Its rules are the PR's review (owner, 2026-12-27, #62), so it also refuses a PR that changes anything but npm manifests
    and lockfiles, or whose lockfile adds a package, an npm install script or a source outside the npm registry. It posts
    the verdict on the PR before it merges.
  - The merge uses the template sync's GitHub App (`contents` and `pull-requests` write), because a merge made with
    `GITHUB_TOKEN` starts no workflows. PRs that change `.github/` stay with a person, so it asks for no
    `workflows` permission.
  - It is off until a repository sets the variable `DEPENDABOT_MERGE`; `dry-run` only reports.
  - GitHub enforces none of this: a bug in it can merge a red PR. Keep it narrow and its tests complete.
- **Revisit** when a paid plan is acceptable: then apply sections 4 to 7.
