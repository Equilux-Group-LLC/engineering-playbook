#!/usr/bin/env bash
# Schema check for docs/downstream-repos.yml, the list the template's sync workflow reads.
# Usage: scripts/check-downstream-repos.sh [file]   (exit 0 = valid, 1 = invalid, problems on stderr)
# Plain awk, no network, no YAML library: the file is a fixed, flat shape (see the header of the file).
set -uo pipefail
file="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/docs/downstream-repos.yml}"
[[ -f "$file" ]] || { echo "check-downstream-repos: no such file: $file" >&2; exit 1; }

awk '
function err(msg) { printf "%s:%d: %s\n", FILENAME, NR, msg > "/dev/stderr"; bad = 1 }
function endentry() {
  if (inentry) {
    if (repo == "") err("entry has no repo")
    if (branch == "") err("entry for " repo " has no default_branch")
  }
  inentry = 0; repo = ""; branch = ""
}
function slug(v) { return v ~ /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/ }
function branchname(v) { return v ~ /^[A-Za-z0-9_.\/-]+$/ }
{ sub(/[ ]+#.*$/, "") }                       # trailing comment
/\t/ { err("tab character (use spaces)"); next }
/^[ ]*(#.*)?$/ { next }                       # blank or comment line
/^template:/ {
  endentry(); intemplate = 1; inrepos = 0
  v = $0; sub(/^template:[ ]*/, "", v)
  if (!slug(v)) err("template must be owner/name, got \"" v "\"")
  if (hastemplate) err("duplicate template key")
  hastemplate = 1; template = v; next
}
/^repos:[ ]*$/ { endentry(); inrepos = 1; hasrepos = 1; next }
/^[^ ]/ { err("unknown top-level key: " $0); next }
inrepos && /^  - repo:/ {
  endentry(); inentry = 1
  v = $0; sub(/^  - repo:[ ]*/, "", v); repo = v; count++
  if (!slug(v)) err("repo must be owner/name, got \"" v "\"")
  else if (tolower(v) in seen) err("duplicate repo " v)
  seen[tolower(v)] = 1
  next
}
inrepos && inentry && /^    default_branch:/ {
  v = $0; sub(/^    default_branch:[ ]*/, "", v)
  if (branch != "") err("duplicate default_branch")
  if (!branchname(v)) err("default_branch must be a branch name without spaces, got \"" v "\"")
  branch = v; next
}
{ err("unexpected line: " $0) }
END {
  endentry()
  if (!hastemplate) { print FILENAME ": missing top-level template:" > "/dev/stderr"; bad = 1 }
  if (!hasrepos || count == 0) { print FILENAME ": repos: must list at least one repo" > "/dev/stderr"; bad = 1 }
  if (hastemplate && tolower(template) in seen) { print FILENAME ": the template " template " must not be listed in repos" > "/dev/stderr"; bad = 1 }
  exit bad
}' "$file"
