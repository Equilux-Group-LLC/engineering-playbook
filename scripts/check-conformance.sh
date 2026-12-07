#!/usr/bin/env bash
# Check that a repository follows the harness's structural rules (playbook Parts 5, 7, 8 and 11).
# Usage: check-conformance.sh [repo-dir]      exit 0 = conforms, 1 = at least one check failed
#   1. `verify` and `verify:fast` resolve through run-contract.sh (nothing is run), and `verify:release` when the
#      profile has a release gate (it names `verify:release`)
#   2. the invariant catalog parses as a YAML list: test/invariants/CATALOG.yaml, or the first */CATALOG.yaml path
#      outside templates/ named in profiles/<profile>.md when .equilux.yml names a profile this toolkit has
#   3. AGENTS.md (or CLAUDE.md) has the equilux-testing-harness block
#   4. a workflow calls ai-review.yml@v1, and none calls it at another ref
#   5. .equilux.yml names the playbook version and profile (and template_ref when it names a template)
#   6. a workflow that passes verify.yml `skip-drafts: true` also triggers on ready_for_review
#   7. REPORT (never fail) each file in the template's `managed:` list, at the app's template_ref, that the app
#      has changed or lost (ADR-0003 A2.4). Needs a git clone of the template in $TEMPLATE_DIR; without one the
#      check is skipped with a note. An app lists a file it deliberately owns under `app_owned:` in .equilux.yml.
set -uo pipefail

toolkit="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
repo="$(cd "${1:-.}" && pwd)"
failed=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { failed=1; printf 'FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '     %s\n' "$2"; return 0; }

# Value of a top-level `key: value` line in .equilux.yml, without quotes or a trailing comment.
equilux() {
  [[ -f "$repo/.equilux.yml" ]] || return 0
  sed -nE "s/^$1:[[:space:]]*([^#]*).*/\\1/p" "$repo/.equilux.yml" | head -1 | sed -E 's/[[:space:]]+$//; s/^["'\'']//; s/["'\'']$//'
}

# 1. Command contract
for cmd in verify verify:fast; do
  if runner="$(bash "$toolkit/scripts/run-contract.sh" --resolve "$cmd" "$repo" 2>&1)"; then
    ok "contract: $cmd resolves ($runner)"
  else
    bad "contract: $cmd resolves" "add '$cmd' to the repository's task runner (playbook Part 7)"
  fi
done

profile="$(equilux profile)"
# A profile that defines a release gate (Part 6) names `verify:release`; its repositories must define it.
if [[ -n "$profile" && -f "$toolkit/profiles/$profile.md" ]] && grep -q '`verify:release`' "$toolkit/profiles/$profile.md"; then
  if runner="$(bash "$toolkit/scripts/run-contract.sh" --resolve verify:release "$repo" 2>&1)"; then
    ok "contract: verify:release resolves ($runner)"
  else
    bad "contract: verify:release resolves" "profile $profile has a release gate: add 'verify:release' (playbook Parts 6 and 7)"
  fi
fi

# 2. Invariant catalog
catalog="test/invariants/CATALOG.yaml"
if [[ -n "$profile" && -f "$toolkit/profiles/$profile.md" ]]; then
  # Profiles also cite the toolkit's own templates/ copy, which is not a path in the app repository.
  named="$(grep -oE '`[^` ]*CATALOG\.yaml`' "$toolkit/profiles/$profile.md" | tr -d '`' | grep -v '^templates/' | head -1)"
  [[ -n "$named" ]] && catalog="$named"
fi
parse_list() { # parse_list <file>: exit 0 if the file is a YAML list
  if python3 -c 'import yaml' 2>/dev/null; then
    python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); sys.exit(0 if isinstance(d, list) else 3)' "$1"
  elif command -v ruby >/dev/null; then
    ruby -ryaml -e 'exit(YAML.safe_load(File.read(ARGV[0])).is_a?(Array) ? 0 : 3)' "$1"
  else
    echo "no YAML parser (python3 with PyYAML, or ruby)"; return 4
  fi
}
if [[ ! -f "$repo/$catalog" ]]; then
  bad "catalog: $catalog exists" "copy templates/invariants/CATALOG.yaml there (playbook Part 5)"
elif err="$(parse_list "$repo/$catalog" 2>&1)"; then
  ok "catalog: $catalog parses"
else
  bad "catalog: $catalog parses as a list of entries" "${err##*$'\n'}"
fi

# 3. AGENTS testing block
if grep -qs 'BEGIN equilux-testing-harness' "$repo/AGENTS.md" "$repo/CLAUDE.md"; then
  ok "agents: testing block present"
else
  bad "agents: testing block present" "run bootstrap-repo.sh to add it to AGENTS.md"
fi

# 4. AI review caller
calls="$(grep -hoE 'ai-review\.yml@[^[:space:]"'\'']+' "$repo"/.github/workflows/*.y*ml 2>/dev/null | sort -u)"
others="$(grep -v '^ai-review\.yml@v1$' <<<"$calls" || true)"
if [[ -z "$calls" ]]; then
  bad "review: a workflow calls ai-review.yml@v1" "add .github/workflows/pr-review.yml from templates/workflows/"
elif [[ -n "$others" ]]; then
  bad "review: ai-review.yml is called at @v1" "found ${others//$'\n'/, }"
else
  ok "review: a workflow calls ai-review.yml@v1"
fi

# 5. Provenance
if [[ ! -f "$repo/.equilux.yml" ]]; then
  bad ".equilux.yml: present" "add it with playbook: and profile: (playbook Part 11, Provenance)"
else
  playbook="$(equilux playbook)"
  [[ "$playbook" =~ ^v[0-9]+(\.[0-9]+){0,2}$ ]] && ok ".equilux.yml: playbook version $playbook" \
    || bad ".equilux.yml: playbook names a release (vX.Y.Z)" "got '${playbook}'"
  [[ -n "$profile" ]] && ok ".equilux.yml: profile $profile" || bad ".equilux.yml: names a profile"
  if [[ -n "$(equilux template)" ]]; then
    [[ "$(equilux template_ref)" =~ ^[0-9a-f]{7,40}$ ]] && ok ".equilux.yml: template_ref pins the template" \
      || bad ".equilux.yml: template_ref pins the template to a commit" "got '$(equilux template_ref)'"
  fi
fi

# 6. Draft skipping: without ready_for_review, the draft's green "skipped" verify stays once the PR is marked ready.
for wf in "$repo"/.github/workflows/*.y*ml; do
  [[ -f "$wf" ]] && grep -qE '^[[:space:]]*skip-drafts:[[:space:]]*true' "$wf" || continue
  if grep -qE '^[^#]*ready_for_review' "$wf"; then
    ok "drafts: $(basename "$wf") skips drafts and runs on ready_for_review"
  else
    bad "drafts: $(basename "$wf") skips drafts and runs on ready_for_review" "add ready_for_review to its pull_request.types"
  fi
done

# 7. Synced template files. Report-only: a sync PR rewrites these files, and a difference is information for the
# reviewer, not a reason to block every sync PR. Skipped (with a note) when the template cannot be read.
warn() { # warn <path> <reason>: a visible, non-failing report; a GitHub annotation when run in Actions
  printf 'WARN template: %s\n' "$1 $2"
  [[ "${GITHUB_ACTIONS:-}" == true ]] && printf '::warning title=Template drift::%s %s\n' "$1" "$2"
  return 0
}
yaml_list() { # yaml_list <file> <key>: the `- item` lines under a top-level `key:`, without comments
  sed -n "/^$2:/,/^[^[:space:]#]/p" "$1" | sed -nE 's/^[[:space:]]+-[[:space:]]+//p' | sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//; s/^["'\'']//; s/["'\'']$//'
}
if [[ -n "$(equilux template)" ]]; then
  tref="$(equilux template_ref)"
  tdir="${TEMPLATE_DIR:-}"
  if [[ -z "$tdir" ]]; then
    printf 'skip template: drift check not run (no template checkout: set TEMPLATE_DIR, or pass the template-token secret to conformance.yml)\n'
  elif [[ ! "$tref" =~ ^[0-9a-f]{7,40}$ ]] || ! git -C "$tdir" cat-file -e "$tref^{commit}" 2>/dev/null; then
    printf 'skip template: drift check not run (template_ref %s is not readable in the template checkout)\n' "${tref:-unset}"
  else
    managed="$(git -C "$tdir" show "$tref:.equilux.yml" 2>/dev/null | sed -n '/^managed:/,/^[^[:space:]#]/p' | sed -nE 's/^[[:space:]]+-[[:space:]]+//p' | sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//')"
    owned="$(yaml_list "$repo/.equilux.yml" app_owned)"
    drift=0 compared=0
    while IFS=$'\t' read -r meta path; do
      [[ -n "$path" ]] || continue
      match=0
      while IFS= read -r entry; do
        [[ -n "$entry" && "$entry" != *'#'* ]] || continue   # FILE#BLOCK entries are blocks inside app-owned files
        case "$entry" in
          */) [[ "${path#"$entry"}" != "$path" ]] && match=1 ;;
          *\*) [[ "${path#"${entry%\*}"}" != "$path" ]] && match=1 ;;
          *) [[ "$entry" == "$path" ]] && match=1 ;;
        esac
      done <<<"$managed"
      [[ "$match" == 1 ]] || continue
      if grep -qxF -- "$path" <<<"$owned"; then
        ok "template: $path is app-owned (app_owned in .equilux.yml), not compared"; continue
      fi
      compared=$((compared + 1))
      if [[ ! -f "$repo/$path" ]]; then
        drift=$((drift + 1)); warn "$path" "is missing here but the template has it at template_ref; restore it from the template, or list it under app_owned: in .equilux.yml if this app owns it"
      elif [[ "$(git hash-object "$repo/$path")" != "${meta##* }" ]]; then
        drift=$((drift + 1)); warn "$path" "differs from the template at template_ref: a sync PR will overwrite the app's change; list it under app_owned: in .equilux.yml if this app owns it"
      fi
    done < <(git -C "$tdir" ls-tree -r "$tref")   # "<mode> <type> <blob><TAB><path>"
    [[ "$drift" == 0 ]] && ok "template: managed files match template_ref ($compared compared)"
  fi
fi

exit "$failed"
