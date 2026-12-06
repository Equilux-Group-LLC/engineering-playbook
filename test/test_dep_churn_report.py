"""Tests for scripts/dep-churn-report. Fixture data is fake; no network (gh is stubbed)."""
import importlib.machinery
import importlib.util
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, "scripts", "dep-churn-report")
_loader = importlib.machinery.SourceFileLoader("dep_churn_report", SCRIPT)
_spec = importlib.util.spec_from_loader("dep_churn_report", _loader)
churn = importlib.util.module_from_spec(_spec)
_loader.exec_module(churn)

PNPM_LOCK = """\
lockfileVersion: '9.0'

importers:

  .:
    dependencies:
      fake-orm:
        specifier: ^1.0.0
        version: 1.0.0
    devDependencies:
      fake-kit:
        specifier: ^2.0.0
        version: 2.0.0(fake-peer@1.0.0)
      '@fake/plugin':
        specifier: ^3.0.0
        version: 3.0.0

packages:

  fake-orm@1.0.0:
    resolution: {integrity: sha512-AAAA}

snapshots:

  fake-orm@1.0.0:
    dependencies:
      fake-util: 1.0.0

  fake-kit@2.0.0(fake-peer@1.0.0):
    dependencies:
      fake-bundler: 5.0.0
    optionalDependencies:
      fake-native: 1.0.0

  fake-bundler@5.0.0:
    dependencies:
      fake-esbuild: 0.1.0

  '@fake/plugin@3.0.0':
    dependencies:
      fake-bundler: 5.0.0
"""

NPM_LOCK = json.dumps({
    "packages": {
        "": {"dependencies": {"fake-web": "^1"}, "devDependencies": {"fake-test": "^1"}},
        "node_modules/fake-web": {"dependencies": {"fake-inner": "^1"}},
        "node_modules/fake-test": {"dependencies": {"fake-inner": "^1"}},
        "node_modules/fake-web/node_modules/fake-inner": {},
    }
})

ALERTS = [
    {"number": 1, "state": "open", "dependency": {"package": {"name": "fake-esbuild"}, "scope": "development",
                                                   "manifest_path": "Edge/pnpm-lock.yaml"},
     "security_advisory": {"severity": "high"}},
    {"number": 2, "state": "fixed", "dependency": {"package": {"name": "fake-orm"}, "scope": "runtime",
                                                    "manifest_path": "Edge/pnpm-lock.yaml"},
     "security_advisory": {"severity": "low"}},
    {"number": 3, "state": "dismissed", "dependency": {"package": {"name": "fake-gone"}, "scope": "runtime",
                                                        "manifest_path": "Edge/pnpm-lock.yaml"},
     "security_advisory": {"severity": "low"}},
    {"number": 4, "state": "open", "dependency": {"package": {"name": "fake-pods"}, "scope": "runtime",
                                                   "manifest_path": "Config/Package.resolved"},
     "security_advisory": {"severity": "low"}},
]

PRS = [
    {"number": 10, "state": "CLOSED", "title": "Bump fake-esbuild from 0.1.0 to 0.1.1 in /Edge",
     "headRefName": "dependabot/npm_and_yarn/Edge/fake-esbuild-0.1.1", "createdAt": "2026-01-01T00:00:00Z"},
    {"number": 11, "state": "MERGED", "title": "Bump fake-esbuild from 0.1.0 to 0.1.2 in /Edge",
     "headRefName": "dependabot/npm_and_yarn/Edge/fake-esbuild-0.1.2", "createdAt": "2026-01-02T00:00:00Z"},
    {"number": 12, "state": "CLOSED", "title": "Bump fake-orm from 1.0.0 to 1.1.0 in /Edge",
     "headRefName": "dependabot/npm_and_yarn/Edge/fake-orm-1.1.0", "createdAt": "2026-01-03T00:00:00Z"},
    {"number": 13, "state": "OPEN", "title": "Bump the fake group across 1 directory with 2 updates",
     "headRefName": "dependabot/npm_and_yarn/Edge/fake-5ce0f554b0", "createdAt": "2026-01-04T00:00:00Z"},
]

RUNS = {"workflow_runs": [{"id": 901}, {"id": 902}]}
JOBS = {"jobs": [{"started_at": "2026-01-01T00:00:00Z", "completed_at": "2026-01-01T00:02:10Z"},  # 3 min
                 {"started_at": "2026-01-01T00:00:00Z", "completed_at": "2026-01-01T00:01:00Z"},  # 1 min
                 {"started_at": "2026-01-01T00:00:00Z", "completed_at": None}]}                   # not finished


def fake_gh(args):
    """Stand-in for run_gh serving the fixtures above for the fake repo 'fake-org/fake-repo'."""
    joined = " ".join(args)
    if "fake-org/denied" in joined:
        raise churn.GhError("HTTP 403: Resource not accessible")
    if "dependabot/alerts" in joined:
        # The real API accepts only these state values and silently returns [] for anything else (e.g. "all").
        match = re.search(r"state=([^&\s]+)", joined)
        states = set(match.group(1).split(",")) if match else {"open", "fixed", "dismissed", "auto_dismissed"}
        if not states <= {"open", "fixed", "dismissed", "auto_dismissed"}:
            return "[]"
        hits = [a for a in ALERTS if a["state"] in states]
        # Two pages back to back, as `gh api --paginate` prints them.
        return json.dumps(hits[:2]) + json.dumps(hits[2:])
    if args[:2] == ["pr", "list"]:
        return json.dumps(PRS)
    if "/jobs" in joined:
        return json.dumps(JOBS)
    if "actions/runs" in joined:
        return json.dumps(RUNS)
    if joined.endswith("contents/Edge/pnpm-lock.yaml"):
        return PNPM_LOCK
    raise churn.GhError("HTTP 404: Not Found")


class LockfileTests(unittest.TestCase):
    def test_pnpm_parents_follow_transitive_edges(self):
        graph, roots = churn.parse_pnpm_lock(PNPM_LOCK)
        self.assertEqual(roots["fake-kit"], "dev")
        self.assertEqual(roots["fake-orm"], "prod")
        self.assertEqual(churn.top_level_parents("fake-esbuild", graph, roots), ["@fake/plugin", "fake-kit"])
        self.assertEqual(churn.top_level_parents("fake-native", graph, roots), ["fake-kit"])

    def test_direct_dependency_is_its_own_parent(self):
        graph, roots = churn.parse_pnpm_lock(PNPM_LOCK)
        self.assertEqual(churn.top_level_parents("fake-orm", graph, roots), ["fake-orm"])

    def test_package_absent_from_lockfile_has_no_parents(self):
        graph, roots = churn.parse_pnpm_lock(PNPM_LOCK)
        self.assertEqual(churn.top_level_parents("fake-gone", graph, roots), [])

    def test_npm_lock_parents(self):
        graph, roots = churn.parse_npm_lock(NPM_LOCK)
        self.assertEqual(churn.top_level_parents("fake-inner", graph, roots), ["fake-test", "fake-web"])


class PrTests(unittest.TestCase):
    def test_outcomes(self):
        prs = churn.classify_prs([dict(p) for p in PRS])
        self.assertEqual({p["number"]: p["outcome"] for p in prs},
                         {10: "superseded", 11: "merged", 12: "closed", 13: "open"})

    def test_family_strips_version_and_hash(self):
        self.assertEqual(churn.family("dependabot/npm_and_yarn/Edge/jose-6.2.19"), "dependabot/npm_and_yarn/Edge/jose")
        self.assertEqual(churn.family("dependabot/npm_and_yarn/Edge/fake-5ce0f554b0"),
                         "dependabot/npm_and_yarn/Edge/fake")

    def test_title_match_is_word_bounded(self):
        pr = {"title": "Bump fake-esbuild-extra from 1 to 2", "headRefName": "dependabot/x/fake-esbuild-extra-2"}
        self.assertFalse(churn.pr_mentions(pr, "fake-esbuild"))
        self.assertTrue(churn.pr_mentions({"title": "Bump @fake/plugin from 1 to 2", "headRefName": "d/x"}, "@fake/plugin"))


class CollectTests(unittest.TestCase):
    def setUp(self):
        self.r = churn.collect_repo(fake_gh, "fake-org/fake-repo")

    def test_alerts_from_paginated_output_with_parents(self):
        by_num = {a["number"]: a for a in self.r["alerts"]}
        self.assertEqual(len(by_num), 4)
        self.assertEqual(by_num[1]["parents"], ["@fake/plugin", "fake-kit"])
        self.assertEqual(by_num[1]["prs"], [10, 11])
        self.assertEqual(by_num[3]["parent_note"], "not in current lockfile")
        self.assertEqual(by_num[4]["parent_note"], "unsupported lockfile")

    def test_summary_counts_and_ci_minutes(self):
        s = self.r["summary"]
        self.assertEqual(s["alerts_by_state"], {"dismissed": 1, "fixed": 1, "open": 2})
        self.assertEqual(s["prs_by_outcome"], {"closed": 1, "merged": 1, "open": 1, "superseded": 1})
        self.assertEqual(s["ci_minutes_total"], 32)  # 4 PRs x 2 runs x 4 minutes
        self.assertEqual(s["ci_minutes_alert_linked"], 24)  # PRs 10, 11, 12

    def test_alerts_requested_with_valid_states_across_all_states(self):
        self.assertEqual({a["state"] for a in self.r["alerts"]}, {"open", "fixed", "dismissed"})

    def test_empty_alert_list_with_prs_is_warned_not_silent(self):
        def empty_alerts_gh(args):
            return "[]" if "dependabot/alerts" in " ".join(args) else fake_gh(args)
        r = churn.collect_repo(empty_alerts_gh, "fake-org/fake-repo")
        self.assertEqual(r["alerts"], [])
        self.assertTrue(any("0 alerts" in w for w in r["warnings"]), r["warnings"])
        report = {"generated": "now", "repos": [r]}
        self.assertIn("WARNING", churn.render_markdown(report))

    def test_no_warning_when_alerts_found(self):
        self.assertEqual(self.r["warnings"], [])

    def test_inaccessible_repo_is_reported_not_worked_around(self):
        r = churn.collect_repo(fake_gh, "fake-org/denied")
        self.assertFalse(r["accessible"])
        self.assertEqual(len(r["errors"]), 2)
        self.assertEqual(r["alerts"], [])

    def test_markdown_has_headline_and_inaccessible_row(self):
        report = {"generated": "now", "repos": [self.r, churn.collect_repo(fake_gh, "fake-org/denied")]}
        md = churn.render_markdown(report)
        self.assertIn("| fake-org/fake-repo | 4 | 2 / 1 / 1 | 4 | 1 / 1 / 1 / 1 | 32 |", md)
        self.assertIn("| fake-org/denied | inaccessible |", md)
        self.assertIn("| fake-kit | 1 | #10, #11 |", md)


class CliTests(unittest.TestCase):
    def test_repo_list_precedence(self):
        ns = type("A", (), {"repos": None, "repos_file": None})()
        os.environ.pop("DEP_CHURN_REPOS", None)
        self.assertEqual(churn.load_repos(ns), churn.DEFAULT_REPOS)
        os.environ["DEP_CHURN_REPOS"] = "a/b, c/d"
        try:
            self.assertEqual(churn.load_repos(ns), ["a/b", "c/d"])
            ns.repos = "x/y"
            self.assertEqual(churn.load_repos(ns), ["x/y"])
        finally:
            del os.environ["DEP_CHURN_REPOS"]

    def test_end_to_end_with_stub_gh_writes_markdown_and_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            stub = os.path.join(tmp, "gh")
            with open(stub, "w", encoding="utf-8") as f:
                f.write('#!/bin/sh\necho "HTTP 403: nope" >&2\nexit 1\n')
            os.chmod(stub, os.stat(stub).st_mode | stat.S_IXUSR)
            md, js = os.path.join(tmp, "r.md"), os.path.join(tmp, "r.json")
            proc = subprocess.run([sys.executable, SCRIPT, "--repos", "fake-org/denied", "--markdown", md, "--json", js],
                                  env={**os.environ, "DEP_CHURN_GH": stub}, capture_output=True, text=True)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            with open(md, encoding="utf-8") as f:
                self.assertIn("inaccessible", f.read())
            with open(js, encoding="utf-8") as f:
                data = json.load(f)
            self.assertEqual(data["repos"][0]["repo"], "fake-org/denied")


if __name__ == "__main__":
    unittest.main()
