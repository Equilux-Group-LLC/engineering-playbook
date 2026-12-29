# Profile: web

Status: draft ([Profile status](README.md#profile-status)). Checked on 2026-12-28 against the two web repositories
that run this harness, `equilluxLLC` at `0b187f6` and `nursing-calendar` at `16d7000`. Tool choices both had settled
replaced the playbook's defaults. It stays Draft because **there is no web platform template**
([ADR 0001](../docs/decisions/0001-profile-status-and-ios-initial-state.md)). Neither repository implements every
part yet (for example the `mise.toml` pin, the `verify` skill and the `/run` recipe), and only `equilluxLLC` has the
Playwright layer and the trial deploy in `build`. The seeded-defect test passed on 2026-09-22, before the shared
review workflow existed, so it needs a new run.

## 1. Scope

Browser front ends and HTTP back ends on Cloudflare, with a SQL database when the project needs one.
[The technology stack](../docs/stack.md#web-projects) has the short version.

| Area | Decision |
| --- | --- |
| Hosting | One Cloudflare Worker serves the static files and the API; Wrangler runs and deploys it |
| Database | Cloudflare D1 (SQLite), only when the project stores data |
| Language | JavaScript modules, type-checked by `tsc` with `checkJs` |
| Front end | No framework |
| Server framework | None. Hono, Better Auth and Drizzle belong to the iOS template's `Edge/`, not to this profile |
| Format and lint | Biome |
| Tests | The Node test runner; Playwright for L5 |

Still open. The web template settles these once and records them in its ADRs; an app repo does not re-decide them:

- **Package manager.** This profile says pnpm, and so does the iOS template. One web repository still uses npm.
- **Language for new projects.** Both repositories use checked JavaScript; the iOS template's server uses TypeScript.

## 2. Layer map

| Layer | Tools | Location | Rules beyond Part 4 |
| --- | --- | --- | --- |
| L0 Static | Biome (format and lint); `tsc` with `noEmit` and `checkJs`; gitleaks; `pnpm audit` at `high` | Config at repo root | `// biome-ignore` and `@ts-expect-error` need a reason on the same line |
| L1 Unit | Node test runner (`node --test`) | `test/unit/**` | Inject the clock (`mock.timers` from `node:test`, or a clock parameter), never `Date.now()` in logic |
| L2 Integration | Same runner; the real Worker handler called in-process (`worker.fetch(request, env)`) | `test/integration/**`, builders in `test/support/**` | Real database when there is one: in-memory SQLite (`node:sqlite`) behind the D1 interface, every migration applied; fake only third-party HTTP |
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
| `build` | Syntax check, then `wrangler deploy --dry-run` | |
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
| 1 Pre-commit | lefthook: formatter on staged files, lint on staged files, `gitleaks protect --staged` |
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
