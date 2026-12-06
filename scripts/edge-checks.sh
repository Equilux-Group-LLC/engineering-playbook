#!/usr/bin/env bash
# Edge (Node / Worker backend) checks for verify.yml's `edge` job: install from the lockfile, typecheck, test,
# dependency audit, and the dependency-floor test when the project defines one.
#
# Usage: edge-checks.sh [--plan] <edge-dir>
#   --plan   print the commands instead of running them
# Env:
#   EDGE_AUDIT_LEVEL   lowest severity that fails the audit (default: high)
# Exit: the first failing command's status; 2 for a usage problem (no directory, no typecheck or test script).
#
# typecheck and test are required scripts: a missing one fails rather than silently checking less. The floor
# test is `test:floor` in package.json (it installs the lowest versions each range allows and runs the tests);
# without that script the step says so and is skipped.
set -euo pipefail

plan=false
if [[ "${1:-}" == --plan ]]; then plan=true; shift; fi
dir="${1:-}"
[[ -n "$dir" && -d "$dir" && -f "$dir/package.json" ]] || { echo "edge-checks: no package.json in '${dir}'" >&2; exit 2; }
level="${EDGE_AUDIT_LEVEL:-high}"

has_script() { # has_script <name>: the script is defined in package.json
  node -e 'const s=require(process.argv[1]).scripts||{};process.exit(s[process.argv[2]]?0:1)' "$PWD/$dir/package.json" "$1" 2>/dev/null ||
    grep -Eq "\"$1\"[[:space:]]*:" "$dir/package.json"
}

if   [[ -f "$dir/pnpm-lock.yaml" ]]; then pm=pnpm install="pnpm install --frozen-lockfile"
elif [[ -f "$dir/yarn.lock" ]];      then pm=yarn install="yarn install --frozen-lockfile"
elif [[ -f "$dir/package-lock.json" ]]; then pm=npm install="npm ci"
else pm=npm install="npm install"; fi

for required in typecheck test; do
  has_script "$required" || { echo "edge-checks: $dir/package.json has no \"$required\" script" >&2; exit 2; }
done

case "$pm" in
  npm) audit="npm audit --omit=dev --audit-level=$level" ;;
  yarn) audit="yarn npm audit --environment production --severity $level 2>/dev/null || yarn audit --groups dependencies --level $level" ;;
  *) audit="pnpm audit --prod --audit-level $level" ;;
esac
steps=("$install" "$pm run typecheck" "$pm run test" "$audit")
if has_script test:floor; then steps+=("$pm run test:floor"); else echo "edge-checks: no test:floor script in $dir/package.json: dependency floor test skipped"; fi

for cmd in "${steps[@]}"; do
  if $plan; then echo "plan: ($dir) $cmd"; continue; fi
  echo "==> ($dir) $cmd"
  (cd "$dir" && bash -c "$cmd")
done
