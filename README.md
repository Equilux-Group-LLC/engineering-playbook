# Equilux engineering playbook

Engineering defaults for **Equilux-Group-LLC** and personal `caobhin` repositories: the testing harness
playbook, the shared CI checks that enforce it, the rules that make AI coding agents (Claude Code, Cursor)
follow it on every change, and the Equilux design system that agents build on-brand UI from.

This repository is public so that any repository, including personal ones, can call its reusable workflows
and the Mac installer can download without credentials. It contains general practice and the public Equilux
brand system only, never project details, business plans or secrets.

The two `.github` repositories ([org](https://github.com/Equilux-Group-LLC/.github),
[personal](https://github.com/caobhin/.github)) hold only what GitHub requires to live there. Their source is
[`dotgithub/`](dotgithub) in this repository; publish changes with `bash scripts/sync-dotgithub.sh` from a Mac.

## What's here

| Path | What it is |
| --- | --- |
| [`playbook/testing-harness-playbook.md`](playbook/testing-harness-playbook.md) | **The playbook.** Canonical, technology-agnostic testing architecture and agent instructions |
| [`playbook/dependency-remediation.md`](playbook/dependency-remediation.md) | **Runbook** for Dependabot alerts: overrides, floor tests, grouping, Swift lock, template-first merge order, CI triage, deploy |
| [`profiles/`](profiles) | Platform profiles (`web`, `ios`): the tools, time budgets, coverage floors, rubric additions and seed defects that implement the playbook on each platform |
| [`docs/stack.md`](docs/stack.md) | **The tech stack**: diagrams, and what each main dependency does |
| [`docs/decisions/`](docs/decisions) | Decision records for this repository (for example what moves a profile from Draft to Active) |
| [`docs/downstream-repos.yml`](docs/downstream-repos.yml) | The apps that receive template updates; the template's sync workflow reads it at run time (checked by `scripts/check-downstream-repos.sh`) |
| [`.github/workflows/`](.github/workflows) | Reusable workflows: `secret-scan`, `verify`, `tests-changed`, `issue-link`, `ai-review`, `conformance`, `quick-checks` (four of those in one job, for private repositories) (plus this repo's own `self-test`, `pr-issue-link` and `release`) |
| [`dotgithub/`](dotgithub) | Source of both `.github` repositories: default PR template, README, and the "Equilux PR Checks" / "Equilux PR Review" / "Equilux PR Tests Changed" / "Equilux PR Issue Link" workflow templates |
| [`templates/`](templates) | Starter files the bootstrap script copies into a project, and the `verify` skill platform templates copy (`templates/claude/skills/verify/`) |
| [`skills/testing-harness/`](skills/testing-harness) | Claude skill (Claude Code on your Mac and your claude.ai account) |
| [`skills/dependency-remediation/`](skills/dependency-remediation) | Claude skill that points an agent at the dependency runbook: fix an alert, or review a Dependabot pull request |
| [`claude/`](claude) | Global Claude Code blocks (testing, issue auto-close), the read-only `test-auditor` subagent, and Cursor user rule |
| [`scripts/`](scripts) | `install-local.sh` (Mac), `bootstrap-repo.sh` (per project), `sync-dotgithub.sh`, `guard-test-weakening.sh` (Claude Code hook), `check-conformance.sh`, `check-downstream-repos.sh`, CI helpers |
| [`AGENTS.md`](AGENTS.md) | Rules for agents working in this repository, including issue auto-close keywords |
| [`test/`](test) | Self-tests for every script (`bash test/run.sh`) |

## Tech stack

Our iPhone apps talk to a small server on Cloudflare. This is how a request travels:

```mermaid
flowchart LR
  subgraph phone["iPhone app (Swift)"]
    app["SwiftUI app"]
  end
  subgraph worker["Edge/ server: Cloudflare Worker (TypeScript)"]
    hono["Hono<br/>routes and shared checks"]
    auth["Better Auth<br/>sign-in and sessions"]
    handlers["Route handlers<br/>Zod checks the input"]
    drizzle["Drizzle<br/>database queries"]
  end
  d1[("Cloudflare D1<br/>database")]
  apple["Apple<br/>Sign in with Apple"]

  app -->|"gets a sign-in token"| apple
  app -->|HTTPS| hono
  hono -->|"/api/auth/*"| auth
  hono -->|"other /api routes"| handlers
  handlers -->|"account deletion"| apple
  auth --> drizzle
  handlers --> drizzle
  drizzle --> d1
```

[`docs/stack.md`](docs/stack.md) explains each part in plain language and how a change reaches users.

**Web projects:** new ones should render HTML on the server, with HTMX, Alpine.js and Tailwind on a Cloudflare Worker.
Existing ones can move to that one screen at a time, when a screen needs significant changes. See
[the web stack](docs/stack.md#web-projects) and [ADR 0004](docs/decisions/0004-server-rendered-web-stack.md).

## Set up, once per place

**Your Mac** (Claude Code and Cursor):

```sh
bash -c "$(curl -fsSL https://raw.githubusercontent.com/Equilux-Group-LLC/engineering-playbook/main/scripts/install-local.sh)"
```

This clones this repository to `~/Developer/engineering-playbook`, links the skill into `~/.claude/skills` and the `test-auditor` subagent into `~/.claude/agents`, adds
marked blocks to `~/.claude/CLAUDE.md` (testing, and the issue auto-close rule for commits and PRs), and copies a Cursor user rule to your clipboard to paste into
**Cursor → Settings → Rules → User Rules**. Update later with `git -C ~/Developer/engineering-playbook pull`.
Undo with `bash ~/Developer/engineering-playbook/scripts/install-local.sh --uninstall`.

**A project repository:**

```sh
bash ~/Developer/engineering-playbook/scripts/bootstrap-repo.sh /path/to/project
```

Then follow the "Adopting in a repository" steps in Part 11 of the playbook.

**Calling the shared checks directly:**

```yaml
jobs:
  verify:
    uses: Equilux-Group-LLC/engineering-playbook/.github/workflows/verify.yml@v1
    with:
      toolkit-ref: v1
      coverage-report: coverage/lcov.info
```

`verify.yml` sorts each pull request by its changed paths (`scripts/verify-scope.sh`): docs only skips the build;
only `Edge/` runs the Edge checks on `ubuntu-latest`; only Swift paths runs the Swift stages on your `runs-on`
runner; anything mixed or unknown runs the full verify. It always ends with one job, `PR Checks`, that is green only
when the jobs the change required are green. Require that check (in a caller it shows as `verify / PR Checks`).
Inputs: `edge-path` (default `Edge`, empty = no Edge scope) and `swift-pattern` (empty = no Swift scope).

## Changing anything here

You need to open a pull request. `Self Test` must pass: it lints every script and workflow and runs `test/run.sh`.
To release, run **Actions → Release → Run workflow** on `main` with a version such as `1.2.0`. It runs the
self-tests, tags `v1.2.0`, publishes a release with generated notes, and moves the `v1` tag. Breaking
changes for callers go to a new major version (`2.0.0` creates `v2`).
