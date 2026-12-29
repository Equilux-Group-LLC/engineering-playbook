# ADR-0004: Server-rendered HTML with HTMX is the preferred web stack

**Status:** Accepted
**Date:** 2026-12-28
**Deciders:** engineering-playbook owner

## Context

Both web repositories that run this harness use one Cloudflare Worker, plain JavaScript in the browser and no
front-end framework. The server answers with JSON, and hand-written browser code turns it into HTML. That works for
a small site. As an application grows, the browser code becomes a second program: it keeps its own copy of the
data, it needs its own tests, and every place that builds HTML by hand is a place to forget escaping.

A stack that renders HTML on the server was proposed instead: Go for the server, HTMX for updates within a page,
Alpine.js for small browser state, and Tailwind for styling. It suits work done with AI agents: one main language,
no browser-side copy of the data to keep in step, less code, and errors found by a type checker.

The [free-tier rule](../../AGENTS.md#free-tier-only) applies: whatever we choose must run without a paid plan.

## Decision

1. **New web projects prefer HTML rendered on the server.** HTMX swaps fragments of a page, Alpine.js holds small
   browser state, and Tailwind styles it with the Equilux theme.
2. **The server stays on one Cloudflare Worker**, written in strict TypeScript with Hono, with D1 when the project
   stores data. Better Auth and Drizzle are used when a project needs sign-in or many queries, so that web projects
   and the iPhone app server maintain the same parts.
3. **Go is not adopted.** It has no mature free home that fits our hosting; see the options below.
4. **Existing projects may move one screen at a time**, when a screen needs significant new or changed function.
   There is no rewrite, and small fixes stay on the stack the screen already uses.
5. **New projects use pnpm.** An existing project on npm switches at its next significant change.
6. **The first new web project on this stack is built to become the web template.**
   [ADR 0001](0001-profile-status-and-ios-initial-state.md) stands: the web profile stays Draft until then.

The iPhone app server does not change. It returns data to an app, not pages to a browser.

The rules that go with the stack are in the [web profile](../../profiles/web.md#htmx-rules).

## Options considered

Hosting facts were checked on 2026-12-28 against the sources at the end. Check them again before relying on them.

| Option | Assessment |
| --- | --- |
| HTMX on a TypeScript Worker (chosen) | Free, on the hosting we already run. Keeps most of the benefit, because HTMX works with any server that returns HTML. TypeScript stands in for Go's types |
| Go on Workers, compiled to WebAssembly | Free, but the library that does it calls itself experimental. Its D1 driver is alpha and has no transactions. It starts a new Go program for each request, and the free plan allows 10 ms of CPU per request. The real cost was not measured. Bundle size is not the obstacle: the free limit is now 64 MiB uncompressed |
| Go in Cloudflare Containers | The best fit for Go, but only on the paid Workers plan |
| Go on another host | Google Cloud Run has a free allowance but needs a billing account. Render's free servers sleep after 15 minutes without traffic, and its free database expires after 30 days. Either one adds a second host, and D1 is no longer a direct connection |
| Keep the current stack for new projects | No new parts to learn, but each application grows its own browser program |
| A single-page-app framework | Adds the browser-side copy of the data that this decision is meant to avoid |

## Consequences

- HTMX, Alpine.js and Tailwind are **new here: neither web repository uses them yet**. The first project tests this decision.
- The web profile describes two stacks until the existing projects move or retire.
- Pages that need drag-and-drop, rich text editing or offline use do not suit HTMX. They get an isolated script on that
  screen only.
- Server rendering uses CPU that the browser used to spend. On the free plan, a page that does heavy work can hit the
  10 ms limit, so large pages load their parts as separate fragments.
- **Left to the first project:** Hono's `html` helper or JSX for templates. Both escape by default. The helper needs no
  build step; JSX is checked more closely but must be compiled before the Node test runner can load it. The project
  records its choice in its own ADR.

**Look at Go again when** Containers reach the free plan, the Go library for Workers is stable and supports D1
transactions, or the free-tier rule ends.

## Sources

- [Cloudflare Workers limits](https://developers.cloudflare.com/workers/platform/limits/) and
  [Containers](https://developers.cloudflare.com/containers/)
- [workers-go feature support](https://workers-go.syumai.dev/introduction), its
  [D1 page](https://workers-go.syumai.dev/cloudflare/d1), and its
  [Worker entry code](https://github.com/syumai/workers-go/blob/main/cmd/workers-assets-gen/assets/runtimes/cloudflare/worker.mjs)
- [Cloud Run pricing](https://cloud.google.com/run/pricing) and the
  [Google Cloud free tier](https://docs.cloud.google.com/free/docs/free-cloud-features)
- [Render's free tier](https://render.com/docs/free)
- [HTMX security settings](https://htmx.org/docs/#security) and
  [Alpine's CSP build](https://alpinejs.dev/advanced/csp)
