#!/usr/bin/env bash
# The decision behind dependabot-merge.yml: may the open Dependabot pull request whose head is HEAD_SHA be merged
# without a person? Reads GitHub through `gh`, changes nothing, and answers "merge" only when every rule holds.
#
#   Who     opened by dependabot[bot], one verified commit by dependabot[bot], same repository, not a draft, into the
#           default branch, no conflict, nothing under .github/ (merging that would need a stronger App permission)
#   What    every package in it is a patch or a minor; better-auth, @better-auth/*, auth and jose: patch only.
#           0.x minors and every 0.0.x change count as major. Prereleases, downgrades and anything unreadable: a person.
#   Checks  AGGREGATE_CHECK succeeded on HEAD_SHA, nothing is unfinished, and the latest run of every other check
#           passed or was skipped. Superseded (cancelled) runs do not count.
#
# The versions come from Dependabot's commit message ("Updates `x` from 1.0.0 to 1.0.1"), which must name exactly the
# packages in its `updated-dependencies` list; that list's versions can be out of date and its update-type can be
# missing. Where both give a level, the higher one counts.
#
# Usage: dependabot-merge.sh
# Env: REPO (owner/name), HEAD_SHA, DEFAULT_BRANCH (default main), AGGREGATE_CHECK (default "verify / PR Checks"),
#      GH_TOKEN (read access). GITHUB_OUTPUT gets decision=merge|leave and number=<pr>; GITHUB_STEP_SUMMARY the reasons.
# Exit: 0 decided, 1 could not decide (nothing is written to GITHUB_OUTPUT, so nothing merges).
set -euo pipefail
die() { echo "dependabot-merge: $1" >&2; exit 1; }

repo="${REPO:?REPO is required}" sha="${HEAD_SHA:?HEAD_SHA is required}"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "HEAD_SHA is not a commit SHA"

pulls="$(gh api "repos/$repo/commits/$sha/pulls")" || die "could not read the pull requests of $sha"
commit="$(gh api "repos/$repo/commits/$sha")" || die "could not read commit $sha"
number="$(jq -r --arg sha "$sha" '[.[] | select(.state == "open" and .head.sha == $sha) | .number] | first // empty' <<<"$pulls")" ||
  die "could not read the pull request number"
view='{}'
if [[ -n "$number" ]]; then
  view="$(gh pr view "$number" --repo "$repo" --json headRefOid,mergeable,changedFiles,files,commits,statusCheckRollup)" ||
    die "could not read pull request $number"
fi

# Prints {number, moves: [text], reasons: [text]}; no reasons means merge.
# shellcheck disable=SC2016 # jq variables, not shell ones
program='
def parts: capture("^v?(?<a>[0-9]{1,15})\\.(?<b>[0-9]{1,15})\\.(?<c>[0-9]{1,15})$") | [.a, .b, .c | tonumber];
def level($from; $to):
  ([$from | parts] | first) as $f | ([$to | parts] | first) as $t
  | if $f == null or $t == null or $t <= $f then "unknown"
    elif $t[0] != $f[0] then "major"
    elif $f[0] == 0 and ($t[1] != $f[1] or $f[1] == 0) then "major"
    elif $t[1] != $f[1] then "minor"
    else "patch" end;
def auth: . == "better-auth" or startswith("@better-auth/") or . == "auth" or . == "jose";

def update_reasons($moves; $names; $types; $lines):
  if ($moves | length) == 0 or ($moves | length) != $lines or ([$moves[].name] | unique) != ($names | unique)
  then "the updates in the commit message do not match its updated-dependencies list, so they cannot be classified"
  else
    ($moves[] | . as $m
      | if .level == "unknown" then "\($m.text) cannot be classified"
        elif .level == "major" then "\($m.text) needs a person"
        elif .level == "minor" and ($m.name | auth) then "\($m.text) needs a person: auth packages merge on patch only"
        else empty end),
    (if ($types - ["patch", "minor"]) != [] then "Dependabot declares a \($types - ["patch", "minor"] | unique | join(", ")) update" else empty end),
    (if ($types | index("minor")) and all($moves[]; .level == "patch") and any($moves[]; .name | auth)
     then "Dependabot declares a minor update beside an auth package, which merges on patch only" else empty end)
  end;

def check_reasons($rollup; $aggregate):
  [$rollup[] | select(.__typename == "CheckRun")] as $runs
  | ($runs[] | select(.status != "COMPLETED") | "check \"\(.name)\" has not finished"),
    ([$runs[] | select(.name == $aggregate and (.workflowName // "") != "")] | if length == 0 then "check \"\($aggregate)\" did not run" else empty end),
    ($runs | group_by([.workflowName, .name])[] | (map(.startedAt) | max) as $latest | .[]
      | select(.startedAt == $latest and .status == "COMPLETED") | . as $run
      | (if .name == $aggregate then ["SUCCESS"] else ["SUCCESS", "SKIPPED", "NEUTRAL"] end) as $good
      | select($good | index($run.conclusion) | not) | "check \"\(.name)\" ended \(.conclusion)"),
    ($rollup[] | select(.__typename != "CheckRun" and .state != "SUCCESS") | "status \"\(.context)\" is \(.state)");

. as [$pulls, $commit, $view]
| [$pulls[] | select(.state == "open" and .head.sha == $sha)] as $open
| if ($open | length) == 0 then {number: null, moves: [], reasons: ["\($sha) is no longer the head of an open pull request"]}
  elif ($open | length) > 1 then {number: null, moves: [], reasons: ["\($sha) is the head of more than one pull request"]}
  else
    $open[0] as $pr
    | ($commit.commit.message // "" | gsub("\r"; "") | split("\n---\n")) as $message
    | ($message[0] // "" | split("\n") | map(select(test("^(Bumps|Updates) .* from ")))) as $lines
    | [$lines[] | capture("^(Bumps|Updates) (\\[(?<linked>[^\\]]+)\\]\\([^)]*\\)|`(?<quoted>[^`]+)`) from (?<from>[^ ]+) to (?<to>[^ ]+?)\\.?$")
        | {name: (.linked // .quoted), from, to} | .level = level(.from; .to)
        | .text = "\(.name) \(.from) -> \(.to) (\(.level))"] as $moves
    | ($message[1:] | join("\n") | split("\n")) as $list
    | [$list[] | capture("^- dependency-name: \"?(?<name>[^\"]+)\"?$").name] as $names
    | [$list[] | capture("^ +update-type: (version-update:semver-)?(?<type>.+)$").type] as $types
    | {number: $pr.number, moves: [$moves[].text], reasons: [
        (if $pr.user.login != "dependabot[bot]" then "the author is not dependabot[bot]" else empty end),
        (if $pr.head.repo.full_name != $repo then "it comes from a fork" else empty end),
        (if $pr.draft != false then "it is a draft" else empty end),
        (if $pr.base.ref != $base then "it does not target \($base)" else empty end),
        (if $view.headRefOid != $sha then "\($sha) is no longer the head of the pull request" else empty end),
        (if ($view.commits | length) != 1 then "it has more or fewer than one commit" else empty end),
        (if $commit.author.login != "dependabot[bot]" or $commit.commit.verification.verified != true
          then "its commit is not a verified commit by dependabot[bot]" else empty end),
        (if $view.mergeable == "CONFLICTING" then "it has a merge conflict" else empty end),
        (if ($view.files | length) == 0 or ($view.files | length) != $view.changedFiles then "its file list is incomplete" else empty end),
        (if any($view.files[]?; .path | startswith(".github/")) then "it changes files under .github/" else empty end),
        update_reasons($moves; $names; $types; ($lines | length)),
        check_reasons($view.statusCheckRollup // []; $aggregate)]}
  end'
verdict="$(printf '%s\n' "$pulls" "$commit" "$view" |
  jq -s --arg sha "$sha" --arg repo "$repo" --arg base "${DEFAULT_BRANCH:-main}" \
    --arg aggregate "${AGGREGATE_CHECK:-verify / PR Checks}" "$program")" || die "could not evaluate the rules"

decision="$(jq -r 'if (.reasons | length) == 0 and .number != null then "merge" else "leave" end' <<<"$verdict")"
report="$(jq -r --arg d "$decision" '"Decision: \($d)" + (if .number then " (pull request \(.number))" else "" end),
  (.moves[] | "- update: \(.)"), (.reasons[] | "- left for a person: \(.)")' <<<"$verdict")"
printf '%s\n' "$report"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '%s\n' "$report" >> "$GITHUB_STEP_SUMMARY"; fi
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then printf 'decision=%s\nnumber=%s\n' "$decision" "$number" >> "$GITHUB_OUTPUT"; fi
