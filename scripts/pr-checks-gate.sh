#!/usr/bin/env bash
# The decision behind verify.yml's `PR Checks` job: given the scope verify-scope.sh chose and the result of each
# path-filtered job, exits 0 only when every job that scope required succeeded. A job skipped by the filter is
# fine; a required job that was skipped, failed or cancelled is not. An unknown or empty scope (the scope job
# failed) means full, because the verify job still ran.
#
# Usage: pr-checks-gate.sh <scope> <changes-result> <verify-result> <edge-result>
#   results are GitHub's needs.<job>.result: success | failure | cancelled | skipped
#   <changes-result> is informational: a failed scope job falls back to the full verify, which is checked here.
set -uo pipefail
[[ $# -eq 4 ]] || { echo "usage: pr-checks-gate.sh <scope> <changes-result> <verify-result> <edge-result>" >&2; exit 1; }
scope="$1" changes="$2" verify="$3" edge="$4"

case "$scope" in
  edge) need_verify=false need_edge=true ;;
  skip | swift | full) need_verify=true need_edge=false ;;
  *) scope=full need_verify=true need_edge=false ;;
esac

rc=0
check() { # check <job> <result> <required>
  local job="$1" result="$2" required="$3"
  if [[ "$required" == true && "$result" != success ]]; then
    echo "PR Checks: $job was required for scope '$scope' but its result is '$result'" >&2; rc=1
  elif [[ "$required" != true && "$result" != skipped && "$result" != success ]]; then
    echo "PR Checks: $job ended '$result'" >&2; rc=1
  else
    echo "PR Checks: $job $result ($([[ "$required" == true ]] && echo required || echo not required for this scope))"
  fi
}
check verify "$verify" "$need_verify"
check edge "$edge" "$need_edge"
[[ "$changes" == success ]] || echo "PR Checks: scope job result is '$changes'; scope treated as '$scope'"
exit "$rc"
