# The technology stack

What our apps are built from, what each part does, and how a change reaches users. The
[playbook](../playbook/testing-harness-playbook.md) works with any technology; this page describes the stack we use
with it today.

Checked on 2026-12-28 against `ios-app-template` at `4cf568e`. **Update this page when a main dependency is added,
removed or replaced.** It leaves out version numbers on purpose, because they change often: read them in the template's
`Edge/package.json` (server) and `.mise.toml` (tools). The reasons behind each choice are in the
[iOS profile](../profiles/ios.md), the [web profile](../profiles/web.md) and the template's decision records.

## How a request travels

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

In words:

1. The iPhone app signs the person in with Apple, then talks to our server over HTTPS.
2. **Hono** receives every request. It logs it and adds security headers.
3. Requests under `/api/auth/` go to **Better Auth**, which checks the Apple token and creates the session.
4. Every other `/api` request must pass a rate limit and have a signed-in session before it reaches its own handler.
   **Zod** checks the data that was sent.
5. Handlers and Better Auth both read and write the **D1** database through **Drizzle**. The rate limiter and the health
   check query D1 directly.
6. When someone deletes their account, the server also asks Apple to cancel the app's access.

There is also one public address, `/healthz`, which reports whether the server is up.

**What Hono does and does not do.** Hono is the web framework: it matches each request to the right code, runs the
shared checks first, and handles unexpected errors in one place. It does not store data or decide who can sign in. It
runs on the server, never in the Swift app. New web projects use it too ([below](#new-projects-preferred)).

## Main dependencies

"Ships" means it runs in the product people use. The rest is used only to build, test or deploy.

### Server (`Edge/`)

| Dependency | What it does | Ships | What an update can affect |
| --- | --- | --- | --- |
| [Cloudflare Workers](https://developers.cloudflare.com/workers/) | Runs the server | Yes | Everything on the server; behavior is pinned by the compatibility date in `wrangler.toml` |
| [Cloudflare D1](https://developers.cloudflare.com/d1/) | The database (SQLite) | Yes | Stored data and migrations |
| [Hono](https://hono.dev) | Routes requests, runs shared checks, handles errors | Yes | Every request |
| [Better Auth](https://better-auth.com) (with its passkey and Drizzle packages) | Sign-in, sessions and passkeys | Yes | Who can sign in, and the sign-in tables |
| [Drizzle ORM](https://orm.drizzle.team) | Typed database queries | Yes | Nearly every read and write; the rate limiter and the health check query D1 directly |
| [Zod](https://zod.dev) | Checks that incoming data has the right shape | Yes | What the server accepts or refuses |
| [jose](https://github.com/panva/jose) | Signs the token our server uses with Apple | Yes | Account deletion |
| Wrangler | Runs the server locally and deploys it | No | Local development, tests and deploys |
| Vitest, with Cloudflare's plugin | Runs the server's tests in a real Workers environment | No | Tests only |
| TypeScript | Checks types | No | Type checks only |
| drizzle-kit, and Better Auth's `auth` tool | Generate database migrations and the sign-in tables | No | Newly generated files |

### iPhone app

| Dependency | What it does | Ships | What an update can affect |
| --- | --- | --- | --- |
| Swift and SwiftUI (Xcode) | The language and screens | Yes | The whole app |
| `AppShell`, `DesignSystem`, `Identity` | Our own packages: shared plumbing, look and feel, sign-in | Yes | Every screen |
| swift-snapshot-testing | Compares pictures of components | No | Tests only |
| XcodeGen | Creates the Xcode project from `project.yml` | No | Builds |
| SwiftLint and swift-format | Check style and banned code | No | Checks only |

The template's app uses no third-party analytics, crash or advertising packages.

### Shared tools

| Tool | What it does |
| --- | --- |
| mise | Installs the exact tool versions a repository names, and runs its commands |
| pnpm | Installs the server's packages from a lockfile |
| lefthook | Runs checks before each commit and push |
| gitleaks | Looks for secrets in commits |
| GitHub Actions | Runs the checks on each pull request, and the deploys |
| Dependabot | Opens pull requests for package updates |

For how to handle an update, see the [dependency runbook](../playbook/dependency-remediation.md). For which packages
count as development tools, see [ADR 0003](decisions/0003-reduce-or-isolate-dev-tooling-dependencies.md).

## How a change reaches users

```mermaid
flowchart TD
  local["Change on a Mac<br/>checks run at commit and push"] --> pr["Pull request"]
  pr --> checks["Shared checks from this playbook<br/>verify, secrets, tests, issue link, AI review"]
  checks --> merge["Merge to main"]
  merge --> mainverify["Full verify on main"]
  merge -->|"server changed and the app opted in"| dev["Development server"]
  merge -->|"a person starts Deploy Worker"| prod["Production server"]
  merge -->|"a person starts Release"| release["Release checks, then a tag"]
  release --> testflight["Xcode Cloud, then TestFlight"]
```

In words: checks run on the Mac first, then again on the pull request, using the shared workflows in this repository.
A person merges, except for routine updates that meet every rule in the
[dependency runbook](../playbook/dependency-remediation.md). Merging can update the development server by itself.
Production and app releases always need a person to start them.

## How the repositories fit together

```mermaid
flowchart TD
  playbook["engineering-playbook<br/>rules, profiles, shared checks"]
  template["ios-app-template<br/>working iPhone app and server"]
  apps["iPhone apps"]
  web["Web projects"]

  playbook -->|"iOS profile"| template
  template -->|"sync pull requests"| apps
  playbook -->|"shared checks"| apps
  playbook -->|"web profile and shared checks"| web
```

In words: this playbook sets the rules. The iOS template puts them into a working app, and sends its updates to the
iPhone apps as pull requests. Web projects have no template yet, so they follow the playbook directly.

## Web projects

There are two web stacks: the one we prefer for new projects, and the one our existing projects use.
[ADR 0004](decisions/0004-server-rendered-web-stack.md) gives the reasons.

### New projects (preferred)

The server builds the pages. HTMX asks it for small pieces of HTML and swaps them in, so the browser keeps no copy of
the data. **Neither web repository uses HTMX, Alpine.js or Tailwind yet**; the first new project will test this stack and
become the web template.

```mermaid
flowchart LR
  subgraph browser["Browser"]
    page["HTML page<br/>styled with Tailwind"]
    htmx["HTMX<br/>asks for page updates"]
    alpine["Alpine.js<br/>menus, dialogs, tabs"]
  end
  subgraph webworker["Cloudflare Worker (TypeScript)"]
    routes["Hono<br/>routes and shared checks"]
    logic["Feature code<br/>rules and queries"]
    views["HTML templates<br/>pages and fragments"]
  end
  webdb[("Cloudflare D1<br/>only when needed")]

  page -->|"opens an address"| routes
  htmx -->|"asks for a fragment"| routes
  routes --> logic
  logic --> webdb
  logic --> views
  views -->|"full page"| page
  views -->|"HTML fragment"| htmx
  htmx -->|"swaps it in"| page
  alpine -->|"shows and hides"| page
```

In words:

1. The browser opens an address, and **Hono** runs the shared checks and sends the request to the right feature.
2. The feature code applies the rules, and reads or writes **D1** if the project has a database.
3. A template turns the result into a full HTML page.
4. When someone submits a form or changes a filter, **HTMX** sends the request. The server returns only the part of the
   page that changed, and HTMX swaps it in.
5. **Alpine.js** handles what never needs the server, such as opening a menu.

| Dependency | What it does | Ships | What an update can affect |
| --- | --- | --- | --- |
| Cloudflare Workers and D1 | Hosting, and the database when needed | Yes | Everything on the server; stored data |
| [Hono](https://hono.dev) | Routes requests, runs shared checks, builds escaped HTML | Yes | Every page |
| [HTMX](https://htmx.org) | Swaps pieces of a page without a full reload | Yes | Every form, filter and inline edit |
| [Alpine.js](https://alpinejs.dev) (its CSP build) | Small browser state: menus, dialogs, tabs | Yes | Menus and dialogs |
| [Tailwind](https://tailwindcss.com), with the Equilux theme | Styling | Its CSS does | How every page looks |
| Better Auth and Drizzle | Sign-in and database queries, only when needed | Yes | As for the iPhone app server |
| TypeScript, Biome, Node's test runner, Playwright, Wrangler | Type checks, format and lint, tests, deploys | No | Development only |

### Existing projects

The two current web projects use a smaller stack. They do **not** use Hono, Better Auth or Drizzle.

| Part | What they use |
| --- | --- |
| Hosting | One Cloudflare Worker that serves the pages and the API |
| Database | Cloudflare D1, only when the project needs one |
| Language | JavaScript, with types checked by TypeScript; no front-end framework |
| Format and lint | Biome |
| Tests | Node's built-in test runner; Playwright for browser tests |
| Deploy | Wrangler, started by hand for production |

When a screen in one of these projects needs significant new or changed function, moving that screen to the preferred
stack is an option. The [web profile](../profiles/web.md#moving-an-existing-project) has the steps.

The web profile has the details of both stacks. It is still a draft; its status line says what is missing.
