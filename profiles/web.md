# Profile: web

Status: draft ([Profile status](README.md#profile-status)). It covers two stacks, and stays Draft because **there is no
web platform template** ([ADR 0001](../docs/decisions/0001-profile-status-and-ios-initial-state.md)). The first new web
project on the preferred stack will become the template
([ADR 0004](../docs/decisions/0004-server-rendered-web-stack.md)).

- **Preferred stack:** untried here. Neither web repository uses HTMX, Alpine.js or Tailwind yet.
- **Existing stack:** checked on 2026-12-28 against the two web repositories that run this harness, `equilluxLLC` at
  `0b187f6` and `nursing-calendar` at `16d7000`. Where they differ from this profile:
  - Neither has the `mise.toml` pin, the `verify` skill, the `/run` recipe or a development deploy on merge.
  - `equilluxLLC` has no development environment and no `verify:fast`, and uses npm.
  - `nursing-calendar` has no Playwright layer and no trial deploy in `build`. It starts development deploys by hand, runs
    its own versions of some shared pull request checks, and keeps its unit and integration tests in other folders.
- **Seeded-defect test:** passed on 2026-09-22, before the shared review workflow existed, so it needs a new run.

## 1. Scope

Browser front ends and HTTP back ends on Cloudflare, with a SQL database when the project needs one.
[The technology stack](../docs/stack.md#web-projects) has the short version, with a diagram.

**New projects SHOULD use the preferred stack.** Existing projects keep theirs, and MAY move a screen to the preferred
stack when it needs significant changes (see [Moving an existing project](#moving-an-existing-project)).

The "Existing projects" column, and the notes marked "existing" below, are for reference. They describe projects older
than the template, so they do not count when this profile is checked against its template to become Active.

| Area | New projects (preferred) | Existing projects |
| --- | --- | --- |
| Hosting | One Cloudflare Worker serves everything; Wrangler runs and deploys it | Same |
| Database | Cloudflare D1 (SQLite), only when the project stores data | Same |
| Language | TypeScript, `strict` | JavaScript modules, type-checked by `tsc` with `checkJs` |
| Server | Hono, returning HTML pages and fragments | No framework, returning JSON |
| Front end | HTMX, with Alpine.js for small browser state; no single-page-app framework | Plain JavaScript, no framework |
| Styling | Tailwind with the Equilux theme | Plain CSS |
| Sign-in and queries | Better Auth and Drizzle, only when needed | Their own code |
| Package manager | pnpm | pnpm; one repository still uses npm and switches at its next significant change |
| Format and lint | Biome | Same |
| Tests | The Node test runner; Playwright for L5 | Same |

Still open: Hono's `html` helper or JSX for templates. The first project on the preferred stack settles this and
records it in its ADRs; later apps do not re-decide it.

### HTMX rules

- **A fragment route is a route.** It has its own authorization check and its own row in the authorization matrix.
  A page that checks access does not protect the fragments it loads.
- **Refuse changes sent from other sites.** HTMX sends ordinary form posts, which another website can trigger with a
  signed-in person's cookies. Check where every request that changes data came from (Hono's `csrf` middleware does this),
  set session cookies to `SameSite=Lax` or `Strict`, and never change data on a `GET`. An invariant test covers it.
- **No `unsafe-eval` in the security headers.** Use Alpine's CSP build, and set HTMX's `allowEval` and `allowScriptTags`
  to `false`. Set `includeIndicatorStyles` to `false` too, because HTMX otherwise adds an inline style that a strict
  header blocks; put those styles in our own CSS. Serve HTMX and Alpine from our own origin, not a CDN.
- **Keep private pages out of browser storage.** HTMX saves recent pages there by default. Set `historyCacheSize` to `0`
  in any app that shows private data.
- **Escape by default.** Never pass user input to a template's raw-HTML escape hatch.
- **Send `Vary: HX-Request`** when one address returns a full page or a fragment depending on who asks.
- **Every screen has a real address** that works when opened directly or reloaded.
- **Know the limits.** Drag-and-drop, rich text editing and offline use get an isolated script on that screen only.
- **One folder per feature:** its routes, templates, logic and queries sit together, and other features call only what it
  exports. Tests stay under `test/`, as the [layer map](#2-layer-map) says.

### Moving an existing project

Move one screen at a time, never as a rewrite. Do it when a screen needs significant new or changed function; a small
fix stays on the stack the screen already uses.

1. Write tests that pin down what the screen does today, and see them pass.
2. Move the screen's logic out of its JSON handler into a function that both versions can call.
3. Add the HTML routes next to the JSON route, in the same Worker. No proxy or second deployment is needed.
4. Switch the screen to the HTML routes, and keep the tests from step 1 green.
5. Delete the browser code it replaced, and the JSON route if nothing else uses it.

Keep each screen to one pull request, or a short series if it is large. The first one also adds the shared parts (Hono,
HTMX, Alpine.js, the Tailwind build), so pick a small, low-risk screen for it.

## 2. Layer map

| Layer | Tools | Location | Rules beyond Part 4 |
| --- | --- | --- | --- |
| L0 Static | Biome (format and lint); `tsc` with `noEmit`, and `strict` (new projects) or `checkJs` (existing); gitleaks; `pnpm audit` at `high` | Config at repo root | `// biome-ignore` and `@ts-expect-error` need a reason on the same line |
| L1 Unit | Node test runner (`node --test`) | `test/unit/**` | Inject the clock (`mock.timers` from `node:test`, or a clock parameter), never `Date.now()` in logic |
| L2 Integration | Same runner; the real Worker handler called in-process (`worker.fetch(request, env)`) | `test/integration/**`, builders in `test/support/**` | Real database when there is one: in-memory SQLite (`node:sqlite`) behind the D1 interface, every migration applied; fake only third-party HTTP. HTMX routes: check the returned HTML, both as a full page and as a fragment (`HX-Request: true`) |
| L3 Invariants | Same runner | `test/invariants/**` | Authorization matrix, unknown-field probe, canary egress scan, secret-leak and revocation tests (Part 5) |
| L4 Deployment | Same runner | `test/deployment/**` | Scripts run against a temp dir and a fake HTTP server |
| L5 E2E | Playwright (Chromium headless; mobile viewport if mobile-first) | `test/e2e/**` | `getByRole` / `getByLabel` only; trace and screenshot on failure |
| L6 Smoke | Node or `curl` script | `scripts/smoke-<env>.*` | Read-only; bounded retries |
| L7 Release | Wrangler behind a manual GitHub Actions workflow | A production deploy workflow in `.github/workflows/` | Backup or restore point before migrate |

## 3. Command map

Commands are package scripts (`package.json`), found by `.harness/run-contract.sh`.

| Command | Runs | Budget |
| --- | --- | --- |
| `setup` | Install pinned Node (mise), `pnpm install --frozen-lockfile`, `lefthook install`, copy `.env.example` | Once |
| `format` / `format:check` | `biome format` | < 10 s |
| `lint` | `biome lint --error-on-warnings` | < 30 s |
| `typecheck` | `tsc` with `noEmit` | < 60 s |
| `build` | Tailwind build (preferred stack) or syntax check (existing), then `wrangler deploy --dry-run` | |
| `test:unit` | L1 | < 30 s |
| `test:integration` | L2 + L3 | < 3 min |
| `test:deployment` | L4 | < 1 min |
| `test:e2e` | L5 | < 3 min |
| `test` | L1 to L4 | |
| `coverage` | `node --test --experimental-test-coverage`, writes `coverage/lcov.info` | |
| `verify:fast` | `format:check` → `lint` → `typecheck` → `test:unit` | **< 60 s** |
| `verify` | `format:check` → `lint` → `typecheck` → `build` → `coverage` | **< 5 min** (playbook default) |
| `smoke:<env>` | L6 | < 2 min |

## 4. Gates

| Gate | Where |
| --- | --- |
| 0 Agent self-check | `.claude/skills/verify/SKILL.md` (copied from `templates/claude/skills/verify/`), before every commit |
| 1 Pre-commit | lefthook: formatter on staged files, lint on staged files, `gitleaks git --staged` |
| 2 Pre-push | lefthook: `verify` |
| 3 Pull request | GitHub-hosted Ubuntu: the shared `secret-scan`, `verify`, `tests-changed`, `issue-link` and `ai-review` workflows; `test:e2e` as its own job |
| 4 Deploy | GitHub Actions: development on merge; production manual (Part 6) |

## 5. Coverage floors

- Changed lines: ≥ 80% (`verify.yml` input `changed-line-coverage`).
- Total: ratchet against `.coverage-baseline`; never lower it.
- No per-target floors by default.
- Report: LCOV at `coverage/lcov.info`.

## 6. Invariant defaults

The five entries in `templates/invariants/CATALOG.yaml` (AUTHZ-001, DATA-001, DATA-002, SEC-001, SEC-002),
plus:

```yaml
- id: WEB-001
  rule: Every route except the public allow-list rejects anonymous requests.
  why: A route added without an auth check is the most common way data leaks.
  applies_to: [all routes]
  enforced_by: [test/invariants/anonymous-denied.test.*]
- id: WEB-002
  rule: Responses set the security headers the template defines (CSP, HSTS, X-Content-Type-Options).
  why: Headers are dropped silently when middleware is reordered.
  applies_to: [all HTML and API responses]
  enforced_by: [test/invariants/security-headers.test.*]
```

## 7. Rubric additions

[`web/review-rubric.md`](web/review-rubric.md) holds the BLOCKER and SHOULD-FIX rules the
AI reviewer applies on top of the playbook. `ai-review.yml` appends it to the review prompt when the caller
passes `profile: web`. The future web template copies them into its `AGENTS.md`.

## 8. Seed defects

[`web/seeded-defect-test.md`](web/seeded-defect-test.md) lists the seeds, the procedure and the
recorded results. It is the review layer's acceptance check (playbook Part 6 and Part 9, phase 6): the
reviewer MUST flag each seed as BLOCKER.

## 9. Agent tooling

- Run the app with the repository's `/run` recipe (a project skill that starts the dev server and seeds the
  synthetic database), then exercise the changed path in a headless browser.
- Playwright traces and screenshots stay local unless attached to a PR. Never sign a real account into a
  browser an agent drives.

## 10. Local setup

Playbook Part 10, plus: Node pinned in `mise.toml`, pnpm via mise, `lefthook` and `gitleaks` from Homebrew, and
`pnpm exec playwright install chromium` in `setup`.

## 11. Superseded guidance

Earlier versions of this profile offered Prettier, ESLint, Vitest, Testcontainers, `supertest` and `bats`. Neither
repository uses them, so don't add them.
