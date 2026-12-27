# ADR-0003: Reduce or isolate dev-tooling dependencies

**Status:** Accepted. The owner decided A2.3, A2.4 and C4 on 2026-12-06, and accepted the recommendations for options
1, 2 and 5 on 2026-12-23 (see "Owner decisions"). Options 1 and 5 are not carried out yet.
**Date:** 2026-12-06 (C4 amended, and options 1, 2 and 5 decided, 2026-12-23)
**Deciders:** engineering-playbook owner
**Related:** epic Equilux-Group-LLC/engineering-playbook#28 (workstream #29, task A2, issue #41); churn report
(`scripts/dep-churn-report`, playbook PR #38, posted on #28)

## Context

The Dependabot clean-up of 2026-12-06 took one coordinating session, four child sessions and about 15 hand-merged
PRs, and the epic asks whether less dependency surface would make the next one cheaper. This ADR scores five ways of
doing that against what the five in-scope repositories contain today.

### What was measured

All numbers below were read on 2026-12-06 and can be reproduced:

- **Alerts:** `gh api repos/<repo>/dependabot/alerts?state=open,fixed,dismissed,auto_dismissed`, all pages, for the
  five repositories. Scope is Dependabot's own `dependency.scope` field.
- **Parents:** the default-branch lockfiles (`pnpm-lock.yaml` snapshots, `package-lock.json`) at
  ios-app-template `dab38cf`, caregiverApp `a2f7345`, secret-agent-man `0855b7f`, equilluxLLC `a213ec0` and
  nursing-calendar `develop` `b861a51`.
- **PRs and CI minutes:** the corrected report on #28: 36 Dependabot PRs and about 991 CI minutes (295 / 392 / 280 /
  24 / 0). The report cannot tie most PRs to single alerts, because they are grouped, so this ADR does not claim a
  per-option PR saving.

### The alerts (93 rows, all `fixed` today, none dismissed)

| Repo | Rows | undici | ws | sharp | zod | esbuild | hono |
|---|---|---|---|---|---|---|---|
| ios-app-template | 20 | 8 | 0 | 0 | 1 | 1 | 10 |
| caregiverApp | 21 | 8 | 1 | 0 | 1 | 1 | 10 |
| secret-agent-man | 21 | 8 | 1 | 0 | 1 | 1 | 10 |
| equilluxLLC | 11 | 8 | 1 | 2 | 0 | 0 | 0 |
| nursing-calendar | 20 | 17 | 0 | 3 | 0 | 0 | 0 |
| **Total** | **93** | **49** | **3** | **5** | **3** | **3** | **30** |

Each `hono` advisory is reported twice (once for `Edge/package.json`, once for `Edge/pnpm-lock.yaml`): the 30 rows
are 15 distinct advisories. The 93 rows are 78 distinct repository-and-advisory pairs.

### Where each alerted package comes from (today's lockfiles)

| Package | Pulled in by | Evidence |
|---|---|---|
| `undici`, `ws`, `sharp` (57 rows) | `miniflare`, which `wrangler` pulls in. `@cloudflare/vitest-plugin` pulls in the same `miniflare` version. | Same `miniflare` version in the plugin and `wrangler` snapshots of the template family; in nursing-calendar and equilluxLLC (no plugin) `wrangler` alone reaches all three. |
| `zod` (3 rows) | `@cloudflare/vitest-plugin` (the alerted copy was `zod@4.6.5`; `better-auth` and `better-call` use a separate 4.6.7 copy, which is also a direct runtime dependency). | Parent of `zod@4.6.5` in the template lockfile before the fix; `zod@4.6.6` still comes only from the plugin today. |
| `esbuild` 0.18 (3 rows) | `drizzle-kit` → `@esbuild-kit/esm-loader` → `@esbuild-kit/core-utils`, held at 0.25.12 by one `overrides` entry in `Edge/pnpm-workspace.yaml`. | Lockfile snapshots. |
| `hono` (30 rows) | Direct dependency, the only runtime package in the list. | `Edge/package.json` `dependencies`. |

Two facts shape everything below:

1. **`wrangler` is the largest single source: 57 of the 93 rows, in all five repositories.** None of the five options
   removes it, because `wrangler` is the deploy tool. Options 1 and 2 touch only the template family and only 6 rows
   between them.
2. **Dependabot's scope label is not reliable on its own.** It marks `esbuild` as `runtime`, although the only path to
   it is `drizzle-kit`, a `devDependencies` entry. By Dependabot's label there are 60 `development` rows and 33
   `runtime` rows. By real parent there are 63 dev-tooling rows (57 `miniflare`, 3 plugin `zod`, 3 `drizzle-kit`
   `esbuild`) and 30 runtime rows (all `hono`).

### How the template family shares `Edge/` today

The epic says apps inherit `Edge/` through `.equilux.yml` `managed:`. They do not: `managed:` in the template and in
caregiverApp lists `.github/`, scripts, lint configuration, `.claude/` and one `AGENTS.md` block, and no `Edge/` path.
`Edge/` is copied once, when the app is created. Comparing the git trees of `main`:

| Pair | `Edge/` files | Paths that differ |
|---|---|---|
| ios-app-template vs secret-agent-man | 52 vs 52 | 1 (`wrangler.toml`) |
| ios-app-template vs caregiverApp | 52 vs 63 | 21: app routes (`households`, `invites`, `membership`), migrations 0002 to 0004, `schema.ts`, `app.ts`, `db.ts`, `integration.ts`, `routes/account.ts`, the iOS contract, README, `wrangler.toml` and three tests |

`package.json`, `pnpm-lock.yaml` and `pnpm-workspace.yaml` are byte-identical in all three repositories, so the same
alerts appeared in all three at once. The apps edit shared files in place (`app.ts`, `db.ts`, `schema.ts`).

## Options, scoring and recommendation

"Rows removed" counts the 93 alert rows above that the option would have prevented. "Test fidelity lost" is what the
Edge tests can no longer prove.

| # | Option | Rows removed | Effort | Test fidelity lost | Recommendation |
|---|---|---|---|---|---|
| 1 | Take `drizzle-kit` out of `Edge/` installs | 3 (`esbuild`), plus one override and the unmaintained `@esbuild-kit` chain | S | None | **Accepted: do it** |
| 2 | `@cloudflare/vitest-plugin` → plain `vitest` | 3 (`zod`); `undici`, `ws`, `sharp` stay because `wrangler` keeps `miniflare` | L | High: the tests run against a real D1 | **Accepted: keep the plugin** |
| 3 | Classify dev-scope alerts, maybe auto-dismiss | 0 removed; hides up to 57 rows | S (classify) or S (rule) | None, but visibility is lost | **Decided (A2.3): classify, no auto-dismiss rule now** |
| 4 | Single source for `Edge/` | 0 directly; stops one root cause being fixed three times | M | None | **Decided (A2.4): keep copy-and-sync, sync four toolchain files** |
| 5 | Standardise the toolchain | 0 | S for pnpm repos, M for equilluxLLC | None | **Accepted: pnpm and exact pins everywhere; release-age delay for pnpm repos** |

### Option 1: take `drizzle-kit` out of `Edge/` installs

**Evidence.** `drizzle-kit` is used by one script (`db:generate`) and one file (`drizzle.config.ts`, which imports
`defineConfig` from it). It is a `devDependencies` entry in every `Edge/package.json`. `better-auth` and `auth` list it
only as an optional peer. The override comment in `Edge/pnpm-workspace.yaml` already says it should go "when
drizzle-kit drops `@esbuild-kit`". The only alert it caused (`esbuild` 0.18, GHSA-67mh-4wv8-2f99, a development-server
advisory) was open in the template from 2026-10-18 to 2026-12-06.

**Choice.** Run it pinned and on demand: `"db:generate": "pnpm dlx drizzle-kit@0.31.11 generate"`. Replace the
`defineConfig` import in `drizzle.config.ts` with a plain `export default { ... } satisfies` object so `typecheck`
does not need the package. Delete the override.

**Costs and risks.**

- `dlx` has no lockfile, so the version is pinned in the script, not integrity-checked by `pnpm install`. A guard test
  asserts that `drizzle-kit` is absent from `Edge/package.json` and that the script pins an exact version. This is the
  trade for removing the chain.
- `db:generate` needs network access. It runs only when someone changes `src/schema.ts`.
- A separate tooling workspace with its own lockfile was considered and rejected: Dependabot scans every manifest, so
  the same alert would come back.

### Option 2: `@cloudflare/vitest-plugin` → plain `vitest`

**Evidence.**

- Removing the plugin removes only the extra `zod` copy. `wrangler` still depends on the same `miniflare` and so on
  `undici`, `ws` and `sharp`. Today's lockfile shows both parents on the same version.
- The tests are not Hono-only. The shared setup applies the real SQL migrations to a real local D1
  (`applyD1Migrations(env.DB, env.TEST_MIGRATIONS)`), the harness wipes `sqlite_master` tables through `env.DB`, and
  the tests import `env` from `cloudflare:workers`. The template has 10 test files plus a Better Auth contract test,
  and caregiverApp adds `households` and `invites`.
- A plain `vitest` run has no D1. It would need a substitute: a native SQLite binding (a new install-script
  dependency), or an in-process `miniflare` (the packages this option is meant to remove).
- `app.request()` is a good fit for the route tests that do not touch D1. It does not exercise drizzle-on-D1,
  `env.DB.batch`, migrations applied from the real files, or Better Auth on D1.

**Choice.** Do not do it now. The saving (3 `zod` rows, no `undici`/`ws`/`sharp`) is smaller than the fidelity lost.
Keep the plugin. Revisit if the plugin is again the sole parent of a runtime-relevant alert, or if Workers D1 gains an
official in-process test binding.

### Option 3: classify dev-scoped alerts, and the auto-triage rule

**Facts for the decision.**

- All 93 rows reached `fixed` through ordinary bumps, and none was ever dismissed. A dismissal rule would have saved
  no remediation work that was not already needed: a `wrangler` bump arrives weekly anyway through the `cloudflare`
  group, and dismissing an alert does not stop version-update PRs.
- A dismissal rule must be written on package name and scope together, never on scope alone, because the scope label
  is wrong for `esbuild` and `zod` is both a dev copy and a direct runtime dependency.
- The dev rows are not all low: every repository had 5 to 7 `high` dev rows (template 5, caregiverApp and secret-agent-man 6, equilluxLLC and
  nursing-calendar 7). Whether
  a high-severity advisory in a local dev server or test runner is tolerable is a risk judgement, not a fact the data
  settles.

**Classification (proposed, safe to adopt now).** Record, in the weekly report (E1) and in the runbook, that these
packages are dev-tooling only: `miniflare`, and `undici`, `ws` and `sharp` when their parent is `wrangler` or
`@cloudflare/vitest-plugin`; `esbuild`, `@esbuild-kit/*` and `drizzle-kit`. Never classify as
dev-tooling: `hono`, `better-auth`, `@better-auth/*`, `auth`, `jose`, `drizzle-orm`, `zod`, and any package listed
under `dependencies`.

**Auto-dismiss rule (owner decision A2.3).** Decided: no rule now. See "Owner decisions".

### Option 4: single source for `Edge/`

**Evidence.** See "How the template family shares `Edge/` today". The three copies share a toolchain (manifest,
lockfile, workspace file, vitest config) and diverge in application code. Of the three variants:

- **(b) Versioned package consumed by apps.** caregiverApp edits `app.ts`, `db.ts`, `schema.ts`, `integration.ts` and
  `routes/account.ts` in place, and carries its own migrations. A package would need extension points in all five
  files first, and a published package needs a registry, a release flow and a bump PR per app per release, which is
  the churn this epic is trying to cut. High effort, and it only pays off if the apps' Worker code is meant to
  converge.
- **(c) One shared repository or Worker.** The apps have separate D1 databases, contracts and deploy targets.
  Merging them couples unrelated release cycles. Rejected.
- **(a) Keep copy-and-sync.** What is actually shared today is the toolchain files, and those are already identical.
  The gap is that nothing keeps them identical: `Edge/` is not in `managed:`.

**Choice.** (a), narrowed to what is actually shared. The shared part is exactly four files (`Edge/package.json`,
`Edge/pnpm-lock.yaml`, `Edge/pnpm-workspace.yaml`, `Edge/vitest.config.ts`); application code, `wrangler.toml` and
migrations are app-owned. The exact rules are in decision A2.4 below. The mechanism belongs to B2.

### Option 5: standardise the toolchain

**Current state.**

| | ios-app-template, caregiverApp, secret-agent-man | equilluxLLC | nursing-calendar (`develop`) |
|---|---|---|---|
| Package manager | pnpm 12.11.2 (mise), Node 24.22.0 | npm (`package-lock.json`), Node `>=22` | pnpm 11.7.0 (`packageManager` field) |
| Pin style | exact | exact | exact, except `wrangler` `^4.156.0` |
| `overrides` | one, with GHSA, reason and removal condition | none | none |
| Release-age delay | none | none | none |
| Dependabot | weekly version updates, two groups | security updates only (`open-pull-requests-limit: 0`) | weekly version updates, two groups |

No pnpm workspace sets `minimumReleaseAge` and no `dependabot.yml` sets `cooldown`.

**Choice.**

1. **Package manager: pnpm everywhere**, one pnpm major through mise (12.x). nursing-calendar moves from 11.7.0 to 12.x
   (compatibility not tested here). equilluxLLC moves from npm to pnpm: effort M (its `npm ci`, `npm run` scripts and
   deployment tests change), removes 0 alerts, and its guard `DEPS-001` must be updated. Do it last. Reason: one
   `overrides` mechanism, one lockfile format for the churn report, one command in the runbook.
2. **Pins: exact everywhere.** Change nursing-calendar's `wrangler` to an exact pin. A caret `wrangler` does not make
   the lockfile move on its own, and an exact pin makes every bump a reviewed PR, as in the template family.
3. **`overrides`: keep the runbook rule** (GHSA, why no parent release fixes it, removal condition, and a floor test).
4. **Release-age delay.** For pnpm repositories, set `minimumReleaseAge: 1440` (one day) in `pnpm-workspace.yaml`, with
   `minimumReleaseAgeExclude` as the documented way to install a package that was published less than a day ago,
   such as a security fix. Add Dependabot `cooldown` to version-update entries. This removes no alert; it makes a
   freshly published, later yanked release unlikely to land. For npm, do not adopt anything until the minimum npm version
   that supports an equivalent setting is checked.

## Owner decisions

The owner decided A2.3, A2.4 and C4 on 2026-12-06, and options 1, 2 and 5 on 2026-12-23.

### Options 1, 2 and 5. **Decided: the recommendations are accepted as written.**

- **Option 1:** take `drizzle-kit` out of `Edge/` installs and run it pinned, on demand. The apps go first: the sync
  copies `Edge/package.json` but not `Edge/drizzle.config.ts`, so each app must drop its `drizzle-kit` import before the
  template removes the package. Otherwise the sync PR fails the app's typecheck.
- **Option 2:** keep `@cloudflare/vitest-plugin`. There is nothing to do.
- **Option 5:** pnpm and exact pins everywhere, and a release-age delay in the pnpm repositories. equilluxLLC's move from
  npm to pnpm comes last.

The follow-up issues are listed on #29.

### A2.3: may dev-scope-only alerts be auto-dismissed, and which packages? **Decided: no rule now.**

**Decision.** No auto-dismiss rule now. Classify `miniflare`, `undici`/`ws`/`sharp` (via `wrangler` or
`@cloudflare/vitest-plugin`), `esbuild` and `drizzle-kit` as dev-tooling in the weekly report. The report lists any
dev-tooling alert still open after 7 days. Revisit a dismissal rule only if (a) alert-triage cost is shown to exceed
fix cost and (b) the repositories are on a plan that supports custom rules. The narrowest permitted rule would be
`npm`, scope `development`, those three packages (`undici`, `ws`, `sharp`), severity `low` only, with a dated expiry
and a comment citing this ADR. Never `hono`, auth packages, `zod`, `esbuild`, or any `medium`, `high` or `critical`
alert.

**Evidence.**

- All 93 alert rows were re-pulled for the A2.3 review and match this ADR's counts.
- Time from alert creation to fix, over all 93 rows (computed from `created_at` and `fixed_at`): the median is 0.1
  to 0.8 days for `undici`, `ws`, `zod`, `esbuild` and `hono`, and 5.1 days for `sharp`. The longest are 42 to 51
  days: `undici` 42.4, `zod` 42.4, `esbuild` 48.4, `sharp` 50.6. Dismissal would have saved little where fixes are
  fast, and the slow ones are the template's seven-week gap.
- `esbuild` is tagged `runtime` by Dependabot but is reached only through `drizzle-kit`.
- Some `undici` advisories are TLS and redirect flaws (for example TLS certificate validation bypass, cache
  poisoning through cross-origin redirects), which can matter for `wrangler`'s own network calls. "Dev-only" does not
  mean "harmless".
- Only 3 of today's 93 rows are `undici` alerts of `low` severity in `development` scope, so even the narrowest
  permitted rule would hide very little.
- GitHub's custom auto-triage rules appear to need a paid plan on private repositories. This was not confirmed per
  repository, and the owner has decided to stay on GitHub Free for the private repositories.

### A2.4: keep the `Edge/` copy-and-sync model, or move to a package or shared repository? **Decided: keep copy-and-sync.**

**Decision.** Keep copy-and-sync. B2 syncs `Edge/package.json`, `Edge/pnpm-lock.yaml`, `Edge/pnpm-workspace.yaml` and
`Edge/vitest.config.ts`. Application code, `wrangler.toml` and migrations stay app-owned. `check-conformance.sh`
reports an app whose synced files differ from its `template_ref`. An app that adds its own `Edge/` dependency records
that file under `app_owned:` in its own `.equilux.yml`, which takes it out of that app's sync and drift report. (The
managed list is the template's, so an app cannot edit it to opt out.) Revisit a package only if two or more apps need to
share Worker code.

**Evidence.** The shared part is exactly those four files, and app code is app-owned: `Edge/` is not in `managed:`,
so the choice was never between a mechanism and a package, it was whether to add a mechanism. Measured on the `main`
trees (ios-app-template `dab38cf`, caregiverApp `a2f7345`, secret-agent-man `0855b7f`), secret-agent-man differs from
the template in 1 path (`wrangler.toml`) and caregiverApp in 21 (19 feature files: routes, migrations, schema, app
wiring and tests; plus the per-app `wrangler.toml` and `README.md`). The four toolchain files are byte-identical in
all three at those commits. The A2.4 review measured 23 paths for caregiverApp, a one-line `package.json` lag and a
104-line lockfile lag; those did not reproduce at these commits. If they hold on a newer or different ref, the
conclusion does not change: any lag is staleness, not a fork, and a sync PR removes it.

**Remaining risk (updated 2026-12-23).** A synced lockfile overwrites an app-added `Edge/` dependency. The sync and
`check-conformance.sh` now honor `app_owned:`, and the sync PR warns when it overwrites an app's change or lowers a
locked version. An app that adds a dependency, does not list the file and merges past the warning still loses it.

### C4: do auth packages auto-merge on patch, minor or never? **Decided: patch only.**

**Decision.** Patch updates of `better-auth`, `@better-auth/*`, `auth` and `jose` merge automatically. Minor and major
updates of them need a human. Everything else (`hono`, `wrangler` and the rest) follows the default of the epic's C4:
patch and minor merge automatically, major needs a human.

**How, on GitHub Free (amended 2026-12-23).** GitHub's own auto-merge and required checks are not available for these
private repositories. The owner therefore approved a substitute on 2026-12-06
([comment on #28](https://github.com/Equilux-Group-LLC/engineering-playbook/issues/28#issuecomment-7466089320)): a
workflow merges a Dependabot PR that fits the rules above once its `PR Checks` job is green. It signs in as a GitHub
App, not with a personal token. Section 9 of `docs/plans/required-status-checks.md` lists its safety limits.

This is a rule inside a workflow, not one GitHub enforces: a bug in the workflow could merge a red PR. It has been on in
`ios-app-template` since 2026-12-24; elsewhere a human merges every update. This paragraph
replaces an earlier one that said auth patches would not merge automatically while the repositories stay on GitHub Free.

**What counts as the review (amended 2026-12-27,
[#62](https://github.com/Equilux-Group-LLC/engineering-playbook/issues/62)).** Nobody reads a PR that merges by itself, so
the owner decided that the workflow's rules are its review, and made them stricter: only manifests and lockfiles may
change, and the lockfile may bring no new package, no new npm install script and no source outside the npm registry. The
workflow posts its verdict on the PR before merging. Everything else gets a dependency review by an agent or a person
(playbook Part 4). The owner also confirmed that auth patches still merge automatically under these rules. Of four earlier
template PRs, the new-package rule lets #63 and #83 through and leaves #64 and #71 for a reader.

**Evidence.** These packages are direct runtime dependencies (`Edge/package.json` `dependencies`), and the
`better-auth` group is one of the update groups behind the epic's 31 Dependabot PRs. The Better Auth contract test
(`Edge/test/contract/better-auth.contract.test.ts`) and the floor test (`Edge/test/dependencyFloors.test.ts`) are the
automated guards on their behaviour. Whether a minor release of `better-auth` has ever changed sign-in behaviour was
not checked.

## Consequences

- Once options 1 and 5 are carried out, the template family loses one override and one unmaintained chain, and the
  three repos with `Edge/` share an enforced toolchain. Their alert count does not drop meaningfully: 57 of 93 rows come from
  `wrangler`, and nothing in this ADR removes `wrangler`.
- **The real lever for `undici`, `ws` and `sharp` is how fast a `wrangler` bump reaches every repository, not
  whether the dependency exists.** That is B1, B2, C1 to C4 and D2, not this ADR.
- The follow-up tasks (A3) are child issues: options 1 and 5 (release-age delay) in the template, and option 5 in
  nursing-calendar and equilluxLLC. Option 4 (decision A2.4) is carried out as part of B2.
- On GitHub Free, C4 runs as a workflow that GitHub does not enforce (amended 2026-12-23, see C4 above). Where it is
  off, a human merges routine updates.

## Not verified

- The auto-triage rule's exact conditions and actions in GitHub's UI (severity, scope, package, "dismiss" versus
  "snooze"), and which plan each private repository is on, were not checked against GitHub's documentation or a live
  repository.
- The caregiverApp figures (21 differing paths, identical toolchain files) come from the `main` trees at the commits
  named above. The A2.4 review's 23 paths and lockfile lag were not reproduced.
- Whether Dependabot's `cooldown` skips security updates, and whether npm has a release-age setting, were not checked.
- That pnpm 12.x installs nursing-calendar's lockfile unchanged, and that equilluxLLC's scripts and CI survive a move
  to pnpm, were not tried.
- Which PRs each alert caused: the report cannot link grouped PRs to alerts, so no per-option PR saving is claimed.
- The advisory text of `undici`, `ws` and `sharp` was not read, so "tolerable in a dev tool" is not assessed per
  advisory.
- `pnpm dlx drizzle-kit` was not run, and `typecheck` without the package was not tried.

## Revisit when

- the plugin or `wrangler` stops depending on `miniflare` (options 2 and 5 change); or
- two or more apps need to share Worker code (option 4 package becomes viable); or
- a dev-scope alert stays open for more than seven days, the plan supports custom rules, and triage cost exceeds fix cost (option 3 rule); or
- a repository moves off GitHub Free, so required checks and GitHub's own auto-merge can replace the C4 workflow.
