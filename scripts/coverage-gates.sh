#!/usr/bin/env bash
# Local coverage gates (playbook Part 6 `coverage`, Part 7 `verify`): the same two checks verify.yml runs in CI,
# so a pull request cannot pass a local `verify` and then fail PR Checks on coverage.
#
#   1. Total-coverage ratchet: scripts/coverage-ratchet.py <report> against .coverage-baseline
#   2. Changed-line coverage:  scripts/diff-coverage.py <report> <base> --fail-under <N>, base = merge base of
#                              origin/<default branch> and HEAD (CI diffs against the PR base the same way)
#
# Both run from this toolkit checkout, the scripts CI runs; nothing here re-implements them.
#
# Usage: coverage-gates.sh [--config FILE] [--report PATH] [--fail-under N] [--base REF]
#   --config      the repo's caller workflow (default .github/workflows/pr-checks.yml). Its `coverage-report`,
#                 `changed-line-coverage`, `docs-pattern` and `docs-exclude-pattern` inputs are read from it, so
#                 local and CI use one set of values. Flags override it.
#   --report      coverage report (LCOV or Cobertura). No report configured = coverage gates off, as in CI.
#   --fail-under  changed-line floor (CI default 80; 0 = off)
#   --base        ref to diff against (default origin/HEAD, else origin/main)
#
# Skips (exit 0, prints why): no base ref to compare with; or every changed path is docs (CI's docs-only skip,
# decided by the same scripts/verify-skip.sh). A missing report when one is configured is an error, not a skip.
# Exit codes: 0 pass or skipped, 1 a gate failed, 2 bad input.
set -uo pipefail
toolkit="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

config=.github/workflows/pr-checks.yml report="" fail_under="" base=""
while (( $# )); do
  case "$1" in
    --config) config="$2"; shift 2 ;;
    --report) report="$2"; shift 2 ;;
    --fail-under) fail_under="$2"; shift 2 ;;
    --base) base="$2"; shift 2 ;;
    *) echo "coverage-gates: unknown argument: $1" >&2; exit 2 ;;
  esac
done

# Value of a `key: value` workflow input, quotes and trailing comment removed. Empty when absent or commented out.
input() {
  [[ -f "$config" ]] || return 0
  sed -nE "s/^[[:space:]]+$1:[[:space:]]*(.*)$/\1/p" "$config" | head -1 \
    | sed -E "s/[[:space:]]+#.*$//; s/^'(.*)'\$/\1/; s/^\"(.*)\"\$/\1/"
}
[[ -n "$report" ]] || report="$(input coverage-report)"
[[ -n "$fail_under" ]] || fail_under="$(input changed-line-coverage)"
fail_under="${fail_under:-80}"   # verify.yml's default
docs_pattern="$(input docs-pattern)"; docs_pattern="${docs_pattern:-^(docs/|.*\.md\$)}"
docs_exclude="$(input docs-exclude-pattern)"
[[ "$fail_under" =~ ^[0-9]+(\.[0-9]+)?$ ]] || { echo "coverage-gates: bad changed-line-coverage: $fail_under" >&2; exit 2; }

if [[ -z "$report" ]]; then
  echo "coverage-gates: no coverage-report configured in $config; coverage gates off (as in CI)"; exit 0
fi

if [[ -z "$base" ]]; then
  base="$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  [[ -n "$base" ]] || base=origin/main
fi
if ! git rev-parse -q --verify "$base^{commit}" >/dev/null; then
  echo "coverage-gates: skipped, no base ref '$base' to compare with (run 'git fetch origin')"; exit 0
fi
merge_base="$(git merge-base "$base" HEAD 2>/dev/null)" || {
  echo "coverage-gates: skipped, '$base' and HEAD share no history"; exit 0; }

decision="$(git diff --name-only --no-renames "$merge_base" HEAD \
  | EVENT_NAME=pull_request DOCS_PATTERN="$docs_pattern" DOCS_EXCLUDE_PATTERN="$docs_exclude" \
    bash "$toolkit/scripts/verify-skip.sh")" || exit 2
if [[ "$decision" == *"skip=true"* ]]; then
  echo "coverage-gates: skipped, ${decision#*reason=}"; exit 0
fi

[[ -f "$report" ]] || { echo "coverage-gates: coverage report $report not found; verify must write it" >&2; exit 2; }

status=0
echo "coverage-gates: total-coverage ratchet"
python3 "$toolkit/scripts/coverage-ratchet.py" "$report" || status=$?
if [[ "$fail_under" != 0 && "$fail_under" != 0.0 ]]; then
  echo "coverage-gates: changed-line coverage against $base (merge base ${merge_base:0:12}), floor $fail_under%"
  python3 "$toolkit/scripts/diff-coverage.py" "$report" "$merge_base" --fail-under "$fail_under" || {
    s=$?; (( s > status )) && status=$s; }
fi
exit "$status"
