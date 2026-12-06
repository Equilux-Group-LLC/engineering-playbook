# ADR-0003: Reduce or isolate dev-tooling dependencies

**Status:** Proposed. Options 1, 2 and 5 are the author's recommendation for the owner to confirm. Decisions A2.3, A2.4
and C4 are **owner decisions** and stay open until the owner answers them (see "Owner decisions").
**Date:** 2026-12-06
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
| 1 | Take `drizzle-kit` out of `Edge/` installs | 3 (`esbuild`), plus one override and the unmaintained `@esbuild-kit` chain | S | None | **Do it** |
| 2 | `@cloudflare/vitest-plugin` → plain `vitest` | 3 (`zod`); `undici`, `ws`, `sharp` stay because `wrangler` keeps `miniflare` | L | High: the tests run against a real D1 | **Do not do it now** |
| 3 | Classify dev-scope alerts, maybe auto-dismiss | 0 removed; hides up to 57 rows | S (classify) or S (rule) | None, but visibility is lost | **Classify now; no auto-dismiss** (owner decision A2.3) |
| 4 | Single source for `Edge/` | 0 directly; stops one root cause being fixed three times | M | None | **(a) Keep copy-and-sync, narrowed to the toolchain files** (owner decision A2.4) |
| 5 | Standardise the toolchain | 0 | S for pnpm repos, M for equilluxLLC | None | **pnpm and exact pins everywhere; release-age delay for pnpm repos** |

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

**Auto-dismiss rule (owner decision A2.3).** See "Owner decisions". The recommendation is not to create a dismissal
rule.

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

**Choice.** (a), narrowed. The template's B2 sync PR carries `Edge/package.json`, `Edge/pnpm-lock.yaml`,
`Edge/pnpm-workspace.yaml` and `Edge/vitest.config.ts` to the apps, and `check-conformance.sh` fails an app whose
copies differ from its `template_ref` unless the app records why. Application code stays app-owned. The mechanism
belongs to B2; this ADR fixes only the scope. This requires that an app does not add its own `Edge/` dependencies. If
one needs to, it leaves the list for that file and the conformance check says so.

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

Each is **Proposed** with the author's recommendation. None is decided by this ADR.

### A2.3: may dev-scope-only alerts be auto-dismissed, and which packages?

- **Recommendation:** No auto-dismiss rule. Classify (above) and report. Evidence: every alert was fixed by a normal
  bump, a dismissal rule does not stop version-update PRs, and the scope label alone would have mislabelled `esbuild`.
- **If the owner wants a rule anyway, the narrowest one the data supports:** ecosystem `npm`; scope `development`;
  package in `undici`, `ws`, `sharp`; severity `low` or `medium`; reason "tolerable risk" with a comment naming this
  ADR. Never `hono`, `better-auth*`, `auth`, `jose`, `drizzle-orm`, `zod`, `esbuild` or any `high` or `critical`
  alert. It would have covered 29 of today's 93 rows and hidden none of the 30 runtime rows.
- **Decision needed:** yes or no, and if yes, which packages and which severities.

### A2.4: keep the `Edge/` copy-and-sync model, or move to a package or shared repository?

- **Recommendation:** keep copy-and-sync, and add the four toolchain files to what B2 syncs.
- **Evidence:** `Edge/` is not in `managed:`, so the choice is not between a mechanism and a package, it is whether
  to add a mechanism. caregiverApp differs from the template in 21 `Edge/` paths including core files; secret-agent-man
  in 1.
- **Decision needed:** copy-and-sync (and the four files), versioned package, or shared repository.

### C4: do auth packages auto-merge on patch, minor or never?

- **Recommendation:** patch updates of `better-auth`, `@better-auth/*`, `auth` and `jose` auto-merge only once
  required checks (C2) are on and the Better Auth contract test
  (`Edge/test/contract/better-auth.contract.test.ts`) runs in them; minor and major updates need a human approval.
  Everything else (`hono`, `wrangler` and the rest) follows the default: patch and minor auto-merge, major human.
- **Evidence:** these packages are direct runtime dependencies (`Edge/package.json` `dependencies`), and the
  `better-auth` group is one of the update groups behind the epic's 31 Dependabot PRs. The contract test and the
  floor test (`Edge/test/dependencyFloors.test.ts`) are the automated guards on their behaviour. Whether a minor
  release of `better-auth` has ever changed sign-in behaviour was not checked.
- **Decision needed:** patch, minor or never, for auth packages.

## Consequences

- If options 1 and 5 are accepted, the template family loses one override and one unmaintained chain, and the three
  repos with `Edge/` share an enforced toolchain. Their alert count does not drop meaningfully: 57 of 93 rows come from
  `wrangler`, and nothing in this ADR removes `wrangler`.
- **The real lever for `undici`, `ws` and `sharp` is how fast a `wrangler` bump reaches every repository, not
  whether the dependency exists.** That is B1, B2, C1 to C4 and D2, not this ADR.
- Removal tasks (A3) become child issues only after the owner approves this ADR: option 1 in the template, option 5 in
  nursing-calendar and equilluxLLC, option 4 as part of B2.

## Not verified

- The auto-triage rule's exact conditions and actions in GitHub's UI (severity, scope, package, "dismiss" versus
  "snooze") were not checked against GitHub's documentation or a live repository.
- Whether Dependabot's `cooldown` skips security updates, and whether npm has a release-age setting, were not checked.
- That pnpm 12.x installs nursing-calendar's lockfile unchanged, and that equilluxLLC's scripts and CI survive a move
  to pnpm, were not tried.
- Which PRs each alert caused: the report cannot link grouped PRs to alerts, so no per-option PR saving is claimed.
- The advisory text of `undici`, `ws` and `sharp` was not read, so "tolerable in a dev tool" is not assessed per
  advisory.
- `pnpm dlx drizzle-kit` was not run, and `typecheck` without the package was not tried.

## Revisit when

- the plugin or `wrangler` stops depending on `miniflare` (options 2 and 5 change); or
- caregiverApp's `Edge/` code is meant to converge back to the template's (option 4 (b) becomes viable); or
- a dev-scope alert stays open for more than seven days with no patch available (option 3 rule); or
- the owner answers A2.3, A2.4 or C4, at which point the Status moves to Accepted.
