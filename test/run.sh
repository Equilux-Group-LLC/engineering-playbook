#!/usr/bin/env bash
# Toolkit self-tests. Usage: test/run.sh   (exit 0 = all pass)
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pass=0 fail=0
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

ok()   { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '     %s\n' "$2"; }
expect_status() { # expect_status <name> <expected> <cmd...>
  local name="$1" want="$2"; shift 2
  local out; out="$("$@" 2>&1)"; local got=$?
  if [[ "$got" == "$want" ]]; then ok "$name"; else bad "$name" "exit $got, want $want: $out"; fi
}
new_repo() { # new_repo <dir>
  git init -q "$1" && git -C "$1" config user.email t@example.com && git -C "$1" config user.name Test
  git -C "$1" commit -q --allow-empty -m init
}

# ---- tests-changed.sh ----
r="$work/tc"; new_repo "$r"; base="$(git -C "$r" rev-parse HEAD)"
tc() { (cd "$r" && bash "$root/scripts/tests-changed.sh" "$base" HEAD); }
mkdir -p "$r/docs"; echo x > "$r/docs/a.md"; git -C "$r" add -A; git -C "$r" commit -qm docs
expect_status "tests-changed: docs-only change passes" 0 tc
mkdir -p "$r/src"; echo x > "$r/src/app.js"; git -C "$r" add -A; git -C "$r" commit -qm src
expect_status "tests-changed: source without tests fails" 1 tc
expect_status "tests-changed: label without reason still fails" 1 env PR_LABELS="bug,no-test-needed" bash -c "cd '$r' && bash '$root/scripts/tests-changed.sh' $base HEAD"
expect_status "tests-changed: label plus reason passes" 0 env PR_LABELS="no-test-needed" PR_BODY=$'Intro\nNo test needed: log message wording only' bash -c "cd '$r' && bash '$root/scripts/tests-changed.sh' $base HEAD"
expect_status "tests-changed: reason without label fails" 1 env PR_BODY="No test needed: because" bash -c "cd '$r' && bash '$root/scripts/tests-changed.sh' $base HEAD"
# Issue #53: template sync PRs are exempt, but only with the App as author, its branch, and the same repository.
tcs() { # tcs <author> <head-ref> <head-repo>
  env PR_AUTHOR="$1" PR_HEAD_REF="$2" PR_HEAD_REPO="$3" PR_BASE_REPO=example/app PR_TITLE="chore(sync): template 0000000" \
    bash -c "cd '$r' && bash '$root/scripts/tests-changed.sh' $base HEAD"
}
sync_app='equilux-template-sync[bot]'
expect_status "tests-changed: a template sync PR is exempt" 0 tcs "$sync_app" bot/template-sync example/app
expect_status "tests-changed: the sync branch from another author is not exempt" 1 tcs octocat bot/template-sync example/app
expect_status "tests-changed: a login like the sync App's is not exempt" 1 tcs equilux-template-sync bot/template-sync example/app
expect_status "tests-changed: the sync App on another branch is not exempt" 1 tcs "$sync_app" feature/x example/app
expect_status "tests-changed: the sync branch in a fork is not exempt" 1 tcs "$sync_app" bot/template-sync octocat/app
expect_status "tests-changed: missing repository names are not exempt" 1 env PR_AUTHOR="$sync_app" PR_HEAD_REF=bot/template-sync bash -c "cd '$r' && bash '$root/scripts/tests-changed.sh' $base HEAD"
tc_env='import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["tests-changed"]["steps"]
env = next(s for s in steps if s.get("name") == "Check")["env"]
pr = "github.event.pull_request."
want = {"PR_AUTHOR": pr + "user.login", "PR_HEAD_REF": pr + "head.ref",
        "PR_HEAD_REPO": pr + "head.repo.full_name", "PR_BASE_REPO": "github.repository"}
for key, value in want.items():
    assert env.get(key) == "${{ %s }}" % value, (key, env.get(key))'
python3 -c "$tc_env" "$root/.github/workflows/tests-changed.yml" 2>"$work/tcenv.log" \
  && ok "tests-changed: the workflow passes the PR's author, branch and repositories" || bad "tests-changed: the workflow passes the PR's author, branch and repositories" "$(tail -1 "$work/tcenv.log")"
echo x > "$r/src/app.test.js"; git -C "$r" add -A; git -C "$r" commit -qm test
expect_status "tests-changed: co-located test file counts" 0 tc
r2="$work/tc2"; new_repo "$r2"; b2="$(git -C "$r2" rev-parse HEAD)"
mkdir -p "$r2/internal" "$r2/tests"; echo x > "$r2/internal/x.go"; echo x > "$r2/tests/x_test.go"; git -C "$r2" add -A; git -C "$r2" commit -qm go
expect_status "tests-changed: tests/ directory counts" 0 bash -c "cd '$r2' && bash '$root/scripts/tests-changed.sh' $b2 HEAD"

# ---- issue-link.sh ----
il() { env BASE_REF="${2:-main}" DEFAULT_BRANCH=main PR_BODY="$1" PR_AUTHOR="${3:-octocat}" bash "$root/scripts/issue-link.sh"; }
expect_status "issue-link: Closes #N passes" 0 il $'## What & why\nCloses #12'
expect_status "issue-link: Fixes owner/repo#N passes" 0 il 'Fixes Equilux-Group-LLC/engineering-playbook#3'
expect_status "issue-link: lowercase resolves passes" 0 il 'resolves #7 and more'
expect_status "issue-link: No issue with reason passes" 0 il 'No issue: typo in README'
expect_status "issue-link: empty body fails" 1 il ''
expect_status "issue-link: bare reference fails" 1 il 'Related to #12'
expect_status "issue-link: placeholder fails" 1 il 'Closes #'
expect_status "issue-link: No issue without reason fails" 1 il 'No issue:'
expect_status "issue-link: keyword inside a word fails" 1 il 'Encloses #12'
expect_status "issue-link: non-default base skips" 0 il '' release/1.x
# Dependabot writes its own description, so its PRs are exempt. Only that exact author is.
dep_body=$'Bumps example-package from 1.0.0 to 1.0.1.\n\nRelease notes: fixes a crash.'
expect_status "issue-link: Dependabot PR without a closing line passes" 0 il "$dep_body" main 'dependabot[bot]'
out="$(il "$dep_body" main 'dependabot[bot]' 2>&1)"
[[ "$out" == *"PASS (exempt)"*"dependabot[bot]"* ]] && ok "issue-link: Dependabot exemption says why" || bad "issue-link: Dependabot exemption says why" "$out"
expect_status "issue-link: the same description from a person fails" 1 il "$dep_body" main octocat
for who in dependabot 'dependabotb' 'Dependabot[bot]' 'dependabot[bot]x' 'renovate[bot]' 'github-actions[bot]'; do
  expect_status "issue-link: author '$who' is not exempt" 1 il "$dep_body" main "$who"
done
expect_status "issue-link: unset author is not exempt" 1 env -u PR_AUTHOR BASE_REF=main PR_BODY="$dep_body" bash "$root/scripts/issue-link.sh"
# The exemption trusts PR_AUTHOR, so both workflows must take it from the PR's author, not from who ran the job.
for wf in issue-link.yml pr-issue-link.yml; do
  grep -qE '^[[:space:]]+PR_AUTHOR: \$\{\{ github\.event\.pull_request\.user\.login \}\}$' "$root/.github/workflows/$wf" \
    && ! grep -q 'github\.actor' "$root/.github/workflows/$wf" \
    && ok "issue-link: $wf passes the PR author through env" || bad "issue-link: $wf passes the PR author through env"
done

# ---- run-contract.sh ----
p="$work/rc-npm"; mkdir -p "$p"; echo '{"scripts":{"verify":"echo ran-npm-verify"}}' > "$p/package.json"
out="$(bash "$root/scripts/run-contract.sh" verify "$p" 2>&1)"
[[ "$out" == *ran-npm-verify* ]] && ok "run-contract: package.json script" || bad "run-contract: package.json script" "$out"
p="$work/rc-make"; mkdir -p "$p"; printf 'verify:\n\t@echo ran-make-verify\n' > "$p/Makefile"
out="$(bash "$root/scripts/run-contract.sh" verify "$p" 2>&1)"
[[ "$out" == *ran-make-verify* ]] && ok "run-contract: Makefile target" || bad "run-contract: Makefile target" "$out"
p="$work/rc-none"; mkdir -p "$p"
expect_status "run-contract: missing command exits 2" 2 bash "$root/scripts/run-contract.sh" verify "$p"
p="$work/rc-fail"; mkdir -p "$p"; echo '{"scripts":{"verify":"exit 7"}}' > "$p/package.json"
expect_status "run-contract: propagates failure" 7 bash "$root/scripts/run-contract.sh" verify "$p"
out="$(bash "$root/scripts/run-contract.sh" --resolve verify "$p" 2>&1)"
[[ "$out" == "npm run verify" ]] && ok "run-contract: --resolve prints the runner without running" || bad "run-contract: --resolve prints the runner without running" "$out"
expect_status "run-contract: --resolve of a missing command exits 2" 2 bash "$root/scripts/run-contract.sh" --resolve verify:fast "$p"

# ---- guard-test-weakening.sh ----
gp="$work/guard-proj"; mkdir -p "$gp/src" "$gp/test"
guard() { CLAUDE_PROJECT_DIR="$gp" bash "$root/scripts/guard-test-weakening.sh"; }
hook() { # hook <tool> <rel-path> <tool_input JSON object>: hook input with file_path added
  python3 -c 'import json, sys; r, t, p, ti = sys.argv[1:]; ti = json.loads(ti); ti["file_path"] = r + "/" + p
print(json.dumps({"tool_name": t, "cwd": r, "tool_input": ti}))' "$gp" "$@"
}
edit() { # edit <rel-path> <old> <new>
  hook Edit "$1" "$(python3 -c 'import json, sys; print(json.dumps({"old_string": sys.argv[1], "new_string": sys.argv[2], "replace_all": False}))' "$2" "$3")"
}
blocks() { local out got; out="$(guard 2>&1 <<<"$2")"; got=$?
  if [[ "$got" == 2 && "$out" == *"own commit"* ]]; then ok "guard: blocks $1"; else bad "guard: blocks $1" "exit $got: $out"; fi; }
passes() { local out got; out="$(guard 2>&1 <<<"$2")"; got=$?
  if [[ "$got" == 0 && -z "$out" ]]; then ok "guard: allows $1"; else bad "guard: allows $1" "exit $got: $out"; fi; }
while IFS='|' read -r marker path before after; do
  blocks "adding $marker" "$(edit "$path" "$before" "$(printf '%b' "$after")")"
done <<'MARKERS'
.skip(|test/cart.test.js|it("adds", () => {|it.skip("adds", () => {
xit(|test/cart.test.js|it("adds", () => {|xit("adds", () => {
.only(|src/cart.spec.ts|describe("cart", () => {|describe.only("cart", () => {
@pytest.mark.skip|tests/test_cart.py|def test_adds():|@pytest.mark.skip(reason="later")\ndef test_adds():
@pytest.mark.xfail|tests/test_cart.py|def test_adds():|@pytest.mark.xfail\ndef test_adds():
t.Skip(|internal/cart_test.go|func TestAdds(t *testing.T) {|func TestAdds(t *testing.T) {\n\tt.Skip("later")
#[ignore]|tests/cart.rs|#[test]|#[test]\n#[ignore]
.disabled(|Tests/CartTests.swift|@Test func adds() {|@Test(.disabled("later")) func adds() {
withKnownIssue|Tests/CartTests.swift|#expect(total(1) == 1)|withKnownIssue { #expect(total(1) == 1) }
XCTSkip|App/CartTests.swift|func testAdds() throws {|func testAdds() throws {\n  throw XCTSkip("later")
MARKERS
body=$'  expect(total(1)).toBe(1)\n'
blocks "removing an assertion" "$(edit internal/cart_test.go $'assert.Equal(t, 1, total(1))\nassert.Equal(t, 2, total(2))' 'assert.Equal(t, 1, total(1))')"
blocks "commenting out an assertion" "$(edit tests/test_cart.py '    assert total(1) == 1' '    # assert total(1) == 1')"
blocks "deleting Swift #expect and #require" "$(edit Tests/CartTests.swift $'#expect(a == 1)\nlet b = try #require(c)' 'let b = c!')"
blocks "deleting an XCTAssert" "$(edit App/CartTests.swift 'XCTAssertEqual(total(1), 1)' '')"
blocks "a removal in a _test. file" "$(edit src/cart_test.py '    assert total(1) == 1' '    pass')"
blocks "a removal under a nested test/ directory" "$(edit packages/cart/test/total.js "$body" '')"
printf 'test("a", () => {\n%s%s})\n' "$body" "$body" > "$gp/test/w.test.js"
blocks "a Write that drops assertions" "$(hook Write test/w.test.js '{"content": "test(\"a\", () => {})\n"}')"
blocks "a replace_all Edit that drops every copy" "$(hook Edit test/w.test.js '{"old_string": "  expect(total(1)).toBe(1)\n", "new_string": "", "replace_all": true}')"
blocks "a MultiEdit that drops assertions" "$(hook MultiEdit test/w.test.js '{"edits": [{"old_string": "expect(total(1)).toBe(1)", "new_string": ""}]}')"
passes "a new test file" "$(hook Write test/new.test.js '{"content": "test(\"adds\", () => {\n  expect(total(1)).toBe(1)\n})\n"}')"
passes "rewriting a test file with every assertion kept" "$(hook Write test/w.test.js "$(python3 -c 'import json, sys; print(json.dumps({"content": open(sys.argv[1]).read().replace("\"a\"", "\"adds one\"")}))' "$gp/test/w.test.js")")"
passes "renaming a test" "$(edit test/cart.test.js 'it("adds", () => {' 'it("adds one item to the total", () => {')"
passes "moving assertions" "$(edit test/cart.test.js $'  expect(a).toBe(1)\n  expect(b).toBe(2)' $'  expect(b).toBe(2)\n  expect(a).toBe(1)')"
passes "adding assertions" "$(edit test/cart.test.js "$body" "$body$body")"
passes "exit( in a test helper" "$(edit test/helpers.sh 'true' 'exit(1)')"
passes "skipping in source code" "$(edit src/list.js 'items' 'items.skip(1)')"
passes "removing expect from source code" "$(edit src/check.js 'expect(x)' '')"
passes "a non-edit tool" '{"tool_name":"Bash","tool_input":{"command":"ls"}}'
passes "unparsable input" 'not json'

# ---- check-conformance.sh ----
cg() { bash "$root/scripts/check-conformance.sh" "$1"; }
good="$work/conf-good"; new_repo "$good"; mkdir -p "$good/.github/workflows" "$good/test/invariants"
printf '%s\n' '{"scripts":{"verify":"true","verify:fast":"true"}}' > "$good/package.json"
cp "$root/templates/invariants/CATALOG.yaml" "$good/test/invariants/CATALOG.yaml"
cp "$root/templates/AGENTS.testing.md" "$good/AGENTS.md"
cp "$root/templates/workflows/pr-review.yml" "$good/.github/workflows/pr-review.yml"
printf 'playbook: v1.1.0   # release\nprofile: web\ntemplate: Example-Org/web-template\ntemplate_ref: 0123456789abcdef0123456789abcdef01234567\n' > "$good/.equilux.yml"
expect_status "conformance: conforming repo passes" 0 cg "$good"
# skip-drafts without ready_for_review leaves the draft's green "skipped" check standing once the PR is marked ready.
cp "$root/templates/workflows/pr-checks.yml" "$good/.github/workflows/pr-checks.yml"
expect_status "conformance: template's commented-out skip-drafts passes" 0 cg "$good"
sed -i.bak 's/^      # skip-drafts: true/      skip-drafts: true/' "$good/.github/workflows/pr-checks.yml"
out="$(cg "$good" 2>&1)"
[[ "$out" == *"FAIL drafts: pr-checks.yml skips drafts and runs on ready_for_review"* ]] \
  && ok "conformance: skip-drafts without ready_for_review fails" || bad "conformance: skip-drafts without ready_for_review fails" "$out"
sed -i.bak 's/types: \[opened, synchronize, reopened\]/types: [opened, synchronize, reopened, ready_for_review]/' "$good/.github/workflows/pr-checks.yml"
expect_status "conformance: skip-drafts with ready_for_review passes" 0 cg "$good"
rm "$good/.github/workflows/pr-checks.yml" "$good/.github/workflows/pr-checks.yml.bak"
nc="$work/conf-bad"; new_repo "$nc"; mkdir -p "$nc/.github/workflows" "$nc/test/invariants"
printf '%s\n' '{"scripts":{"verify":"true"}}' > "$nc/package.json"
printf -- '- id: A\n  rule: [unclosed\n' > "$nc/test/invariants/CATALOG.yaml"
printf '# Rules\n' > "$nc/AGENTS.md"
printf 'jobs:\n  review:\n    uses: Equilux-Group-LLC/engineering-playbook/.github/workflows/ai-review.yml@main\n' > "$nc/.github/workflows/pr-review.yml"
printf 'profile: web\ntemplate: Example-Org/web-template\n' > "$nc/.equilux.yml"
out="$(cg "$nc" 2>&1)"; got=$?
[[ "$got" == 1 ]] && ok "conformance: non-conforming repo fails" || bad "conformance: non-conforming repo fails" "exit $got"
for check in "contract: verify:fast resolves" "catalog: test/invariants/CATALOG.yaml parses" "agents: testing block" \
             "review: ai-review.yml is called at @v1" ".equilux.yml: playbook names a release" ".equilux.yml: template_ref pins"; do
  [[ "$out" == *"FAIL $check"* ]] && ok "conformance: reports '$check'" || bad "conformance: reports '$check'" "$out"
done
[[ "$out" == *"ok   contract: verify resolves"* ]] && ok "conformance: still passes the checks that hold" || bad "conformance: still passes the checks that hold" "$out"
rm "$nc/.equilux.yml" "$nc/.github/workflows/pr-review.yml" "$nc/test/invariants/CATALOG.yaml"
out="$(cg "$nc" 2>&1)"
[[ "$out" == *"FAIL .equilux.yml: present"* && "$out" == *"FAIL review: a workflow calls ai-review.yml@v1"* && "$out" == *"FAIL catalog: test/invariants/CATALOG.yaml exists"* ]] \
  && ok "conformance: reports missing .equilux.yml, review caller and catalog" || bad "conformance: reports missing .equilux.yml, review caller and catalog" "$out"
# A profile's catalog path wins over the default; its mention of the toolkit's templates/ copy does not.
ftk="$work/fake-toolkit"; mkdir -p "$ftk/scripts" "$ftk/profiles"; cp "$root/scripts/check-conformance.sh" "$root/scripts/run-contract.sh" "$ftk/scripts/"
printf 'Starts from `templates/invariants/CATALOG.yaml`; apps keep it in `app/invariants/CATALOG.yaml`.\n' > "$ftk/profiles/fake.md"
sed 's/^profile: web/profile: fake/' "$good/.equilux.yml" > "$good/.equilux.yml.new" && mv "$good/.equilux.yml.new" "$good/.equilux.yml"
out="$(bash "$ftk/scripts/check-conformance.sh" "$good" 2>&1)"
[[ "$out" == *"FAIL catalog: app/invariants/CATALOG.yaml exists"* ]] && ok "conformance: uses the profile's catalog path, not its templates/ mention" \
  || bad "conformance: uses the profile's catalog path, not its templates/ mention" "$out"
mkdir -p "$good/app/invariants"; cp "$root/templates/invariants/CATALOG.yaml" "$good/app/invariants/"
expect_status "conformance: passes with the catalog at the profile's path" 0 bash "$ftk/scripts/check-conformance.sh" "$good"
# A profile with a release gate (it names `verify:release`) requires the command; one without does not (Part 6).
out="$(bash "$ftk/scripts/check-conformance.sh" "$good" 2>&1)"
[[ "$out" != *"verify:release"* ]] && ok "conformance: no release-gate check when the profile has none" \
  || bad "conformance: no release-gate check when the profile has none" "$out"
printf '| `verify:release` | `verify` plus L5 | < 15 min |\n' >> "$ftk/profiles/fake.md"
out="$(bash "$ftk/scripts/check-conformance.sh" "$good" 2>&1)"; got=$?
[[ "$got" == 1 && "$out" == *"FAIL contract: verify:release resolves"* ]] && ok "conformance: release-gate profile without verify:release fails" \
  || bad "conformance: release-gate profile without verify:release fails" "exit $got: $out"
printf '%s\n' '{"scripts":{"verify":"true","verify:fast":"true","verify:release":"true"}}' > "$good/package.json"
expect_status "conformance: release-gate profile with verify:release passes" 0 bash "$ftk/scripts/check-conformance.sh" "$good"

# ---- check-conformance.sh: synced template files (ADR-0003 A2.4) ----
# A fake template (fake data, local git, no network) and an app created from it. Drift is REPORTED, never a failure.
tpl="$work/fake-template"; new_repo "$tpl"; mkdir -p "$tpl/Edge" "$tpl/scripts"
printf '{"name":"fake-edge","version":"0.0.0"}\n' > "$tpl/Edge/package.json"
printf 'lock: fake\n' > "$tpl/Edge/pnpm-lock.yaml"
printf 'packages: []\n' > "$tpl/Edge/pnpm-workspace.yaml"
printf '// fake vitest config\n' > "$tpl/Edge/vitest.config.ts"
printf 'name = "template-worker"\n' > "$tpl/Edge/wrangler.toml"
printf '#!/bin/sh\necho fake verify\n' > "$tpl/scripts/verify"
printf '# Rules\n\n<!-- BEGIN equilux-testing-harness -->\nfake block\n<!-- END equilux-testing-harness -->\n' > "$tpl/AGENTS.md"
printf 'profile: web\nmanaged:\n  - scripts/verify*\n  - Edge/package.json   # toolchain\n  - Edge/pnpm-lock.yaml\n  - Edge/pnpm-workspace.yaml\n  - Edge/vitest.config.ts\n  - AGENTS.md#equilux-testing-harness\n' > "$tpl/.equilux.yml"
git -C "$tpl" add -A; git -C "$tpl" commit -qm template; tref="$(git -C "$tpl" rev-parse HEAD)"
mkapp() { # mkapp <dir>: an app that starts byte-identical to the template's managed files
  rm -rf "$1"; cp -R "$good" "$1"; rm -rf "$1/.git"; git init -q "$1"
  mkdir -p "$1/Edge" "$1/scripts"; cp "$tpl"/Edge/* "$1/Edge/"; cp "$tpl/scripts/verify" "$1/scripts/verify"
  printf 'playbook: v1.1.0\nprofile: web\ntemplate: Example-Org/web-template\ntemplate_ref: %s\n' "$tref" > "$1/.equilux.yml"
}
cgt() { env TEMPLATE_DIR="$tpl" bash "$root/scripts/check-conformance.sh" "$1"; }
app="$work/conf-sync"; mkapp "$app"
out="$(cgt "$app" 2>&1)"; got=$?
[[ "$got" == 0 && "$out" == *"ok   template: managed files match template_ref"* && "$out" != *"WARN"* ]] \
  && ok "conformance: synced files identical to template_ref pass quietly" || bad "conformance: synced files identical to template_ref pass quietly" "exit $got: $out"
expect_status "conformance: no template checkout is not a failure" 0 cg "$app"
out="$(cg "$app" 2>&1)"
[[ "$out" == *"skip template:"* && "$out" == *"TEMPLATE_DIR"* ]] && ok "conformance: no template checkout says the drift check was skipped" || bad "conformance: no template checkout says the drift check was skipped" "$out"
out="$(env TEMPLATE_DIR="$work/not-a-repo" bash "$root/scripts/check-conformance.sh" "$app" 2>&1)"; got=$?
[[ "$got" == 0 && "$out" == *"skip template:"* ]] && ok "conformance: unreadable template checkout is a skip, not a failure" || bad "conformance: unreadable template checkout is a skip, not a failure" "exit $got: $out"
printf '{"name":"fake-edge","dependencies":{"fake-lib":"1.0.0"}}\n' > "$app/Edge/package.json"
out="$(cgt "$app" 2>&1)"; got=$?
[[ "$got" == 0 && "$out" == *"WARN template: Edge/package.json differs from the template at template_ref"* ]] \
  && ok "conformance: a drifted Edge/ file is reported and does not fail" || bad "conformance: a drifted Edge/ file is reported and does not fail" "exit $got: $out"
[[ "$out" == *"app_owned"* ]] && ok "conformance: the report names the opt-out key" || bad "conformance: the report names the opt-out key" "$out"
[[ "$out" != *"WARN template: Edge/pnpm-lock.yaml"* ]] && ok "conformance: files that match are not reported" || bad "conformance: files that match are not reported" "$out"
out="$(env GITHUB_ACTIONS=true TEMPLATE_DIR="$tpl" bash "$root/scripts/check-conformance.sh" "$app" 2>&1)"
[[ "$out" == *"::warning title=Template drift::Edge/package.json"* ]] && ok "conformance: drift becomes a GitHub warning annotation in CI" || bad "conformance: drift becomes a GitHub warning annotation in CI" "$out"
rm "$app/Edge/pnpm-lock.yaml"; printf 'echo changed\n' >> "$app/scripts/verify"
out="$(cgt "$app" 2>&1)"; got=$?
[[ "$got" == 0 && "$out" == *"WARN template: Edge/pnpm-lock.yaml is missing"* && "$out" == *"WARN template: scripts/verify differs"* ]] \
  && ok "conformance: missing and non-Edge managed files are reported too, still without failing" || bad "conformance: missing and non-Edge managed files are reported too, still without failing" "exit $got: $out"
cp "$tpl/Edge/pnpm-lock.yaml" "$app/Edge/"; cp "$tpl/scripts/verify" "$app/scripts/verify"
printf 'app_owned:\n  - Edge/package.json   # adds fake-lib\n' >> "$app/.equilux.yml"
out="$(cgt "$app" 2>&1)"; got=$?
[[ "$got" == 0 && "$out" != *"WARN"* && "$out" == *"ok   template: Edge/package.json is app-owned"* ]] \
  && ok "conformance: an app_owned file stops being reported" || bad "conformance: an app_owned file stops being reported" "exit $got: $out"
printf 'x\n' >> "$app/Edge/vitest.config.ts"
out="$(cgt "$app" 2>&1)"
[[ "$out" == *"WARN template: Edge/vitest.config.ts differs"* && "$out" != *"WARN template: Edge/package.json"* ]] \
  && ok "conformance: app_owned opts out one file only" || bad "conformance: app_owned opts out one file only" "$out"
cp "$tpl/Edge/vitest.config.ts" "$app/Edge/"
printf 'app code\n' > "$app/Edge/app.ts"; printf 'name = "my-worker"\n' > "$app/Edge/wrangler.toml"
out="$(cgt "$app" 2>&1)"
[[ "$out" != *"WARN"* ]] && ok "conformance: app-owned files outside the managed list are never compared" || bad "conformance: app-owned files outside the managed list are never compared" "$out"
sed -i.bak 's/template_ref: .*/template_ref: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/' "$app/.equilux.yml"
out="$(cgt "$app" 2>&1)"; got=$?
[[ "$got" == 0 && "$out" == *"skip template:"* ]] && ok "conformance: template_ref missing from the checkout skips the drift check" || bad "conformance: template_ref missing from the checkout skips the drift check" "exit $got: $out"
# A repo with no template (equilux, nursing-calendar) and no Edge/ sees no new output and no new behavior.
nt="$work/conf-notemplate"; rm -rf "$nt"; cp -R "$good" "$nt"; rm -rf "$nt/.git"
printf 'playbook: v1.1.0\nprofile: web\n' > "$nt/.equilux.yml"
out="$(cgt "$nt" 2>&1)"; got=$?
[[ "$got" == 0 && "$out" != *"template:"* ]] && ok "conformance: a repo with no template is unchanged" || bad "conformance: a repo with no template is unchanged" "exit $got: $out"

# ---- managed-block.sh ----
# shellcheck source=../scripts/lib/managed-block.sh
source "$root/scripts/lib/managed-block.sh"
f="$work/AGENTS.md"; printf '# Rules\n\nKeep me.\n' > "$f"
upsert_block "$f" "$root/templates/AGENTS.testing.md"; upsert_block "$f" "$root/templates/AGENTS.testing.md"
n="$(grep -c 'BEGIN equilux-testing-harness' "$f")"
[[ "$n" == 1 ]] && grep -q 'Keep me.' "$f" && ok "managed-block: idempotent upsert keeps user text" || bad "managed-block: idempotent upsert" "blocks=$n"
upsert_block "$f" "$root/claude/CLAUDE.issues.md" equilux-issue-linking; upsert_block "$f" "$root/claude/CLAUDE.issues.md" equilux-issue-linking
[[ "$(grep -c 'BEGIN equilux-issue-linking' "$f")" == 1 && "$(grep -c 'BEGIN equilux-testing-harness' "$f")" == 1 ]] \
  && ok "managed-block: named block sits beside the testing block" || bad "managed-block: named block sits beside the testing block"
remove_block "$f" equilux-issue-linking
! grep -q 'equilux-issue-linking' "$f" && grep -q 'BEGIN equilux-testing-harness' "$f" && ok "managed-block: remove named block only" || bad "managed-block: remove named block only"
remove_block "$f"
! grep -q 'equilux-testing-harness' "$f" && grep -q 'Keep me.' "$f" && ok "managed-block: remove" || bad "managed-block: remove"

# ---- bootstrap-repo.sh ----
t="$work/proj"; new_repo "$t"; mkdir -p "$t/.github/workflows"; echo "mine" > "$t/.github/workflows/pr-checks.yml"
expect_status "bootstrap: runs" 0 bash "$root/scripts/bootstrap-repo.sh" "$t"
for path in docs/testing-harness-playbook.md .harness/run-contract.sh .cursor/rules/testing.mdc AGENTS.md \
            .github/workflows/pr-review.yml .github/workflows/pr-tests-changed.yml .github/workflows/pr-issue-link.yml lefthook.yml test/invariants/CATALOG.yaml \
            .harness/guard-test-weakening.sh .claude/settings.json; do
  [[ -e "$t/$path" ]] && ok "bootstrap: creates $path" || bad "bootstrap: creates $path"
done
[[ "$(cat "$t/.github/workflows/pr-checks.yml")" == mine ]] && ok "bootstrap: keeps existing starter" || bad "bootstrap: keeps existing starter"
[[ -x "$t/.harness/guard-test-weakening.sh" ]] && cmp -s "$t/.harness/guard-test-weakening.sh" "$root/scripts/guard-test-weakening.sh" \
  && ok "bootstrap: installs the guard as a managed, executable copy" || bad "bootstrap: installs the guard as a managed, executable copy"
t3="$work/proj-settings"; new_repo "$t3"; mkdir -p "$t3/.claude"; echo '{"permissions":{}}' > "$t3/.claude/settings.json"
out="$(bash "$root/scripts/bootstrap-repo.sh" "$t3" 2>&1)"
[[ "$(cat "$t3/.claude/settings.json")" == '{"permissions":{}}' && "$out" == *"add the hooks from templates/claude/settings.json"* && -x "$t3/.harness/guard-test-weakening.sh" ]] \
  && ok "bootstrap: keeps an existing .claude/settings.json and says to add the hooks" || bad "bootstrap: keeps an existing .claude/settings.json and says to add the hooks" "$out"
bash "$root/scripts/bootstrap-repo.sh" "$t" --force >/dev/null
grep -q 'verify.yml@v1' "$t/.github/workflows/pr-checks.yml" && ok "bootstrap: --force replaces starter" || bad "bootstrap: --force replaces starter"
grep -q 'issue-link.yml@v1' "$t/.github/workflows/pr-issue-link.yml" && grep -q 'edited' "$t/.github/workflows/pr-issue-link.yml" \
  && ok "bootstrap: issue-link starter calls the shared check on edits" || bad "bootstrap: issue-link starter calls the shared check on edits"
grep -q 'ai-review.yml@v1' "$t/.github/workflows/pr-review.yml" && grep -q 'ready_for_review' "$t/.github/workflows/pr-review.yml" \
  && ! grep -q 'ai-review.yml' "$t/.github/workflows/pr-checks.yml" \
  && ok "bootstrap: AI review is its own starter, run again when marked ready" || bad "bootstrap: AI review is its own starter, run again when marked ready"
for wf in pr-checks.yml pr-tests-changed.yml pr-issue-link.yml; do
  ! grep -q 'ready_for_review' "$t/.github/workflows/$wf" && ok "bootstrap: $wf does not re-run when marked ready" || bad "bootstrap: $wf does not re-run when marked ready"
done
t2="$work/proj-old"; new_repo "$t2"; mkdir -p "$t2/.github/workflows"
printf 'jobs:\n  review:\n    uses: Equilux-Group-LLC/engineering-playbook/.github/workflows/ai-review.yml@v1\n' > "$t2/.github/workflows/pr-checks.yml"
out="$(bash "$root/scripts/bootstrap-repo.sh" "$t2" 2>&1)"
[[ ! -e "$t2/.github/workflows/pr-review.yml" && "$out" == *"pr-checks.yml already runs the AI review"* ]] \
  && ok "bootstrap: no second AI review beside an older pr-checks.yml" || bad "bootstrap: no second AI review beside an older pr-checks.yml" "$out"
[[ "$(grep -c 'BEGIN equilux-testing-harness' "$t/AGENTS.md")" == 1 ]] && ok "bootstrap: re-run keeps one AGENTS block" || bad "bootstrap: re-run keeps one AGENTS block"
expect_status "bootstrap: refuses non-git dir" 1 bash "$root/scripts/bootstrap-repo.sh" "$work"

# ---- install-local.sh (against a local clone, fake HOME) ----
src="$work/toolkit-src"; cp -R "$root" "$src"; rm -rf "$src/.git"; new_repo "$src" >/dev/null; git -C "$src" add -A; git -C "$src" commit -qm toolkit
fakehome="$work/home"; mkdir -p "$fakehome/.claude"; printf 'My own rule.\n' > "$fakehome/.claude/CLAUDE.md"
run_install() { env HOME="$fakehome" CLAUDE_CONFIG_DIR="$fakehome/.claude" HARNESS_REPO_URL="$src" HARNESS_HOME="$fakehome/Developer/engineering-playbook" PATH="/usr/bin:/bin:$PATH" bash "$root/scripts/install-local.sh" "$@"; }
expect_status "install-local: first run" 0 run_install
expect_status "install-local: second run (update)" 0 run_install
[[ -L "$fakehome/.claude/skills/testing-harness" && -f "$fakehome/.claude/skills/testing-harness/SKILL.md" ]] && ok "install-local: skill symlink resolves" || bad "install-local: skill symlink resolves"
[[ -s "$fakehome/.claude/skills/testing-harness/references/testing-harness-playbook.md" ]] && ok "install-local: playbook reachable through skill" || bad "install-local: playbook reachable through skill"
dr="$fakehome/.claude/skills/dependency-remediation"
[[ -L "$dr" ]] && grep -q '^name: dependency-remediation$' "$dr/SKILL.md" && [[ -s "$(cd "$dr" && pwd -P)/../../playbook/dependency-remediation.md" ]] \
  && ok "install-local: dependency-remediation skill resolves, with its runbook" || bad "install-local: dependency-remediation skill resolves, with its runbook"
[[ ! -e "$fakehome/.claude/skills/equilux-design-system" && ! -L "$fakehome/.claude/skills/equilux-design-system" ]] \
  && ok "install-local: no design-system skill link" || bad "install-local: no design-system skill link"
[[ -L "$fakehome/.claude/agents/test-auditor.md" ]] && grep -q '^name: test-auditor' "$fakehome/.claude/agents/test-auditor.md" \
  && ok "install-local: test-auditor agent symlink resolves" || bad "install-local: test-auditor agent symlink resolves"
[[ "$(grep -c 'BEGIN equilux-testing-harness' "$fakehome/.claude/CLAUDE.md")" == 1 ]] && grep -q 'My own rule.' "$fakehome/.claude/CLAUDE.md" && ok "install-local: CLAUDE.md block once, user text kept" || bad "install-local: CLAUDE.md block"
[[ "$(grep -c 'BEGIN equilux-issue-linking' "$fakehome/.claude/CLAUDE.md")" == 1 ]] && grep -q 'Closes #N' "$fakehome/.claude/CLAUDE.md" && ok "install-local: CLAUDE.md issue-linking block once" || bad "install-local: CLAUDE.md issue-linking block once"
grep -q '^## Which repository an Issue goes in' "$fakehome/.claude/CLAUDE.md" && ok "install-local: CLAUDE.md issue-routing rule" || bad "install-local: CLAUDE.md issue-routing rule"
# Older installs linked the design-system skill into the clone. The update must remove that link, even though the
# update itself deletes its target, and must leave a link that points somewhere else alone.
hh="$fakehome/Developer/engineering-playbook"
ln -s "$hh/skills/equilux-design-system" "$fakehome/.claude/skills/equilux-design-system"
expect_status "install-local: update with a retired skill link" 0 run_install
[[ ! -e "$fakehome/.claude/skills/equilux-design-system" && ! -L "$fakehome/.claude/skills/equilux-design-system" ]] \
  && ok "install-local: update removes the retired design-system link" || bad "install-local: update removes the retired design-system link"
mkdir -p "$work/elsewhere"; ln -s "$work/elsewhere" "$fakehome/.claude/skills/equilux-design-system"
expect_status "install-local: update with a design-system link that points elsewhere" 0 run_install
[[ -L "$fakehome/.claude/skills/equilux-design-system" ]] && ok "install-local: keeps a design-system link that points elsewhere" || bad "install-local: keeps a design-system link that points elsewhere"
rm "$fakehome/.claude/skills/equilux-design-system"
expect_status "install-local: uninstall" 0 run_install --uninstall
[[ ! -L "$dr" ]] && ok "install-local: uninstall removes the dependency-remediation link" || bad "install-local: uninstall removes the dependency-remediation link"
[[ ! -e "$fakehome/.claude/agents/test-auditor.md" && ! -L "$fakehome/.claude/agents/test-auditor.md" ]] \
  && ok "install-local: uninstall removes the test-auditor link" || bad "install-local: uninstall removes the test-auditor link"
[[ ! -e "$fakehome/.claude/skills/testing-harness" && ! -e "$fakehome/.claude/skills/equilux-design-system" ]] && ! grep -q 'equilux-testing-harness\|equilux-issue-linking' "$fakehome/.claude/CLAUDE.md" && grep -q 'My own rule.' "$fakehome/.claude/CLAUDE.md" && ok "install-local: uninstall cleans up" || bad "install-local: uninstall cleans up"

# ---- consistency ----
# The settings template stays valid JSON, allows the contract commands and points both hooks at managed files.
settings_ok='import json, sys
s = json.load(open(sys.argv[1]))
want = {"Bash(.harness/run-contract.sh *)", "Bash(mise run verify*)", "Bash(git diff *)", "Bash(git status*)"}
assert want <= set(s["permissions"]["allow"])
pre = [h["command"] for m in s["hooks"]["PreToolUse"] if m["matcher"] == "Edit|Write|MultiEdit" for h in m["hooks"]]
post = [h["command"] for m in s["hooks"]["PostToolUse"] if m["matcher"] == "Edit|Write" for h in m["hooks"]]
assert any(".harness/guard-test-weakening.sh" in c for c in pre)
assert any(".harness/run-contract.sh format" in c and c.endswith("|| true") for c in post)'
python3 -c "$settings_ok" "$root/templates/claude/settings.json" 2>"$work/settings.log" \
  && ok "templates: claude/settings.json allows the contract and wires both hooks" || bad "templates: claude/settings.json allows the contract and wires both hooks" "$(tail -1 "$work/settings.log")"
frontmatter='import sys, yaml; fm = yaml.safe_load(open(sys.argv[1]).read().split("---")[1])'
tools="$(python3 -c "$frontmatter; print(fm['tools'])" "$root/claude/agents/test-auditor.md" 2>&1)"
[[ "$tools" == "Read, Grep, Glob, Bash(git diff:*), Bash(git log:*)" ]] \
  && ok "agents: test-auditor tools are read-only" || bad "agents: test-auditor tools are read-only" "$tools"
auditor_hook="$(python3 -c "$frontmatter; print(fm['hooks']['PreToolUse'][0]['hooks'][0]['command'])" "$root/claude/agents/test-auditor.md" 2>"$work/auditor.log")"
# An empty command would exit 0 and make the "may run" cases pass without testing anything.
[[ "$auditor_hook" == *python3* ]] && ok "agents: test-auditor Bash hook reads from its frontmatter" \
  || bad "agents: test-auditor Bash hook reads from its frontmatter" "$(tail -1 "$work/auditor.log")"
for c in 'git diff --merge-base origin/main' 'git log --oneline -5'; do
  printf '{"tool_input":{"command":"%s"}}' "$c" | bash -c "$auditor_hook" 2>/dev/null && ok "agents: test-auditor may run '$c'" || bad "agents: test-auditor may run '$c'"
done
for c in 'git diff | sh' 'git diff; touch x' 'git diff\ntouch x' 'git diff --output=x' 'git push' 'touch x'; do
  printf '{"tool_input":{"command":"%s"}}' "$c" | bash -c "$auditor_hook" 2>/dev/null; got=$?
  [[ "$got" == 2 ]] && ok "agents: test-auditor may not run '$c'" || bad "agents: test-auditor may not run '$c'" "exit $got"
done
for wf in pr-checks.yml pr-review.yml pr-tests-changed.yml pr-issue-link.yml; do
  cmp -s "$root/templates/workflows/$wf" "$root/dotgithub/org/workflow-templates/$wf" && ok "templates: $wf in sync" || bad "templates: $wf in sync"
done
for t in dotgithub/org/pull_request_template.md dotgithub/personal/pull_request_template.md; do
  cmp -s "$root/templates/pull_request_template.md" "$root/$t" && ok "templates: $t in sync" || bad "templates: $t in sync"
done
# Callers run these workflows with their own secrets, so an action tag moved upstream would run in every caller.
unpinned="$(cd "$root" && grep -nE '^[[:space:]]*(-[[:space:]]+)?uses:' .github/workflows/*.yml \
  | grep -vE 'uses:[[:space:]]+(\./|Equilux-Group-LLC/engineering-playbook/)' \
  | grep -vE '@[0-9a-f]{40}([[:space:]]|$)' || true)"
[[ -z "$unpinned" ]] && ok "workflows: third-party actions pinned to commit SHAs" \
  || bad "workflows: third-party actions pinned to commit SHAs" "pin to a full SHA with '# vX.Y.Z': ${unpinned//$'\n'/; }"
# A bump must reach every copy of an action: v1.13.2 moved verify.yml to mise-action 5.8.0 and left two workflows behind.
split="$(cd "$root" && grep -rhoE 'uses:[[:space:]]+[^./[:space:]][^@[:space:]]*@[0-9a-f]{40}' .github/workflows templates dotgithub \
  | awk '{print $2}' | sort -u | cut -d@ -f1 | uniq -d | tr '\n' ' ')"
[[ -z "$split" ]] && ok "workflows: each action is pinned to one SHA everywhere" \
  || bad "workflows: each action is pinned to one SHA everywhere" "more than one SHA: $split(git grep it and move every use together)"
# Without it, action pins here go stale in silence and every caller runs them (mise-action sat at 2.4.4 until 5.x).
grep -qE '^[[:space:]]*- package-ecosystem: github-actions$' "$root/.github/dependabot.yml" 2>/dev/null \
  && ok "dependabot: watches this repo's actions" || bad "dependabot: watches this repo's actions" ".github/dependabot.yml is missing the github-actions entry"
missing="$(grep -o '"[^"]*"' <(awk 'n >= 2; /^---$/ { n++ }' "$root/skills/dependency-remediation/SKILL.md") | tr -d '"' | while IFS= read -r h; do sed -E 's/^#+ ([0-9]+\. )?//' "$root/playbook/dependency-remediation.md" | grep -xF "$h" >/dev/null || echo "$h"; done)"
[[ -f "$root/skills/dependency-remediation/SKILL.md" && -z "$missing" ]] && ok "skill: dependency-remediation names real runbook sections" \
  || bad "skill: dependency-remediation names real runbook sections" "not in the runbook: ${missing:-SKILL.md missing}"
cmp -s "$root/playbook/testing-harness-playbook.md" "$root/skills/testing-harness/references/testing-harness-playbook.md" \
  && ok "skill: playbook copy matches canonical" || bad "skill: playbook copy matches canonical" "copy playbook/testing-harness-playbook.md to skills/testing-harness/references/"

# Every profile carries the sections profiles/README.md requires, in order, so profiles compare side by side.
sections=("1. Scope" "2. Layer map" "3. Command map" "4. Gates" "5. Coverage floors" "6. Invariant defaults" \
          "7. Rubric additions" "8. Seed defects" "9. Agent tooling" "10. Local setup" "11. Superseded guidance")
for prof in "$root"/profiles/*.md; do
  [[ "$(basename "$prof")" == README.md ]] && continue
  got="$(grep -E '^## [0-9]+\. ' "$prof" | sed 's/^## //')"; want="$(printf '%s\n' "${sections[@]}")"
  [[ "$got" == "$want" ]] && ok "profiles: $(basename "$prof") has the required sections" \
    || bad "profiles: $(basename "$prof") has the required sections" "got: ${got//$'\n'/; }"
  grep -q '`verify:fast`' "$prof" && grep -Eq '^\| `verify` \|.*\*\*< [0-9]+ min' "$prof" \
    && ok "profiles: $(basename "$prof") sets verify:fast and a verify budget" || bad "profiles: $(basename "$prof") sets verify:fast and a verify budget"
done
for prof in web ios; do [[ -f "$root/profiles/$prof.md" ]] && ok "profiles: $prof.md exists" || bad "profiles: $prof.md exists"; done
# ai-review.yml's `profile` input reads profiles/<p>/review-rubric.md; the seeded-defect test is the review's acceptance check.
for prof in web ios; do
  for doc in review-rubric.md seeded-defect-test.md; do
    [[ -s "$root/profiles/$prof/$doc" ]] && grep -q "($prof/$doc)" "$root/profiles/$prof.md" \
      && ok "profiles: $prof/$doc exists and $prof.md links it" || bad "profiles: $prof/$doc exists and $prof.md links it"
  done
done
for res in "$root"/profiles/*/seeded-defect-test.md; do
  d="$(dirname "$res")"; missing=""
  for rec in $(grep -oE '\(results/[^)]+\.md\)' "$res" | tr -d '()'); do [[ -f "$d/$rec" ]] || missing+=" $rec"; done
  [[ -z "$missing" ]] && ok "profiles: $(basename "$d") seeded-defect results exist" || bad "profiles: $(basename "$d") seeded-defect results exist" "missing:$missing"
done
[[ -n "$(ls "$root"/profiles/web/results/*.md 2>/dev/null)" ]] && ok "profiles: web has a recorded seeded-defect result" || bad "profiles: web has a recorded seeded-defect result"

# README.md repeats the first diagram of docs/stack.md; the two must not drift apart.
first_diagram() { awk '/^```mermaid$/{on=1} on{print} on&&/^```$/{exit}' "$1"; }
[[ -n "$(first_diagram "$root/docs/stack.md")" && "$(first_diagram "$root/README.md")" == "$(first_diagram "$root/docs/stack.md")" ]] \
  && ok "stack: README.md shows the same request diagram as docs/stack.md" \
  || bad "stack: README.md shows the same request diagram as docs/stack.md" "copy the first diagram of docs/stack.md to README.md"

# ---- review-rubric.sh ----
rr() { bash "$root/scripts/review-rubric.sh" "$root" "$1"; }
out="$(rr base 2>&1)"; st=$?
[[ $st == 0 && -z "$out" ]] && ok "review-rubric: base prints nothing" || bad "review-rubric: base prints nothing" "exit $st: $out"
for prof in web ios; do
  out="$(rr "$prof" 2>&1)"
  [[ "$out" == "$(cat "$root/profiles/$prof/review-rubric.md")" ]] && ok "review-rubric: $prof prints its rubric" || bad "review-rubric: $prof prints its rubric" "${out:0:200}"
done
expect_status "review-rubric: unknown profile fails" 1 rr android
expect_status "review-rubric: empty profile fails" 1 rr ''
for p in ../web web/../ios /etc 'web ios' Web; do
  expect_status "review-rubric: rejects '$p'" 1 rr "$p"
done
# A rubric file that exists outside profiles/ must still be refused, not just a missing one.
ftk2="$work/rubric-toolkit"; mkdir -p "$ftk2/profiles" "$ftk2/outside"; echo leaked > "$ftk2/outside/review-rubric.md"
expect_status "review-rubric: refuses an existing file outside profiles/" 1 bash "$root/scripts/review-rubric.sh" "$ftk2" ../outside

# ---- verify-skip.sh ----
# vs <files> [VAR=value...]: prints the decision for a newline-separated list of changed files.
docs_default='^(docs/|.*\.md$)'
vs() { local files="$1"; shift
  printf '%s' "$files" | env EVENT_NAME=pull_request IS_DRAFT=false SKIP_DRAFTS=false DOCS_PATTERN="$docs_default" \
    DOCS_EXCLUDE_PATTERN= "$@" bash "$root/scripts/verify-skip.sh" 2>&1; }
decides() { # decides <name> <want skip=...> <files> [VAR=value...]
  local name="$1" want="$2" files="$3"; shift 3
  local out; out="$(vs "$files" "$@")"
  if [[ "$(head -1 <<<"$out")" == "$want" && "$(sed -n 2p <<<"$out")" == reason=?* ]]; then ok "verify-skip: $name"
  else bad "verify-skip: $name" "$out"; fi; }
decides "docs-only PR skips" skip=true $'docs/decisions/0027.md\nREADME.md\ndocs/images/a.png'
decides "nested markdown counts as docs" skip=true 'Packages/Identity/README.md'
decides "one source file runs verify" skip=false $'docs/a.md\nApp/Sources/App.swift'
decides "a workflow change runs verify" skip=false '.github/workflows/pr-checks.yml'
decides "excluded docs path runs verify" skip=false $'docs/a.md\ndocs/recipes/replace-the-sample-feature.md' DOCS_EXCLUDE_PATTERN='^docs/recipes/'
decides "exclude that matches nothing still skips" skip=true 'docs/a.md' DOCS_EXCLUDE_PATTERN='^docs/recipes/'
decides "empty docs-pattern never skips" skip=false 'docs/a.md' DOCS_PATTERN=
decides "empty file list runs verify" skip=false ''
decides "push to main runs verify" skip=false 'docs/a.md' EVENT_NAME=push
decides "workflow_dispatch runs verify" skip=false 'docs/a.md' EVENT_NAME=workflow_dispatch
decides "draft skips with skip-drafts" skip=true 'App/Sources/App.swift' IS_DRAFT=true SKIP_DRAFTS=true
decides "draft runs verify without skip-drafts" skip=false 'App/Sources/App.swift' IS_DRAFT=true
decides "ready PR runs verify with skip-drafts" skip=false 'App/Sources/App.swift' SKIP_DRAFTS=true
out="$(vs 'docs/a.md' IS_DRAFT=true SKIP_DRAFTS=true)"
[[ "$out" == *"reason=draft"* ]] && ok "verify-skip: draft reason says draft" || bad "verify-skip: draft reason says draft" "$out"
out="$(vs $'docs/a.md\nApp/Sources/App.swift')"
[[ "$out" == *"App/Sources/App.swift"* ]] && ok "verify-skip: reason names the first non-docs path" || bad "verify-skip: reason names the first non-docs path" "$out"
# A bad regex must fail loudly, never read as "nothing matched" and skip.
expect_status "verify-skip: invalid docs-pattern fails" 2 vs 'docs/a.md' DOCS_PATTERN='(docs'
expect_status "verify-skip: invalid exclude pattern fails" 2 vs 'docs/a.md' DOCS_EXCLUDE_PATTERN='[x'

# ---- verify-scope.sh (issue #31: path-filtered jobs) ----
# vscope <files> [VAR=value...]: prints "scope|skip" for a newline-separated list of changed files.
swift_default='^(App|Packages|Tests|Extensions|Config|Tokens)/|\.xcodeproj/|\.(swift|xctestplan|xcconfig|entitlements|xcstrings)$|^project\.yml$'
vscope_raw() { local files="$1"; shift
  printf '%s' "$files" | env EVENT_NAME=pull_request IS_DRAFT=false SKIP_DRAFTS=false DOCS_PATTERN="$docs_default" \
    DOCS_EXCLUDE_PATTERN= EDGE_PATH=Edge SWIFT_PATTERN="$swift_default" "$@" bash "$root/scripts/verify-scope.sh" 2>&1; }
scopes() { # scopes <name> <want scope> <files> [VAR=value...]
  local name="$1" want="$2" files="$3"; shift 3
  local out; out="$(vscope_raw "$files" "$@")"
  if [[ "$(grep '^scope=' <<<"$out")" == "scope=$want" && "$out" == *$'\n'reason=?* ]]; then ok "verify-scope: $name"
  else bad "verify-scope: $name" "want scope=$want: $out"; fi; }
scopes "Edge-only change is edge" edge $'Edge/src/index.ts\nEdge/package.json\nEdge/pnpm-lock.yaml'
scopes "Edge plus docs is still edge" edge $'Edge/src/index.ts\ndocs/ci.md\nREADME.md'
scopes "Swift-only change is swift" swift $'App/Sources/App.swift\nPackages/Identity/Sources/X.swift'
scopes "Swift project file is swift" swift 'MainApp.xcodeproj/project.pbxproj'
scopes "Swift plus docs is still swift" swift $'App/Sources/App.swift\ndocs/a.md'
scopes "Edge plus Swift is full" full $'Edge/src/index.ts\nApp/Sources/App.swift'
scopes "unknown path is full" full 'scripts/verify'
scopes "Edge plus an unknown path is full" full $'Edge/src/index.ts\nscripts/verify'
scopes "Swift plus an unknown path is full" full $'App/Sources/App.swift\nlefthook.yml'
scopes "workflow change is full" full '.github/workflows/pr-checks.yml'
scopes "root package.json is full" full 'package.json'
scopes "docs the verify reads (excluded) are full" full $'Edge/src/a.ts\ndocs/recipes/x.md' DOCS_EXCLUDE_PATTERN='^docs/recipes/'
scopes "docs-only change is skip" skip $'docs/a.md\nREADME.md'
scopes "empty file list is full" full ''
scopes "push to main is full" full 'Edge/src/index.ts' EVENT_NAME=push
scopes "workflow_dispatch is full" full 'Edge/src/index.ts' EVENT_NAME=workflow_dispatch
scopes "draft with skip-drafts is skip" skip 'App/Sources/App.swift' IS_DRAFT=true SKIP_DRAFTS=true
scopes "draft without skip-drafts classifies by path" edge 'Edge/src/index.ts' IS_DRAFT=true
scopes "lookalike directory Edge-tools is full" full 'Edge-tools/run.ts'
scopes "lookalike file EdgeFoo is full" full 'EdgeFoo.ts'
scopes "lowercase edge/ is full (paths are case-sensitive)" full 'edge/src/index.ts'
scopes "EDGE_PATH with trailing slash works" edge 'Edge/src/index.ts' EDGE_PATH=Edge/
scopes "repo without an Edge directory (EDGE_PATH empty): Edge path is full" full 'Edge/src/index.ts' EDGE_PATH=
scopes "repo without Swift (SWIFT_PATTERN empty): app source is full" full 'src/app.ts' SWIFT_PATTERN=
scopes "repo without Swift: Swift-looking path is full" full 'App/Sources/App.swift' SWIFT_PATTERN=
scopes "repo without Swift: Edge-only is still edge" edge 'Edge/src/index.ts' SWIFT_PATTERN=
scopes "custom EDGE_PATH worker/ is edge" edge 'worker/src/a.ts' EDGE_PATH=worker
out="$(vscope_raw 'docs/a.md')"
[[ "$(grep '^skip=' <<<"$out")" == skip=true ]] && ok "verify-scope: docs-only keeps skip=true for the verify job" || bad "verify-scope: docs-only keeps skip=true for the verify job" "$out"
out="$(vscope_raw 'Edge/src/a.ts')"
[[ "$(grep '^skip=' <<<"$out")" == skip=false ]] && ok "verify-scope: edge scope has skip=false" || bad "verify-scope: edge scope has skip=false" "$out"
out="$(vscope_raw $'Edge/src/a.ts\nscripts/verify')"
[[ "$out" == *"scripts/verify"* ]] && ok "verify-scope: full reason names the path that forced it" || bad "verify-scope: full reason names the path that forced it" "$out"
expect_status "verify-scope: invalid swift-pattern fails" 2 vscope_raw 'App/a.swift' SWIFT_PATTERN='(App'
expect_status "verify-scope: invalid docs-pattern fails" 2 vscope_raw 'docs/a.md' DOCS_PATTERN='(docs'

# ---- pr-checks-gate.sh ----
gate() { bash "$root/scripts/pr-checks-gate.sh" "$@"; }  # <scope> <changes> <verify> <edge>
expect_status "pr-checks-gate: full, verify success" 0 gate full success success skipped
expect_status "pr-checks-gate: swift, verify success" 0 gate swift success success skipped
expect_status "pr-checks-gate: skip (docs), verify success" 0 gate skip success success skipped
expect_status "pr-checks-gate: edge, edge success, verify skipped" 0 gate edge success skipped success
expect_status "pr-checks-gate: full, verify failure" 1 gate full success failure skipped
expect_status "pr-checks-gate: edge, edge failure" 1 gate edge success skipped failure
expect_status "pr-checks-gate: edge, edge skipped is not success" 1 gate edge success skipped skipped
expect_status "pr-checks-gate: full, verify skipped is not success" 1 gate full success skipped skipped
expect_status "pr-checks-gate: full, verify cancelled" 1 gate full success cancelled skipped
expect_status "pr-checks-gate: edge, edge cancelled" 1 gate edge success skipped cancelled
expect_status "pr-checks-gate: skipped-by-filter edge job may not hide a verify failure" 1 gate full success failure success
expect_status "pr-checks-gate: edge scope, stray verify failure fails" 1 gate edge success failure success
expect_status "pr-checks-gate: changes failed, scope empty: full verify required" 0 gate "" failure success skipped
expect_status "pr-checks-gate: changes failed, verify failed" 1 gate "" failure failure skipped
expect_status "pr-checks-gate: unknown scope means full" 1 gate bogus success skipped success
expect_status "pr-checks-gate: unknown scope, verify success" 0 gate bogus success success skipped
expect_status "pr-checks-gate: missing arguments fail" 1 gate full

# ---- edge-checks.sh ----
ec() { bash "$root/scripts/edge-checks.sh" --plan "$@"; }
p="$work/edge-pnpm"; mkdir -p "$p"; echo '{"scripts":{"typecheck":"x","test":"x","test:floor":"x"}}' > "$p/package.json"; : > "$p/pnpm-lock.yaml"
out="$(ec "$p" 2>&1)"
[[ "$out" == *"pnpm install --frozen-lockfile"* && "$out" == *"pnpm run typecheck"* && "$out" == *"pnpm run test"* && "$out" == *"pnpm audit"* && "$out" == *"pnpm run test:floor"* ]] \
  && ok "edge-checks: pnpm plan has install, typecheck, test, audit, floor" || bad "edge-checks: pnpm plan has install, typecheck, test, audit, floor" "$out"
p="$work/edge-npm"; mkdir -p "$p"; echo '{"scripts":{"typecheck":"x","test":"x"}}' > "$p/package.json"; : > "$p/package-lock.json"
out="$(ec "$p" 2>&1)"
[[ "$out" == *"npm ci"* && "$out" == *"npm audit"* && "$out" != *"plan: (${p}) npm run test:floor"* && "$out" == *"floor"*"skipped"* ]] \
  && ok "edge-checks: npm plan, floor skipped loudly when the script is absent" || bad "edge-checks: npm plan, floor skipped loudly when the script is absent" "$out"
p="$work/edge-notypecheck"; mkdir -p "$p"; echo '{"scripts":{"test":"x"}}' > "$p/package.json"
expect_status "edge-checks: missing typecheck script fails" 2 ec "$p"
p="$work/edge-notest"; mkdir -p "$p"; echo '{"scripts":{"typecheck":"x"}}' > "$p/package.json"
expect_status "edge-checks: missing test script fails" 2 ec "$p"
expect_status "edge-checks: missing directory fails" 2 ec "$work/does-not-exist"

# ---- review and verify workflows ----
air="$root/.github/workflows/ai-review.yml"
# ios-app-template#26: in the Claude step `gh` holds the Claude App's token, which this workflow's `permissions:` do
# not affect, so `gh pr checks` is denied. The action's github_ci tools use the job's own token. `github_token` would
# replace the App token and skip the check that the caller matches the default branch, so it must stay unset.
air_ci='import re, sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["review"]["steps"]
w = next(s for s in steps if s.get("name") == "Claude review")["with"]
allowed = re.search(r"--allowedTools \"([^\"]*)\"", w["claude_args"]).group(1).split(",")
want = ["mcp__github_inline_comment__create_inline_comment", "mcp__github_ci__get_ci_status",
        "mcp__github_ci__get_workflow_run_details", "Bash(gh pr comment:*)", "Bash(gh pr diff:*)",
        "Bash(gh pr view:*)", "Read", "Grep", "Glob"]
assert sorted(allowed) == sorted(want), "allowed tools: %s" % allowed
assert w.get("track_progress") is True, "track_progress loads the github_ci tools"
extra = {"github_token", "additional_permissions", "allowed_non_write_users"} & set(w)
assert not extra, "inputs that change the token or who may run: %s" % extra
p = " ".join(w["prompt"].split())
assert "gh pr checks" not in p, "prompt names gh pr checks, which is denied"
for text in ("mcp__github_ci__get_ci_status", "mcp__github_ci__get_workflow_run_details",
             "do not run tests, builds or linters yourself", "THIS RUN: ${{ github.run_id }}"):
    assert text in p, "prompt lacks: %s" % text'
python3 -c "$air_ci" "$air" 2>"$work/airci.log" \
  && ok "ai-review: reviewer reads CI with the job-token tools, nothing wider" || bad "ai-review: reviewer reads CI with the job-token tools, nothing wider" "$(tail -1 "$work/airci.log")"
# A running check is not a defect: it gets its own verdict. Failed or unreadable CI must still be NOT READY.
air_verdict='import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["review"]["steps"]
p = " ".join(next(s for s in steps if s.get("name") == "Claude review")["with"]["prompt"].split())
at = [p.find(v) for v in ("- NOT READY:", "- READY ONCE CI PASSES:", "- READY:")]
assert -1 not in at and at == sorted(at), "verdicts missing or out of order: %s" % at
not_ready, pending, ready = p[at[0]:at[1]], p[at[1]:at[2]], p[at[2]:]
assert "BLOCKER" in not_ready and "failed" in not_ready and "could not be read" in not_ready, not_ready
assert "running" in pending and "name" in pending, pending
assert "every other check passed" in ready, "READY must leave this review out: %s" % ready
# The review is always in progress while it reads CI, so counting itself would make READY impossible.
assert "Ignore THIS RUN and other runs with its name" in p, "prompt must exclude this review from the checks"
assert "apart from this review" in pending, "pending must leave this review out: %s" % pending'
python3 -c "$air_verdict" "$air" 2>"$work/verdict.log" \
  && ok "ai-review: running CI has its own verdict, the review leaves itself out, unreadable CI is NOT READY" || bad "ai-review: running CI has its own verdict, the review leaves itself out, unreadable CI is NOT READY" "$(tail -1 "$work/verdict.log")"
! grep -rq 'gh pr checks' "$root"/profiles/*/review-rubric.md \
  && ok "profiles: no rubric sends the reviewer to gh pr checks" || bad "profiles: no rubric sends the reviewer to gh pr checks"
grep -q 'identical copy of that file is on the default branch' "$air" \
  && ok "ai-review: no-review error explains the default-branch rule" || bad "ai-review: no-review error explains the default-branch rule"
grep -q 'scripts/review-rubric.sh .harness-toolkit "$PROFILE"' "$air" && grep -q 'steps.rubric.outputs.text' "$air" \
  && ok "ai-review: profile rubric is loaded and appended" || bad "ai-review: profile rubric is loaded and appended"
# Issue #53: the action refuses bot actors unless listed. Only the template sync App may be; "*" would let any App in.
air_bots='import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["review"]["steps"]
got = next(s for s in steps if s.get("name") == "Claude review")["with"].get("allowed_bots")
assert got == "equilux-template-sync[bot]", got'
python3 -c "$air_bots" "$air" 2>"$work/bots.log" \
  && ok "ai-review: the template sync App is the only bot allowed" || bad "ai-review: the template sync App is the only bot allowed" "$(tail -1 "$work/bots.log")"
# The github_ci tools load only with actions read. A called workflow gets only what both it and its caller
# grant, so ai-review.yml and the caller template must both grant them, and nothing beyond these writes.
review_perms='import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
ci = {"checks": "read", "statuses": "read", "actions": "read"}
job = {"contents": "read", "pull-requests": "write", "id-token": "write", **ci}
assert wf["jobs"]["review"]["permissions"] == job, wf["jobs"]["review"]["permissions"]
if sys.argv[2] == "callee":
    assert wf["permissions"] == {"contents": "read", **ci}, wf["permissions"]'
python3 -c "$review_perms" "$air" callee 2>"$work/perms.log" \
  && ok "ai-review: review job can read CI state, no extra writes" || bad "ai-review: review job can read CI state, no extra writes" "$(tail -1 "$work/perms.log")"
python3 -c "$review_perms" "$root/templates/workflows/pr-review.yml" caller 2>"$work/perms.log" \
  && ok "templates: pr-review.yml grants the review its CI reads" || bad "templates: pr-review.yml grants the review its CI reads" "$(tail -1 "$work/perms.log")"
# Issue #62: a person's push to a Dependabot branch is reviewed; Dependabot's own runs have no secrets and are not.
review_if='import sys, yaml
text = open(sys.argv[1]).read()
cond = " ".join(yaml.safe_load(text)["jobs"]["review"]["if"].split())
assert cond == ("github.event.pull_request.draft == false && github.event.pull_request.head.repo.full_name == github.repository && "
  "(github.event.pull_request.user.login != \x27dependabot[bot]\x27 || !endsWith(github.actor, \x27[bot]\x27))"), cond
assert "Dependabot and fork PRs have no access to secrets; they are reviewed once marked ready" not in text, "comment does not match the condition"
assert "Reviewing update pull requests" in text, "comment must say who reviews the rest"'
python3 -c "$review_if" "$root/templates/workflows/pr-review.yml" 2>"$work/rif.log" \
  && ok "templates: pr-review.yml reviews a person's commits on a Dependabot branch, and says who reviews the rest" \
  || bad "templates: pr-review.yml reviews a person's commits on a Dependabot branch, and says who reviews the rest" "$(tail -1 "$work/rif.log")"
vw="$root/.github/workflows/verify.yml"
grep -q "inputs.runs-on) }}" "$vw" && grep -q "default: '\"ubuntu-latest\"'" "$vw" \
  && ok "verify: runs-on input defaults to ubuntu-latest via fromJSON" || bad "verify: runs-on input defaults to ubuntu-latest via fromJSON"
# Issue #18: skipping must keep the required check reporting, never skip on an error, and gate every expensive step.
verify_skip='import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
on = wf[True]["workflow_call"]["inputs"]
assert on["docs-pattern"]["default"] == r"^(docs/|.*\.md$)", on["docs-pattern"]
assert on["docs-exclude-pattern"]["default"] == "", on["docs-exclude-pattern"]
assert on["skip-drafts"] == {**on["skip-drafts"], "type": "boolean", "default": False}, on["skip-drafts"]
ch, v = wf["jobs"]["changes"], wf["jobs"]["verify"]
assert ch["runs-on"] == "ubuntu-latest" and set(ch["outputs"]) == {"skip", "reason", "scope"}, ch
assert any("verify-scope.sh" in s.get("run", "") for s in ch["steps"]), "changes job must call verify-scope.sh"
assert v["needs"] == "changes" and v["if"] == "${{ !cancelled() && needs.changes.outputs.scope != \x27edge\x27 }}", (v["needs"], v["if"])
assert v["env"]["SKIP"] == "${{ needs.changes.outputs.skip }}", v["env"]
assert "\"ubuntu-latest\"" in v["runs-on"] and "inputs.runs-on" in v["runs-on"], v["runs-on"]
first, rest = v["steps"][0], v["steps"][1:]
assert first["if"] == "env.SKIP == \x27true\x27", first
ungated = [s.get("name", s.get("uses")) for s in rest if not s.get("if", "").startswith("env.SKIP != \x27true\x27")]
assert not ungated, "steps that ignore SKIP: %s" % ungated'
python3 -c "$verify_skip" "$vw" 2>"$work/vskip.log" \
  && ok "verify: skip path reports success, fails safe and gates every step" || bad "verify: skip path reports success, fails safe and gates every step" "$(tail -1 "$work/vskip.log")"
# setup-node 5+ caches npm by itself when the root package.json names npm, and fails without a root lockfile. The lockfile
# may be absent or under edge-path, so only the `cache` input may turn caching on.
node_cache='import sys, yaml
jobs = yaml.safe_load(open(sys.argv[1]))["jobs"]
found = [(j, s) for j in jobs for s in jobs[j]["steps"] if s.get("uses", "").startswith("actions/setup-node@")]
assert {j for j, _ in found} == {"verify", "edge"}, [j for j, _ in found]
on = [j for j, s in found if s["with"].get("package-manager-cache") is not False]
assert not on, "setup-node may cache by itself in: %s" % on'
python3 -c "$node_cache" "$vw" 2>"$work/nodecache.log" \
  && ok "verify: setup-node never turns on npm caching by itself" || bad "verify: setup-node never turns on npm caching by itself" "$(tail -1 "$work/nodecache.log")"
# Issue #31: path-filtered jobs behind one aggregate check that can never be left out of a run.
verify_scopes='import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
jobs = wf["jobs"]
assert set(jobs) == {"changes", "verify", "edge", "pr-checks"}, set(jobs)
e, g = jobs["edge"], jobs["pr-checks"]
assert e["runs-on"] == "ubuntu-latest" and "scope == \x27edge\x27" in e["if"], e
assert e["needs"] == "changes", e["needs"]
assert g["name"] == "PR Checks", g["name"]
assert g["if"] == "${{ always() }}", "PR Checks must always run: %r" % g["if"]
assert set(g["needs"]) == {"changes", "verify", "edge"}, g["needs"]
assert g["runs-on"] == "ubuntu-latest", g["runs-on"]
assert wf["concurrency"]["cancel-in-progress"] and "pull_request.number" in wf["concurrency"]["group"], wf["concurrency"]
assert not wf["concurrency"]["group"].startswith("pr-checks-"), "must not share the caller group"
inp = wf[True]["workflow_call"]["inputs"]
assert inp["edge-path"]["default"] == "Edge" and inp["swift-pattern"]["default"], inp
steps = " ".join(s.get("run", "") for s in g["steps"])
assert "pr-checks-gate.sh" in steps and "needs.verify.result" in str(g["steps"]) and "needs.edge.result" in str(g["steps"]), g["steps"]'
python3 -c "$verify_scopes" "$vw" 2>"$work/vscopes.log" \
  && ok "verify: path-filtered jobs feed one always-running PR Checks aggregate" || bad "verify: path-filtered jobs feed one always-running PR Checks aggregate" "$(tail -1 "$work/vscopes.log")"
# The swift-pattern default must agree with the one these tests use, or the workflow default is untested.
grep -qF "$swift_default" "$vw" && ok "verify: swift-pattern default matches the tested pattern" || bad "verify: swift-pattern default matches the tested pattern"
for wf in "$root"/templates/workflows/*.yml "$root"/dotgithub/org/workflow-templates/*.yml; do
  ! grep -qE '^[[:space:]]*paths(-ignore)?:' "$wf" && ok "templates: $(basename "$wf") has no path filter on its trigger" \
    || bad "templates: $(basename "$wf") has no path filter on its trigger" "a filtered required check never reports"
done
grep -qE '^    #   profile: ' "$root/templates/workflows/pr-review.yml" \
  && ok "templates: pr-review.yml shows the profile input" || bad "templates: pr-review.yml shows the profile input"
vs="$root/templates/claude/skills/verify/SKILL.md"
[[ "$(sed -n 2p "$vs")" == "name: verify" ]] && grep -q 'run-contract.sh verify:fast' "$vs" \
  && ok "templates: verify skill names itself and runs verify:fast" || bad "templates: verify skill names itself and runs verify:fast"

# ---- sync-dotgithub.sh (against local bare repos) ----
git init -q --bare "$work/org.git"; git init -q --bare "$work/personal.git"
seed="$work/seed"; git clone -q "$work/personal.git" "$seed" 2>/dev/null
(cd "$seed" && git checkout -q -B main && echo stale > stale.txt && git add -A && git -c user.email=t@example.com -c user.name=T commit -qm seed && git push -q origin main)
# shellcheck disable=SC2120  # called with --dry-run through expect_status
run_sync() { env DOTGITHUB_ORG_URL="$work/org.git" DOTGITHUB_PERSONAL_URL="$work/personal.git" bash "$root/scripts/sync-dotgithub.sh" "$@"; }
expect_status "sync-dotgithub: dry run" 0 run_sync --dry-run
[[ -z "$(git --git-dir="$work/org.git" rev-parse -q --verify refs/heads/main)" ]] && ok "sync-dotgithub: dry run pushes nothing" || bad "sync-dotgithub: dry run pushes nothing"
expect_status "sync-dotgithub: first sync (empty and existing repos)" 0 run_sync
git --git-dir="$work/org.git" show main:workflow-templates/pr-checks.properties.json >/dev/null 2>&1 && git --git-dir="$work/org.git" show main:workflow-templates/pr-issue-link.properties.json >/dev/null 2>&1 && git --git-dir="$work/org.git" show main:workflow-templates/pr-review.yml >/dev/null 2>&1 && ok "sync-dotgithub: org repo has workflow templates" || bad "sync-dotgithub: org repo has workflow templates"
! git --git-dir="$work/personal.git" show main:stale.txt >/dev/null 2>&1 && git --git-dir="$work/personal.git" show main:README.md >/dev/null 2>&1 && ok "sync-dotgithub: personal repo mirrors source" || bad "sync-dotgithub: personal repo mirrors source"
before="$(git --git-dir="$work/org.git" rev-parse main)"
out="$(run_sync 2>&1)"
[[ "$(git --git-dir="$work/org.git" rev-parse main)" == "$before" && "$out" == *"already up to date"* ]] && ok "sync-dotgithub: second sync is a no-op" || bad "sync-dotgithub: second sync is a no-op" "$out"

# ---- check-downstream-repos.sh (issue #28 B2: the list the template's sync workflow reads) ----
dr() { bash "$root/scripts/check-downstream-repos.sh" "$@"; }
expect_status "downstream-repos: the real docs/downstream-repos.yml is valid" 0 dr "$root/docs/downstream-repos.yml"
drgood=$'template: Equilux-Group-LLC/ios-app-template\nrepos:\n  - repo: Org/app-one\n    default_branch: main\n  - repo: Org/app-two\n    default_branch: develop\n'
printf '%s' "$drgood" > "$work/dr-good.yml"
expect_status "downstream-repos: a well-formed fixture passes" 0 dr "$work/dr-good.yml"
drbad() { # drbad <name> <file content>
  printf '%s' "$2" > "$work/dr-bad.yml"; expect_status "downstream-repos: rejects $1" 1 dr "$work/dr-bad.yml"; }
drbad "a missing template" $'repos:\n  - repo: Org/a\n    default_branch: main\n'
drbad "a template that is not owner/name" $'template: ios-app-template\nrepos:\n  - repo: Org/a\n    default_branch: main\n'
drbad "a missing repos key" $'template: Org/tpl\n'
drbad "an empty repos list" $'template: Org/tpl\nrepos:\n'
drbad "a repo that is not owner/name" $'template: Org/tpl\nrepos:\n  - repo: justaname\n    default_branch: main\n'
drbad "an entry without default_branch" $'template: Org/tpl\nrepos:\n  - repo: Org/a\n'
drbad "a default_branch with no repo" $'template: Org/tpl\nrepos:\n  - default_branch: main\n'
drbad "an unknown key" $'template: Org/tpl\nrepos:\n  - repo: Org/a\n    default_branch: main\n    extra: 1\n'
drbad "a duplicate repo" $'template: Org/tpl\nrepos:\n  - repo: Org/a\n    default_branch: main\n  - repo: Org/a\n    default_branch: main\n'
drbad "the template listed as a downstream repo" $'template: Org/tpl\nrepos:\n  - repo: Org/tpl\n    default_branch: main\n'
drbad "a tab character" $'template: Org/tpl\nrepos:\n\t- repo: Org/a\n    default_branch: main\n'
drbad "a branch with whitespace" $'template: Org/tpl\nrepos:\n  - repo: Org/a\n    default_branch: my branch\n'
expect_status "downstream-repos: a missing file fails" 1 dr "$work/no-such-file.yml"

# ---- coverage-gates.sh (local verify runs CI's coverage gates) ----
# An app repo with an origin whose main holds one source line; the branch adds lines 2-3.
cgo="$work/cg-origin.git"; cg="$work/cg"; new_repo "$cg"
mkdir -p "$cg/src" "$cg/.github/workflows"
printf 'a\n' > "$cg/src/a.js"
printf '    with:\n      coverage-report: lcov.info   # written by verify\n      changed-line-coverage: 80\n' > "$cg/.github/workflows/pr-checks.yml"
git -C "$cg" add -A; git -C "$cg" commit -qm base; git -C "$cg" branch -qM main
git clone -q --bare "$cg" "$cgo"; git -C "$cg" remote add origin "$cgo"; git -C "$cg" fetch -q origin
git -C "$cg" checkout -qb feature
printf 'a\nb\nc\n' > "$cg/src/a.js"; git -C "$cg" add -A; git -C "$cg" commit -qm feature
cglcov() { printf 'SF:src/a.js\nDA:1,1\nDA:2,%s\nDA:3,%s\nLF:3\nLH:%s\nend_of_record\n' "$1" "$2" "$3" > "$cg/lcov.info"; }
cgates() { (cd "$cg" && bash "$root/scripts/coverage-gates.sh" "$@"); }
cglcov 0 0 1
expect_status "coverage-gates: untested changed lines fail" 1 cgates
out="$(cgates 2>&1)"; [[ "$out" == *"changed-line coverage against origin/main"* ]] \
  && ok "coverage-gates: diffs against origin/<default>" || bad "coverage-gates: diffs against origin/<default>" "$out"
cglcov 1 1 3
expect_status "coverage-gates: fully covered diff passes" 0 cgates
cglcov 1 0 2
expect_status "coverage-gates: reads the 80% floor from pr-checks.yml (2 of 3 changed lines fails)" 1 cgates
expect_status "coverage-gates: --fail-under overrides the workflow" 0 cgates --fail-under 50
cglcov 1 0 2; echo 99 > "$cg/.coverage-baseline"
expect_status "coverage-gates: ratchet below .coverage-baseline fails" 1 cgates --fail-under 50
rm "$cg/.coverage-baseline"; rm "$cg/lcov.info"
expect_status "coverage-gates: configured report missing is an error" 2 cgates
cglcov 0 0 1
git -C "$cg" checkout -q -b docs main; mkdir -p "$cg/docs"; echo x > "$cg/docs/a.md"
git -C "$cg" add docs; git -C "$cg" commit -qm docs
out="$(cgates 2>&1)"; st=$?
[[ "$st" == 0 && "$out" == *"skipped, docs-only change"* ]] \
  && ok "coverage-gates: docs-only diff is skipped" || bad "coverage-gates: docs-only diff is skipped" "exit $st: $out"
git -C "$cg" checkout -q feature
out="$(cgates --base origin/nope 2>&1)"; st=$?
[[ "$st" == 0 && "$out" == *"skipped, no base ref"* ]] \
  && ok "coverage-gates: no base ref is skipped" || bad "coverage-gates: no base ref is skipped" "exit $st: $out"
mkdir -p "$cg/scripts"; cp "$root/templates/scripts/coverage-gates" "$cg/scripts/"
printf '  verify:\n    uses: Equilux-Group-LLC/engineering-playbook/.github/workflows/verify.yml@v1\n' >> "$cg/.github/workflows/pr-checks.yml"
out="$(cd "$root" && HARNESS_TOOLKIT="$root" bash "$cg/scripts/coverage-gates" 2>&1)"; st=$?
[[ "$st" == 1 && "$out" == *"FAIL"*"changed-line coverage"* ]] \
  && ok "coverage-gates: template wrapper runs the toolkit's gates in its own repo (untested lines fail)" \
  || bad "coverage-gates: template wrapper runs the toolkit's gates in its own repo (untested lines fail)" "exit $st: $out"
cglcov 1 1 3
expect_status "coverage-gates: template wrapper passes a covered diff" 0 env HARNESS_TOOLKIT="$root" bash "$cg/scripts/coverage-gates"

# ---- dependabot-merge.sh ----
# A fake gh serves three JSON fixtures; each case changes one thing in an otherwise mergeable pull request.
dm="$work/dm"; mkdir -p "$dm/bin"; dmsha=1111111111111111111111111111111111111111
cat > "$dm/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "api repos/example/app/commits/$HEAD_SHA/pulls") cat "$DM/pulls.json" ;;
  "api repos/example/app/commits/$HEAD_SHA") cat "$DM/commit.json" ;;
  "pr view 7 --repo example/app --json "*) cat "$DM/view.json" ;;
  "api repos/example/app/compare/main...$HEAD_SHA") cat "$DM/compare.json" ;;
  "api -H Accept: application/vnd.github.raw+json repos/example/app/contents/"*"-lock."*"?ref=$HEAD_SHA") cat "$DM/new.lock" ;;
  "api -H Accept: application/vnd.github.raw+json repos/example/app/contents/"*"-lock."*"?ref=3333333333333333333333333333333333333333") cat "$DM/old.lock" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$dm/bin/gh"
dm_block() { # dm_block <name[=update-type]>...   Dependabot's machine-readable list
  local d; printf '\n---\nupdated-dependencies:\n'
  for d in "$@"; do
    printf -- '- dependency-name: "%s"\n  dependency-version: 9.9.9\n  dependency-type: direct:production\n' "${d%%=*}"
    [[ "$d" == *=* ]] && printf '  update-type: version-update:semver-%s\n' "${d#*=}"
  done
  printf '...\n\nSigned-off-by: dependabot[bot] <support@github.com>'
}
dm_one() { # dm_one <name> <from> <to> [update-type]   the commit message of a single update
  printf 'Bump %s from %s to %s in /Edge\n\nBumps [%s](https://example.com/x) from %s to %s.\n' "$1" "$2" "$3" "$1" "$2" "$3"
  dm_block "$1${4:+=$4}"
}
dm_lock() { # dm_lock <name@version>...   a pnpm lockfile
  local p; printf "lockfileVersion: '9.0'\n\nimporters:\n\n  .:\n    dependencies: {}\n\npackages:\n"
  for p in "$@"; do printf "\n  '%s':\n    resolution: {integrity: sha512-AAAA==}\n" "$p"; done
  printf '\nsnapshots:\n\n  only-a-snapshot@1.0.0: {}\n'
}
dm_npm() { # dm_npm <jq filter>   an npm lockfile with one change
  jq -n '{name: "app", lockfileVersion: 3, packages: {"": {name: "app"},
    "node_modules/hono": {version: "4.1.2", resolved: "https://registry.npmjs.org/hono/-/hono-4.1.2.tgz", integrity: "sha512-AAAA=="},
    "node_modules/a/node_modules/@s/b": {version: "1.0.0", resolved: "https://registry.npmjs.org/@s/b/-/b-1.0.0.tgz", integrity: "sha512-AAAA=="}}}' | jq "$1"
}
dm_reset() {
  echo '{"merge_base_commit": {"sha": "3333333333333333333333333333333333333333"}}' > "$dm/compare.json"
  dm_lock hono@4.1.2 @s/b@1.0.0 > "$dm/old.lock"; dm_lock hono@4.1.3 @s/b@1.0.1 > "$dm/new.lock"
  jq -n --arg s "$dmsha" '[{number: 7, state: "open", draft: false, user: {login: "dependabot[bot]"}, base: {ref: "main"},
    head: {sha: $s, ref: "dependabot/npm_and_yarn/Edge/x", repo: {full_name: "example/app"}}}]' > "$dm/pulls.json"
  jq -n --arg s "$dmsha" 'def run($w; $n; $c; $t): {__typename: "CheckRun", workflowName: $w, name: $n, status: "COMPLETED",
      conclusion: $c, startedAt: "2026-01-01T00:0\($t):00Z"};
    {headRefOid: $s, mergeable: "MERGEABLE", changedFiles: 2, commits: [{oid: $s}],
     files: [{path: "Edge/package.json"}, {path: "Edge/pnpm-lock.yaml"}],
     statusCheckRollup: [run("PR Tests Changed"; "tests-changed / T"; "CANCELLED"; 1), run("PR Tests Changed"; "tests-changed / T"; "SUCCESS"; 2),
       run("PR Review"; "review"; "SKIPPED"; 1), run("PR Checks"; "secrets / S"; "SUCCESS"; 1),
       run("PR Checks"; "verify / PR Checks"; "SUCCESS"; 3)]}' > "$dm/view.json"
  dm_msg "$(dm_one hono 4.1.2 4.1.3 patch)"
}
dm_msg() { jq -n --arg m "$1" '{author: {login: "dependabot[bot]"}, committer: {login: "web-flow"}, commit: {message: $m, verification: {verified: true}}}' > "$dm/commit.json"; }
dm_set() { jq "$2" "$dm/$1.json" > "$dm/tmp" && mv "$dm/tmp" "$dm/$1.json"; } # dm_set <fixture> <jq filter>
dm_run() { env PATH="$dm/bin:$PATH" DM="$dm" REPO=example/app HEAD_SHA="$dmsha" DEFAULT_BRANCH=main COMMENT_FILE="$dm/comment.md" GITHUB_OUTPUT="$dm/out" bash "$root/scripts/dependabot-merge.sh"; }
dm_is() { # dm_is <name> <merge|leave> [text the reason must contain]; resets the fixtures afterwards
  local out st; : > "$dm/out"; out="$(dm_run 2>&1)"; st=$?
  if [[ "$st" == 0 && "$(grep '^decision=' "$dm/out")" == "decision=$2" && "$out" == *"${3:-}"* ]]; then ok "dependabot-merge: $1"
  else bad "dependabot-merge: $1" "exit $st, $(tr '\n' ' ' < "$dm/out"): $out"; fi
  dm_reset
}
dm_err() { # dm_err <name>: an error exits 1 and decides nothing
  local out st; : > "$dm/out"; out="$(dm_run 2>&1)"; st=$?
  if [[ "$st" == 1 && ! -s "$dm/out" && "$out" == *"dependabot-merge:"* ]]; then ok "dependabot-merge: $1"; else bad "dependabot-merge: $1" "exit $st: $out"; fi
  dm_reset
}
dm_up() { dm_msg "$(dm_one "$2" "$3" "$4" "${5:-}")"; dm_is "$1" "$6" "${7:-}"; } # one update: name pkg from to type want reason
dm_reset

dm_up "a patch merges, past a superseded cancelled run and a skipped review" hono 4.1.2 4.1.3 patch merge "hono 4.1.2 -> 4.1.3 (patch)"
dm_run >/dev/null; [[ "$(tail -1 "$dm/out")" == "number=7" ]] && ok "dependabot-merge: names the pull request to merge" || bad "dependabot-merge: names the pull request to merge" "$(cat "$dm/out")"
dm_up "a minor merges" hono 4.1.2 4.2.0 minor merge "(minor)"
dm_up "date-like versions compare as numbers" @cloudflare/workers-types 5.20261214.1 5.20261217.1 minor merge "(minor)"
dm_up "an indirect update without an update-type is judged by its versions" vite 8.3.4 8.4.4 "" merge "(minor)"
dm_up "a major is left" hono 4.1.2 5.0.0 major leave "(major)"
dm_up "versions outrank a declared type that is too low" hono 4.1.2 5.0.0 patch leave "(major)"
dm_up "a declared type outranks versions that look smaller" hono 4.1.2 4.1.3 major leave "declares a major"
for p in better-auth @better-auth/passkey auth jose; do
  dm_up "$p patch merges" "$p" 1.7.1 1.7.2 patch merge
  dm_up "$p minor is left" "$p" 1.7.1 1.8.0 minor leave "patch only"
done
dm_up "a package that only resembles an auth one follows the general rule" jose-extras 1.7.1 1.8.0 minor merge
dm_up "0.x patch merges" tiny 0.4.1 0.4.2 patch merge
dm_up "0.x minor counts as major" tiny 0.4.1 0.5.0 minor leave "(major)"
dm_up "0.0.x patch counts as major" tiny 0.0.1 0.0.2 patch leave "(major)"
dm_up "0.x to 1.0 is a major" tiny 0.9.0 1.0.0 major leave "(major)"
for v in 4.2 4 4.2.0-beta.1 4.2.0+build latest 4.1.2 4.1.1 "4.1.3;id"; do
  dm_up "target version '$v' cannot be classified" hono 4.1.2 "$v" patch leave
done
dm_msg "$(printf 'Bump the g group\n\nBumps the g group in /Edge with 2 updates: [a](https://example.com) and [b](https://example.com).\n\n\nUpdates `a` from 1.0.0 to 1.0.1\n- [Commits](https://example.com)\n\nUpdates `b` from 2.0.0 to 2.1.0\n'; dm_block a=patch b=minor)"; dm_is "a group of patch and minor merges" merge "b 2.0.0"
dm_msg "$(printf 'Bump the g group\n\nUpdates `a` from 1.0.0 to 1.0.1\n\nUpdates `b` from 2.0.0 to 3.0.0\n'; dm_block a=patch b=major)"; dm_is "one major leaves the whole group" leave "b 2.0.0 -> 3.0.0 (major)"
dm_msg "$(printf 'Bump the g group\n\nUpdates `a` from 1.0.0 to 1.1.0\n\nUpdates `jose` from 6.2.0 to 6.3.0\n'; dm_block a=minor jose=minor)"; dm_is "one auth minor leaves the whole group" leave "patch only"
dm_msg "$(printf 'Bump the g group\n\nUpdates `a` from 1.0.0 to 1.0.1\n'; dm_block a=patch b=major)"; dm_is "a group member without versions is left" leave "do not match"
dm_msg "$(printf 'Bump the g group\n\nUpdates `a` from 1.0.0 to 1.0.1\n\nUpdates `a` from 1.0.0 to 2.0.0 and more\n'; dm_block a=patch)"; dm_is "an unreadable update line is left" leave "do not match"
dm_msg "Bump hono from 4.1.2 to 4.1.3"; dm_is "a title alone classifies nothing" leave "do not match"
dm_msg ""; dm_is "an empty commit message is left" leave

dm_set pulls '.[0].user.login = "octocat"'; dm_is "another author is left" leave "not dependabot"
dm_set pulls '.[0].user.login = "dependabot"'; dm_is "a login like Dependabot's is left" leave "not dependabot"
dm_set commit '.author.login = "octocat"'; dm_is "a commit by someone else is left" leave "commit"
dm_set commit '.author = null'; dm_is "a commit by an unknown author is left" leave "commit"
dm_set commit '.commit.verification.verified = false'; dm_is "an unverified commit is left" leave "commit"
# Amending keeps the author and changes the committer. GitHub (web-flow) commits and signs what Dependabot writes.
dm_set commit '.committer.login = "octocat"'; dm_is "a Dependabot commit that a person amended and signed is left" leave "commit"
dm_set commit '.committer.login = "example-app[bot]"'; dm_is "a Dependabot commit that an app amended is left" leave "commit"
dm_set commit '.committer = null'; dm_is "a Dependabot commit by an unknown committer is left" leave "commit"
dm_set view '.commits += [{oid: "2"}]'; dm_is "a second commit on the branch is left" leave "one commit"
dm_set pulls '.[0].head.repo.full_name = "octocat/app"'; dm_is "a fork is left" leave "fork"
dm_set pulls '.[0].head.repo = null'; dm_is "a deleted fork is left" leave "fork"
dm_set pulls '.[0].draft = true'; dm_is "a draft is left" leave "draft"
dm_set pulls '.[0].base.ref = "release"'; dm_is "another base branch is left" leave "main"
dm_set view '.mergeable = "CONFLICTING"'; dm_is "a conflicting pull request is left" leave "conflict"
dm_set view '.files[0].path = ".github/workflows/x.yml"'; dm_is "a change under .github/ is left" leave ".github/"
dm_set view '.changedFiles = 101'; dm_is "a file list that is cut short is left" leave "file list"
dm_set pulls '.[0].head.sha = "2222222222222222222222222222222222222222"'; dm_is "a head that moved before the read is left" leave "no longer the head"
dm_set view '.headRefOid = "2222222222222222222222222222222222222222"'; dm_is "a head that moved between the reads is left" leave "no longer the head"
dm_set pulls '.[0].state = "closed"'; dm_is "a closed pull request is left" leave "no longer the head"
dm_set pulls '[]'; dm_is "a commit without a pull request is left" leave "no longer the head"
dm_set pulls '. + .'; dm_is "a commit heading two pull requests is left" leave "more than one"

dm_agg='.statusCheckRollup[-1]'
for c in FAILURE CANCELLED SKIPPED NEUTRAL TIMED_OUT ACTION_REQUIRED STALE; do
  dm_set view "$dm_agg.conclusion = \"$c\""; dm_is "aggregate check $c is left" leave "verify / PR Checks"
done
for s in QUEUED IN_PROGRESS; do
  dm_set view "$dm_agg |= (.status = \"$s\" | .conclusion = \"\")"; dm_is "aggregate check $s is left" leave "not finished"
done
dm_set view "del($dm_agg)"; dm_is "a missing aggregate check is left" leave "did not run"
dm_set view '.statusCheckRollup = null'; dm_is "no checks at all is left" leave "did not run"
dm_set view "$dm_agg.workflowName = \"\""; dm_is "an aggregate check not made by a workflow is left" leave "did not run"
dm_set view ".statusCheckRollup += [$dm_agg | .startedAt = \"2026-01-01T00:09:00Z\" | .conclusion = \"FAILURE\"]"; dm_is "a red re-run outranks an earlier green" leave "FAILURE"
dm_set view ".statusCheckRollup += [$dm_agg | .conclusion = \"FAILURE\" | .startedAt = \"2026-01-01T00:00:00Z\"]"; dm_is "a green re-run outranks an earlier red" merge
dm_set view ".statusCheckRollup += [$dm_agg | .conclusion = \"FAILURE\"]"; dm_is "red and green that started together is left" leave "FAILURE"
dm_set view ".statusCheckRollup += [$dm_agg | .status = \"QUEUED\" | .conclusion = \"\" | .startedAt = \"0001-01-01T00:00:00Z\"]"; dm_is "a queued re-run is not hidden by an earlier green" leave "not finished"
dm_set view '.statusCheckRollup[3].conclusion = "FAILURE"'; dm_is "another red check is left" leave "secrets / S"
dm_set view '.statusCheckRollup[1].conclusion = "CANCELLED"'; dm_is "another check whose latest run was cancelled is left" leave "tests-changed / T"
dm_set view '.statusCheckRollup[0] |= (.workflowName = "Other" | .conclusion = "FAILURE")'; dm_is "the same check name in another workflow does not hide a failure" leave "FAILURE"
dm_set view '.statusCheckRollup += [{__typename: "StatusContext", context: "ci/x", state: "SUCCESS"}]'; dm_is "a green commit status is fine" merge
for s in FAILURE ERROR PENDING; do
  dm_set view ".statusCheckRollup += [{__typename: \"StatusContext\", context: \"ci/x\", state: \"$s\"}]"; dm_is "commit status $s is left" leave "ci/x"
done
# Issue #62: nobody reads a pull request that merges by itself, so anything beyond new versions of known packages is left.
for f in Edge/pnpm-workspace.yaml Edge/src/index.ts Packages/X/Package.swift "Edge/a b/package.json"; do
  dm_set view ".files[0].path = \"$f\""; dm_is "a change to $f is left" leave "$f"
done
dm_set view '.files[1].path = "Edge/sub/package.json"'; dm_is "a change without a lockfile is left" leave "no lockfile"
dm_lock hono@4.1.3 @s/b@1.0.1 left-pad@1.0.0 > "$dm/new.lock"; dm_is "a new package is left" leave "adds left-pad"
dm_lock hono@4.1.3 @s/b@1.0.1 @s/c@1.0.0 > "$dm/new.lock"; dm_is "a new scoped package is left" leave "adds @s/c"
dm_lock hono@4.1.3 > "$dm/new.lock"; dm_is "a removed package is fine" merge
dm_lock hono@4.1.3 hono@3.0.0 @s/b@1.0.1 > "$dm/new.lock"; dm_is "a second version of a known package is fine" merge
dm_lock hono@4.1.3 "@s/b@https://example.com/b.tgz" > "$dm/new.lock"; dm_is "a package from outside the registry is left" leave "npm registry"
dm_lock hono@4.1.3 | sed 's|AAAA==}|AAAA==, tarball: https://example.com/h.tgz}|' > "$dm/new.lock"; dm_is "a tarball address in a pnpm lockfile is left" leave "npm registry"
dm_lock hono@4.1.3 | sed "s/'9.0'/'10.0'/" > "$dm/new.lock"; dm_is "an unknown lockfile version is left" leave "cannot be read"
echo 'nonsense' > "$dm/new.lock"; dm_is "an unreadable lockfile is left" leave "cannot be read"
: > "$dm/old.lock"; dm_is "an empty old lockfile is left" leave "cannot be read"
rm "$dm/new.lock"; dm_err "a failed lockfile read is an error, not a merge"
echo '{}' > "$dm/compare.json"; dm_err "an unknown merge base is an error, not a merge"
dm_npm_is() { # dm_npm_is <name> <filter for the new lockfile> <want> [reason]
  dm_set view '.files[1].path = "package-lock.json"'; dm_npm . > "$dm/old.lock"; dm_npm "$2" > "$dm/new.lock"; dm_is "npm: $1" "$3" "${4:-}"
}
dm_npm_is "known packages merge" '.packages["node_modules/hono"].version = "4.1.3"' merge
dm_npm_is "a new nested package is left" '.packages["node_modules/a/node_modules/@s/c"] = .packages["node_modules/hono"]' leave "adds @s/c"
dm_npm_is "a new install script is left" '.packages["node_modules/hono"].hasInstallScript = true' leave "install script to hono"
dm_npm_is "a package from outside the registry is left" '.packages["node_modules/hono"].resolved = "git+ssh://git@example.com/h.git"' leave "npm registry"
dm_npm_is "a package without a source is left" 'del(.packages["node_modules/hono"].resolved)' leave "npm registry"
dm_npm_is "a bundled package needs no source" '.packages["node_modules/hono"] |= (del(.resolved) | .inBundle = true)' merge
dm_npm_is "an old lockfile format is left" '.lockfileVersion = 1' leave "cannot be read"

rm -f "$dm/comment.md"; dm_run >/dev/null 2>&1
grep -q '^## Dependency review: READY$' "$dm/comment.md" 2>/dev/null && grep -q "$dmsha" "$dm/comment.md" && grep -q 'hono 4.1.2 -> 4.1.3' "$dm/comment.md" && grep -q 'Not checked' "$dm/comment.md" \
  && ok "dependabot-merge: the verdict names the commit, the update and what was not checked" || bad "dependabot-merge: the verdict names the commit, the update and what was not checked" "$(cat "$dm/comment.md" 2>&1)"
rm -f "$dm/comment.md"; dm_msg "$(dm_one hono 4.1.2 5.0.0 major)"; dm_run >/dev/null 2>&1
[[ ! -e "$dm/comment.md" ]] && ok "dependabot-merge: no verdict for a pull request left to a reader" || bad "dependabot-merge: no verdict for a pull request left to a reader"
dm_reset

echo 'not json' > "$dm/view.json"; dm_err "an unreadable answer is an error, not a merge"
rm "$dm/commit.json"; dm_err "a failed read is an error, not a merge"
dmsha='x/../y'; dm_err "a head SHA that is not one is refused"; dmsha=1111111111111111111111111111111111111111

dm_wf='import sys, yaml
text = open(sys.argv[1]).read(); wf = yaml.safe_load(text)
on = wf[True]; assert list(on) == ["workflow_call"], on
assert on["workflow_call"]["inputs"]["mode"]["default"] == "off"
assert all(v == "read" for v in wf["permissions"].values()), wf["permissions"]
job, = wf["jobs"].values(); assert "permissions" not in job
cond = " ".join(job["if"].split())
for part in ("(inputs.mode == \x27dry-run\x27 || inputs.mode == \x27merge\x27)", "github.event_name == \x27workflow_run\x27",
             "github.event.workflow_run.head_repository.full_name == github.repository"):
    assert part in cond, part
steps = job["steps"]
for s in steps:
    assert "${{" not in s.get("run", ""), "expression inside a script: " + s["name"]
    if "checkout" in s.get("uses", ""):
        assert s["with"]["repository"] == "Equilux-Group-LLC/engineering-playbook" and s["with"]["persist-credentials"] is False
names = [s["name"] for s in steps]
for s in steps[names.index("Decide") + 1:]:
    assert s["if"] == "inputs.mode == \x27merge\x27 && steps.decide.outputs.decision == \x27merge\x27", s["name"]
token = next(s for s in steps if s.get("id") == "app-token")["with"]
assert {k: v for k, v in token.items() if k.startswith("permission-")} == {"permission-contents": "write", "permission-pull-requests": "write"}
assert "owner" not in token and "repositories" not in token, "the token must reach this repository only"
comment, last = steps[-2:]
assert "gh pr comment" in comment["run"] and "--body-file" in comment["run"], "the verdict is posted right before the merge"
assert comment["env"]["GH_TOKEN"] == "${{ steps.app-token.outputs.token }}" and "continue-on-error" not in comment
checkout = next(s for s in steps if "checkout" in s.get("uses", ""))["with"]["sparse-checkout"].split()
assert checkout == ["scripts/dependabot-merge.sh", "scripts/lockfile-changes.sh"], checkout
assert last["env"]["GH_TOKEN"] == "${{ steps.app-token.outputs.token }}"
assert "--match-head-commit \"$HEAD_SHA\"" in last["run"] and "--admin" not in last["run"]'
python3 -c "$dm_wf" "$root/.github/workflows/dependabot-merge.yml" 2>"$work/dmwf.log" \
  && ok "dependabot-merge: workflow is off by default, read-only until it merges, and never checks out the PR" \
  || bad "dependabot-merge: workflow is off by default, read-only until it merges, and never checks out the PR" "$(tail -1 "$work/dmwf.log")"

# ---- quick-checks.yml ----
# One job instead of four, because a private repository pays a whole minute per job. Each step must stay identical
# to the workflow it comes from, a failure must not hide the later checks, and the tools a pull request picks in its
# own mise.toml may only be installed after the checks they could otherwise tamper with.
qc_wf='import sys, yaml
root = sys.argv[1] + "/.github/workflows/"
load = lambda name: yaml.safe_load(open(root + name))
wf = load("quick-checks.yml"); on = wf[True]
assert list(on) == ["workflow_call"], on
assert wf["permissions"] == {"contents": "read"}, wf["permissions"]
job, = wf["jobs"].values(); assert "permissions" not in job and "if" not in job
steps = job["steps"]; names = [s.get("name") for s in steps]
by = {s.get("name"): s for s in steps}
pairs = [("secret-scan.yml", "Install gitleaks", "Install gitleaks"), ("secret-scan.yml", "Scan", "Secret scan"),
         ("issue-link.yml", "Check", "Issue link"), ("tests-changed.yml", "Check", "Tests changed"),
         ("conformance.yml", "Fetch the template at template_ref (optional)", "Fetch the template at template_ref (optional)"),
         ("conformance.yml", "Set up tools (mise)", "Set up tools (mise)"), ("conformance.yml", "Check conformance", "Conformance")]
for source, theirs, ours in pairs:
    src, = load(source)["jobs"].values()
    a = next(s for s in src["steps"] if s.get("name") == theirs); b = by[ours]
    for key in ("run", "env", "uses", "with"):
        assert a.get(key) == b.get(key), "%s: %s differs from %s" % (ours, key, source)
for source in ("secret-scan.yml", "issue-link.yml", "tests-changed.yml", "conformance.yml"):
    for name, spec in load(source)[True]["workflow_call"].get("inputs", {}).items():
        mine = on["workflow_call"]["inputs"].get(name)
        assert mine and mine.get("default") == spec.get("default"), "input %s of %s" % (name, source)
pr = "github.event_name == \x27pull_request\x27"
for name in ("Install gitleaks", "Secret scan", "Issue link", "Tests changed"):
    assert by[name]["if"] == "!cancelled() && " + pr, name
for name in ("Fetch the template at template_ref (optional)", "Conformance"):
    assert by[name]["if"] == "!cancelled()", name
assert by["Set up tools (mise)"]["if"].startswith("!cancelled() && hashFiles("), by["Set up tools (mise)"]["if"]
mise = names.index("Set up tools (mise)")
assert all(names.index(n) < mise for n in ("Secret scan", "Issue link", "Tests changed"))
assert not any("continue-on-error" in s for s in steps)
co = steps[0]; assert "checkout" in co["uses"] and co["with"] == {"fetch-depth": 0, "persist-credentials": False}, co'
if python3 -c "$qc_wf" "$root" 2>"$work/qcwf.log"; then ok "quick-checks: same steps as the single checks, none hidden by a failure, PR-chosen tools last"
else bad "quick-checks: same steps as the single checks, none hidden by a failure, PR-chosen tools last" "$(tail -1 "$work/qcwf.log")"; fi

# ---- python ----
if python3 -m unittest discover -s "$root/test" -p 'test_*.py' -q 2>"$work/py.log"; then ok "python unit tests"; else bad "python unit tests" "$(tail -20 "$work/py.log")"; fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" == 0 ]]
