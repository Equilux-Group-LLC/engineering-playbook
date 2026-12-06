#!/usr/bin/env bash
# Decides which jobs verify.yml runs for a pull request, by what the PR changes (issue #31).
# Builds on verify-skip.sh (docs-only and draft skips) and adds a path scope:
#
#   scope   when                                                       jobs that run
#   skip    docs-only change, or a draft with skip-drafts              verify, on ubuntu-latest, no build
#   edge    every non-docs path is under EDGE_PATH                     edge, on ubuntu-latest (no Mac)
#   swift   every non-docs path matches SWIFT_PATTERN                  verify, on the caller's runs-on
#   full    anything else                                              verify, on the caller's runs-on
#
# `full` is the safe default: a path that is not docs, Edge or Swift (a workflow, a script, a lockfile at the
# root, an empty or unreadable list, a push, a bad regex that matched nothing) runs everything. Docs paths are
# neutral: they never turn an edge or swift change into a full one. A docs path that verify reads
# (DOCS_EXCLUDE_PATTERN) is not docs, so it counts as unknown and runs everything.
# A repo without Edge (EDGE_PATH empty) never gets `edge`; one without Swift (SWIFT_PATTERN empty) never gets
# `swift`. Both still get `skip` and `full`.
#
# Usage: git diff --name-only --no-renames A B | verify-scope.sh
# Env: everything verify-skip.sh reads (EVENT_NAME, IS_DRAFT, SKIP_DRAFTS, DOCS_PATTERN, DOCS_EXCLUDE_PATTERN), plus
#   EDGE_PATH        directory of the Worker / Node backend, for example Edge. Empty = no edge scope.
#   SWIFT_PATTERN    extended regex for Swift and Xcode paths. Empty = no swift scope.
# Prints to stdout, in GITHUB_OUTPUT form:
#   skip=true|false  as verify-skip.sh (true only for the skip scope)
#   scope=skip|edge|swift|full
#   reason=<one line>
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
changed="$(grep -v '^$' || true)"
edge_dir="${EDGE_PATH:-}"; edge_dir="${edge_dir%/}"
swift_re="${SWIFT_PATTERN:-}"
docs_re="${DOCS_PATTERN:-}"
exclude_re="${DOCS_EXCLUDE_PATTERN:-}"

emit() { printf 'skip=%s\nscope=%s\nreason=%s\n' "$1" "$2" "$3"; exit 0; }
# grep exits 2 on a bad regex, which `|| true` below would read as "no match".
st=0; grep -Eq -- "$swift_re" <<<"" 2>/dev/null || st=$?
(( st < 2 )) || { echo "verify-scope: invalid regex: $swift_re" >&2; exit 2; }

# verify-skip.sh validates the docs regexes and decides drafts, docs-only and non-PR events.
skip_out="$(printf '%s\n' "$changed" | bash "$here/verify-skip.sh")"
skip_reason="$(sed -n 's/^reason=//p' <<<"$skip_out")"
[[ "$(sed -n 's/^skip=//p' <<<"$skip_out")" != true ]] || emit true skip "$skip_reason"

full() { emit false full "$1"; }
[[ "${EVENT_NAME:-}" == pull_request ]] || full "event '${EVENT_NAME:-}' always runs the full verify"
[[ -n "$changed" ]] || full "no changed files listed; running the full verify"

is_docs() {
  [[ -n "$docs_re" ]] || return 1
  grep -Eq -- "$docs_re" <<<"$1" || return 1
  [[ -z "$exclude_re" ]] || ! grep -Eq -- "$exclude_re" <<<"$1"
}

n_edge=0 n_swift=0
while IFS= read -r path; do
  if is_docs "$path"; then continue
  elif [[ -n "$edge_dir" && "$path" == "$edge_dir"/* ]]; then n_edge=$((n_edge + 1))
  elif [[ -n "$swift_re" ]] && grep -Eq -- "$swift_re" <<<"$path"; then n_swift=$((n_swift + 1))
  else full "change outside docs, the Edge and the Swift paths: $path"
  fi
done <<<"$changed"

if (( n_edge > 0 && n_swift > 0 )); then full "change touches both $edge_dir/ and Swift paths"; fi
if (( n_edge > 0 )); then emit false edge "$n_edge changed path(s), all under $edge_dir/ or docs: Edge checks only"; fi
if (( n_swift > 0 )); then emit false swift "$n_swift changed path(s), all Swift or docs: Swift stages only"; fi
full "no Edge or Swift path changed; running the full verify"
