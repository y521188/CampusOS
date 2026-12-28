import json
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest
from unittest.mock import patch

import local_ci as ci


class LocalCITests(unittest.TestCase):
    base, head, tree, sha = (x * 40 for x in "abcd")

    def setUp(self):
        self.repo = dict(owner=dict(type="User", id=14), id=7, full_name=ci.q.REPO)
        self.pr = dict(head=dict(sha=self.head, repo=self.repo, ref="be/work"),
                       base=dict(sha=self.base, ref="main", repo=self.repo),
                       user=self.repo["owner"], state="open", draft=False)
        self.status = dict(context=ci.CONTEXT, creator=self.repo["owner"], state="success",
                           description=f"v1 {self.base} {self.tree}")

    @staticmethod
    def workflow():
        # Exercise the actual embedded read-only check without external credentials.
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/ci.yml").read_text(encoding="utf8")
        body = textwrap.dedent(workflow.split("python3 -IB - <<'PY'\n")[1].split("\n          PY")[0])
        scope = {}
        exec(body.split("\ntry:\n")[0], scope)
        return scope["matches"]

    def test_only_exact_status_is_reused(self):
        matches = self.workflow()
        def check(pr, statuses, tree=self.tree):
            return matches(dict(repository=self.repo, pull_request=pr), self.sha, [self.base, self.head],
                           tree, lambda path: statuses)
        self.assertTrue(check(self.pr, [self.status]))
        self.assertFalse(check(self.pr, []))
        self.assertFalse(check(self.pr, [self.status], self.head))
        for change in [dict(creator=dict(id=42)), dict(state="failure"),
                       dict(context="other"), dict(description="v1 stale")]:
            changed = dict(self.status, **change)
            self.assertFalse(check(self.pr, [changed]))
        self.assertFalse(check(self.pr, [dict(self.status, state="failure"), self.status]))
        for change in [dict(user=dict(type="User", id=1)), dict(draft=True),
                       dict(head=dict(self.pr["head"], repo=dict(id=8))),
                       dict(base=dict(self.pr["base"], sha=self.tree))]:
            self.assertFalse(check(dict(self.pr, **change), [self.status]))

    def test_squash_must_match_verified_parent_and_files(self):
        matches = self.workflow()
        merged = dict(self.pr, state="closed", merge_commit_sha=self.sha, merged_at="today")
        def check(items, parent=self.base, tree=self.tree):
            endpoints = {f"commits/{self.sha}/pulls": items,
                         f"commits/{self.head}/statuses?per_page=100": [self.status]}
            return matches(dict(repository=self.repo), self.sha, [parent], tree, endpoints.__getitem__)
        self.assertTrue(check([merged]))
        self.assertFalse(check([]))
        self.assertFalse(check([merged], self.head))
        self.assertFalse(check([merged], tree=self.head))
        self.assertFalse(check([dict(merged, merge_commit_sha=self.head)]))
        self.assertFalse(check([merged, merged]))

    def test_failure_or_changed_files_cannot_publish(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "receipt"
            with patch.object(ci, "result_path", return_value=path), patch.object(ci, "git", return_value=self.base), \
                    patch.object(ci, "snapshot", side_effect=[self.tree, self.tree, self.head]), \
                    patch.object(ci.subprocess, "check_output", return_value="full"), \
                    patch.object(ci.subprocess, "run") as run:
                path.write_text("previous")
                run.side_effect = subprocess.CalledProcessError(1, [])
                self.assertRaises(subprocess.CalledProcessError, ci.verify_local, "origin/main")
                self.assertFalse(path.exists())
                run.side_effect = None
                self.assertRaises(ValueError, ci.verify_local, "origin/main")
                self.assertFalse(path.exists())
                self.assertIn("tool/android_compile.py", run.call_args.args[0])

    def test_publish_exact_once(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "result"
            with patch.object(ci, "result_path", return_value=path), patch.object(ci, "git") as git, \
                    patch.object(ci.q, "api") as api:
                git.return_value = self.tree
                self.assertFalse(ci.publish(self.base, self.head))
                api.assert_not_called()
                path.write_text(json.dumps(dict(base=self.base, tree=self.tree, plan="full", repo=ci.q.REPO)))
                git.side_effect = [self.tree, self.base, self.tree] * 2
                success = dict(self.status, creator=dict(login="y521188"))
                api.side_effect = [[], success, [success]]
                self.assertTrue(ci.publish(self.base, self.head))
                self.assertTrue(ci.publish(self.base, self.head))
                self.assertEqual(sum("POST" in c.args for c in api.call_args_list), 1)
                self.assertIn("description=" + self.status["description"], api.call_args_list[1].args)
