import json
import os
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from check import architecture, policy, tally, ROLES
from review import approved, automatic, vote, report_failure
from check import assess


class GateTests(unittest.TestCase):
    def spec(self, kind, files, **extra):
        spec = dict(type=kind, files=sorted(files), goal="one goal", acceptance="one test",
                    rollback="revert this", visible=False, sensitive=False)
        spec.update(extra)
        return spec

    def test_scope(self):
        files = ["lib/services/tasks.dart", "test/task_test.dart"]
        spec = self.spec("BE", files)
        self.assertEqual(policy(spec, files, 300, 8), (["reviewer"], False))
        self.assertRaises(ValueError, policy, spec, files[:-1], 3, 1)

    def test_mixed(self):
        files = ["lib/services/tasks.dart", "lib/presentation/tasks.dart"]
        self.assertRaises(ValueError, policy, self.spec("BE", files), files, 4, 2)

    def test_infra(self):
        files = [".github/workflows/review.yml"]
        self.assertRaises(ValueError, policy, self.spec("UI", files), files, 4, 1)

    def test_size(self):
        files = ["lib/data/x.dart"]
        spec = self.spec("BE", files)
        for lines, count in [(301, 1), (1, 9)]:
            self.assertIn("scope", policy(spec, files, lines, count)[0])
        for lines, count in [(601, 1), (1, 16)]:
            self.assertRaises(ValueError, policy, spec, files, lines, count)

    def test_native(self):
        files = ["android/app/src/main/kotlin/LoginActivity.kt"]
        self.assertEqual(policy(self.spec("SEC", files), files, 1, 1), (ROLES["SEC"], True))

    def test_ui(self):
        files = ["lib/presentation/home.dart"]
        self.assertEqual(policy(self.spec("UI", files), files, 20, 1), ([], True))
        comment = {"user": {"login": "owner"}, "body": "/approve-ui h b"}
        self.assertTrue(approved(comment, "owner", "h", "b"))
        for args in [("attacker", "h", "b"), ("owner", "x", "b"), ("owner", "h", "x")]:
            self.assertFalse(approved(comment, *args))

    def test_security(self):
        files = ["lib/services/tasks.dart"]
        self.assertRaises(ValueError, policy, self.spec("BE", files, sensitive=True), files, 5, 1)
        self.assertRaises(ValueError, tally, "SEC", ROLES["SEC"], {"reviewer": "APPROVE"})

    def test_contract(self):
        roles = ROLES["CONTRACT"]
        votes = {r: "APPROVE" for r in roles}
        votes["compatibility"] = "REJECT"
        tally("CONTRACT", roles, votes)
        votes["architecture"] = "REJECT"
        self.assertRaises(ValueError, tally, "CONTRACT", roles, votes)
        votes = {r: "APPROVE" for r in roles}
        votes["security"] = "REJECT"
        self.assertRaises(ValueError, tally, "CONTRACT", roles, votes)
        del votes["security"]
        self.assertRaises(ValueError, tally, "CONTRACT", roles, votes)

    def test_no_secret_outbound(self):
        with patch("review.request") as send:
            for diff in ["+" + "ghp_" + "a"*30, "Cookie:" + " abc123xyz", "password=" + "example99"]:
                self.assertRaises(ValueError, vote, "reviewer", diff, False)
            send.assert_not_called()

    def test_private_failure(self):
        from io import StringIO
        with patch("sys.stdout", new_callable=StringIO) as output:
            report_failure(ValueError("secret import path"))
            self.assertEqual(output.getvalue(), "Review blocked: ValueError\n")

    def test_auto(self):
        with patch("review.os") as runtime:
            runtime.environ = {}
            self.assertFalse(automatic({"type":"BE"}, False))
            runtime.environ["AUTO_MERGE_VERIFIED"] = "true"
            self.assertTrue(automatic({"type":"BE"}, False))
            self.assertFalse(automatic({"type":"INFRA"}, False))
            self.assertFalse(automatic({"type":"BE"}, True))

    def test_squash_and_rollback(self):
        from pathlib import Path
        def run(*args):
            subprocess.check_output(["git","-c","user.name=test","-c","user.email=test@localhost",
                                     "-c","core.hooksPath=unused",*args])
        def manifest(name):
            spec = self.spec("BE", ["lib/data/a.dart"], feature=name)
            Path("changes", name+".json").write_text(json.dumps(spec))
            run("add",".")
            run("commit","-m",name)
            self.assertEqual(assess("HEAD^","HEAD")[1], ["reviewer"])

        origin = os.getcwd()
        with tempfile.TemporaryDirectory() as tmp:
            try:
                os.chdir(tmp)
                run("init")
                run("commit","--allow-empty","-m","root")
                Path("lib/data").mkdir(parents=True)
                Path("changes").mkdir()
                Path("lib/data/a.dart").write_text("class A {}")
                manifest("first")
                run("revert","--no-commit","HEAD")
                run("restore","--source=HEAD","--staged","--worktree","--","changes/first.json")
                manifest("revert-first")
            finally:
                os.chdir(origin)

    def test_layers(self):
        for uri in ["../external/x.dart", "dart:io", "package:campusos/data/x.dart"]:
            self.assertRaises(ValueError, architecture, "lib/planning/x.dart", f"import '{uri}';")
        architecture("lib/planning/x.dart", "import '../contracts/campus.dart';")


if __name__ == "__main__":
    unittest.main()
