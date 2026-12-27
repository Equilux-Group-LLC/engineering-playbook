#!/usr/bin/env bash
# What in an updated lockfile needs a reader? Compares two versions of one pnpm-lock.yaml (lockfileVersion 9.0) or
# package-lock.json (lockfileVersion 2 or 3) and prints one line per finding; no output means only the versions of
# known packages changed.
#
#   adds <name>                      a package the old lockfile did not have, at any version
#   adds an install script to <name> npm only. pnpm runs a build script only if allowBuilds lists the package, and that
#                                    list is in pnpm-workspace.yaml, not here
#   takes <name> from outside ...    a git, tarball, folder or other-registry source in the new lockfile
#   cannot be read ...               any other format, or a line this script does not understand
#
# It cannot see whether a new version of a known package is safe. Used by dependabot-merge.sh, and by hand:
#   lockfile-changes.sh <old-lockfile> <new-lockfile>
# Exit: 0 compared (read the output), 1 could not run.
set -euo pipefail
[[ $# == 2 && -r "$1" && -r "$2" ]] || { echo "usage: lockfile-changes.sh <old-lockfile> <new-lockfile>" >&2; exit 1; }

# shellcheck disable=SC2016 # jq variables, not shell ones
program='
# Each reader gives {names, scripts, foreign}, or null for anything it does not fully understand.
def name_ok: test("^(@[A-Za-z0-9._~-]+/)?[A-Za-z0-9._~-]+$");

def npm:
  (try fromjson catch null)
  | if type != "object" or (.lockfileVersion != 2 and .lockfileVersion != 3) or (.packages | type) != "object" then null
    else [.packages | to_entries[] | select(.key != "") | .value + {id: (.value.name // (.key | split("node_modules/") | last))}] as $p
      | if ($p | length) == 0 or any($p[]; .id | name_ok | not) then null
        else {names: [$p[].id], scripts: [$p[] | select(.hasInstallScript == true) | .id],
              foreign: [$p[] | select((.inBundle == true and .resolved == null) or
                ((.resolved // "") | startswith("https://registry.npmjs.org/")) | not) | .id]} end end;

def pnpm:
  split("\n") as $l
  | [$l | to_entries[] | select(.value == "packages:") | .key] as $at
  | if ([$l[] | select(startswith("lockfileVersion:"))]) != ["lockfileVersion: \u00279.0\u0027"] or ($at | length) != 1 then null
    else $l[$at[0] + 1:] as $rest
      | $rest[:([$rest | to_entries[] | select(.value | test("^[^ ]")) | .key] | first // ($rest | length))] as $body
      | [$body[] | select(test("^  [^ ]"))] as $keys
      | [$keys[] | capture("^  \u0027?(?<id>@?[^@\u0027 ]+)@(?<version>[^\u0027 ]+)\u0027?:$")] as $p
      | [$body[] | select(startswith("    resolution:"))] as $sources
      | if ($p | length) == 0 or ($p | length) != ($keys | length) or ($sources | length) != ($p | length)
          or any($p[]; .id | name_ok | not) then null
        else {names: [$p[].id], scripts: [],
              foreign: [range($p | length) as $i
                | select(($p[$i].version | test("^[0-9]") | not)
                    or ($sources[$i] | test("^    resolution: \\{integrity: sha512-[A-Za-z0-9+/=]+\\}$") | not))
                | $p[$i].id]} end end;

def lock: if test("^\\s*\\{") then npm else pnpm end;

($old | lock) as $o | ($new | lock) as $n
| if $o == null or $n == null then "cannot be read as a pnpm 9.0 or npm 2 or 3 lockfile"
  else (($n.names - $o.names | unique)[] | "adds \(.)"),
       (($n.scripts - $o.scripts | unique)[] | "adds an install script to \(.)"),
       (($n.foreign | unique)[] | "takes \(.) from outside the npm registry") end'
jq -nr --rawfile old "$1" --rawfile new "$2" "$program"
