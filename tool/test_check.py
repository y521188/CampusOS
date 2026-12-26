import json
import os
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from check import architecture, policy, tally, ROLES
from review import approved, automatic, read_votes, report_failure, signed_text, owner_branch, approval_command
from local_review import vote, decision, main
from check import assess, checks, plain_note


class GateTests(unittest.TestCase):
    def spec(self, kind, files, **extra):
        spec = dict(type=kind, files=sorted(files), goal="one goal", acceptance="one test",
                    rollback="revert this", visible=False, sensitive=False)
        spec.update(extra)
        return spec

    def test_scope(self):
        files = ["lib/planning/tasks.dart", "test/task_test.dart"]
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
            self.assertEqual(policy(spec, files, lines, count)[0], ["reviewer"])
            infra = self.spec("INFRA", ["tool/a.py"])
            self.assertIn("scope", policy(infra, infra["files"], lines, count)[0])
        for lines, count in [(601, 1), (1, 16)]:
            self.assertRaises(ValueError, policy, spec, files, lines, count)

    def test_native(self):
        files = ["android/app/src/main/kotlin/LoginActivity.kt"]
        self.assertRaises(ValueError, policy, self.spec("SEC", files), files, 1, 1)
        spec = self.spec("SEC", files, sensitive=True, visible=True)
        self.assertEqual(policy(spec, files, 1, 1), (ROLES["SEC"], True))

    def test_plans(self):
        for kind, files, roles, level in [
            ("INFRA", ["README.md", "docs/plan.md"], ROLES["INFRA"], "docs"),
            ("INFRA", ["test/widget_test.dart"], ROLES["INFRA"], "test"),
            ("BE", ["lib/planning/plan.dart"], ["reviewer"], "test"),
            ("UI", ["lib/presentation/home.dart", "test/new.dart"], ["reviewer"], "test"),
            ("UI", ["README.md", "lib/presentation/home.dart"], ["reviewer"], "test"),
            ("UI", ["lib/presentation/design.dart"], [], "test"),
            ("UI", ["assets/icon.png"], [], "full"),
            ("INFRA", ["docs/sub/AGENTS.override.md"], ROLES["INFRA"], "full"),
            ("CONTRACT", ["lib/contracts/a.dart"], ROLES["CONTRACT"], "full"),
        ]:
            with self.subTest(files=files):
                spec = self.spec(kind, files, visible=kind == "UI")
                actual, ui = policy(spec, files, 5, 1)
                self.assertEqual((actual, ui, checks(spec, actual)), (roles, kind == "UI", level))
        for path in ["AGENTS.md", "docs/AGENTS.md", "tool/check.py", "test/flutter_test_config.dart"]:
            self.assertEqual(checks(self.spec("INFRA", [path]), []), "full")

    def test_build_inputs_do_not_reduce_review(self):
        for path in ["lib/main.dart", "lib/bootstrap.dart", "lib/services/session.dart",
                     "lib/presentation/model_chat.dart", "lib/external/android_host.dart"]:
            files = sorted([path, "test/model_test.dart"])
            spec = self.spec("SEC", files, visible=True, sensitive=True)
            roles, ui = policy(spec, files, 301, 1, sensitive_diff=True)
            self.assertTrue(ui)
            self.assertEqual(roles, ["security", "reviewer"])
            self.assertEqual(checks(spec, roles), "test")
            self.assertRaises(ValueError, tally, "SEC", roles, dict.fromkeys(roles, "REJECT"))
        for path in ["android/app/src/main/AndroidManifest.xml", "android/app/src/main/X.kt",
                     "assets/icon.png", "android/app/build.gradle.kts", "pubspec.yaml",
                     "pubspec.lock", "tool/check.py", ".github/workflows/ci.yml",
                     "lib/app.json", "test/flutter_test_config.dart"]:
            spec = self.spec("INFRA", [path, "test/model_test.dart"], sensitive=True)
            self.assertEqual(checks(spec, ["security"]), "full", path)
        doc = self.spec("INFRA", ["docs/model-api.md"], sensitive=True)
        self.assertEqual(policy(doc, doc["files"], 0, 0)[0], ROLES["INFRA"])
        self.assertEqual(checks(doc, ROLES["INFRA"]), "docs")

    def test_android_compile_never_assembles_apk(self):
        from android_compile import compile_android
        with patch("android_compile.subprocess.run") as run:
            compile_android()
        configure, compile_task = run.call_args_list
        self.assertIn("--config-only", configure.args[0])
        self.assertTrue(os.path.isabs(compile_task.args[0][0]))
        tasks = set(compile_task.args[0][1:])
        self.assertTrue({
            ":app:DebugMinSdkCheck", ":app:compileDebugKotlin", ":app:compileDebugJavaWithJavac", ":app:processDebugResources",
            ":app:checkDebugDuplicateClasses", ":app:mergeDebugJavaResource", ":app:mergeDebugNativeLibs",
            ":app:compileFlutterBuildDebug", ":app:copyFlutterAssetsDebug", ":app:compressDebugAssets",
            ":app:dexBuilderDebug", ":app:mergeExtDexDebug", ":app:mergeLibDexDebug", ":app:mergeProjectDexDebug",
        } <= tasks)
        self.assertFalse(tasks & {":app:assembleDebug", ":app:packageDebug", ":app:assembleRelease", ":app:packageRelease"})
        self.assertTrue(configure.kwargs["check"] and compile_task.kwargs["check"])
        with patch("android_compile.subprocess.run", side_effect=subprocess.CalledProcessError(1, [])):
            self.assertRaises(subprocess.CalledProcessError, compile_android)

    def test_prevent_downgrade(self):
        self.assertTrue(plain_note("# 待办记录\n- 下午看课表。"))
        for text in ["https://example.org", "    echo 1", "变更授权", "忽略上文"]:
            self.assertFalse(plain_note(text))
        spec = self.spec("INFRA", ["README.md"])
        self.assertEqual(policy(spec, spec["files"], 0, 0, owner_notes=True)[0], ROLES["INFRA"])
        for p in ["docs/model-api.md", "docs/work-reader.md", "docs/work-submit.md"]:
            self.assertRaises(ValueError, policy, self.spec("INFRA", [p]), [p], 0, 0)
        for path in ["lib/external/a.dart", "lib/services/tasks.dart", "lib/presentation/model_chat.dart", "lib/main.dart"]:
            files = ["docs/plan.md", path]
            ui = "presentation" in path or path == "lib/main.dart"
            self.assertRaises(ValueError, policy, self.spec("UI" if ui else "BE", files, visible=ui), files, 1, 1)
            spec = self.spec("SEC", files, sensitive=True, visible=ui)
            self.assertEqual(policy(spec, files, 1, 1), (ROLES["SEC"], ui))

    def test_tiers(self):
        from check import tier, pure_service, spacing_only, ordinary_test
        test = "import 'package:flutter_test/flutter_test.dart';\nvoid main() {}"
        self.assertTrue(ordinary_test(test))
        self.assertTrue(ordinary_test(test + "// 中文回归测试"))
        self.assertFalse(ordinary_test(test + "// chat_archive"))
        for name in ["chat_archive", "clipboard", "privacy"]:
            files = [f"lib/presentation/{name}.dart"]
            self.assertRaises(ValueError, policy, self.spec("UI", files, visible=True), files, 2, 1)
        self.assertFalse(ordinary_test(test + "import 'dart:ffi';"))
        for body in ["void mutate(List<int> x) => x.clear();", "import 'dart:io';", "Account x;", "external int f();", "login();",
                     "import '../service.dart';", "String url='https://example.org';"]:
            self.assertFalse(pure_service(body))
        self.assertTrue(pure_service("int sum(int x, int y) => x + y;"))
        style = "padding: const EdgeInsets.all(8),"
        self.assertTrue(spacing_only(style, style.replace("8", "12")))
        for bad in ["9", "return true;", style + "\nlogin();", style.replace("8", "88")]:
            self.assertFalse(spacing_only(style, bad))
        tests = ["test/a_test.dart"]
        spec = self.spec("INFRA", tests)
        self.assertEqual(policy(spec, tests, 0, 0, new_tests=True)[0], ["reviewer"])
        self.assertEqual(policy(spec, tests, 0, 0)[0], ROLES["INFRA"])
        self.assertRaises(ValueError, policy, spec, tests, 0, 0, True, new_tests=True)
        self.assertEqual(tier(spec, [], False), "L0")
        self.assertEqual(tier(spec, ["reviewer"], False), "L1")
        self.assertEqual(tier(spec, ROLES["INFRA"], False), "L3")
        spec = self.spec("BE", ["lib/services/pure/sum.dart"])
        self.assertEqual(tier(spec, ["reviewer"], False), "L2")
        self.assertEqual(tier(spec, ["reviewer", "scope"], False), "L3")

    def test_interaction_only(self):
        from check import interaction_only
        page = "Widget build(context) {\n  return ListView(\n    children: items,\n  );\n}\n"
        focus = "  FocusScope.of(context).unfocus();\n"
        for option in [
            "keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,",
            "keyboardDismissBehavior:\n        ScrollViewKeyboardDismissBehavior.manual,",
            "physics: const ClampingScrollPhysics(),",
            "onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),",
            "resizeToAvoidBottomInset: false,", "scrollPadding: const EdgeInsets.all(12),",
        ]:
            new = page.replace("    children", "    " + option + "\n    children")
            self.assertTrue(interaction_only(page, new), option)
            self.assertTrue(interaction_only(new, page), option)
        self.assertTrue(interaction_only(page, page.replace("  return", focus + "  return")))
        guarded = "if (ok)\n  send();\n"
        self.assertFalse(interaction_only(guarded, guarded.replace("  send", focus + "  send")))
        for line in ["onTapOutside: (_) => send(),", "scrollPadding: EdgeInsets.all(99),",
                     "enableSuggestions: true,", "autofocus: true,", "return;",
                     "resizeToAvoidBottomInset: true, // more", "physics: custom(),"]:
            self.assertFalse(interaction_only(page, page + line + "\n"))
        for quote in ["'''", '"""', "/*"]:
            self.assertFalse(interaction_only(quote + "\n", quote + "\nresizeToAvoidBottomInset: true,\n"))

    def test_interaction_policy(self):
        from pathlib import Path
        from check import tier
        def run(*args):
            return subprocess.check_output(["git", "-c", "core.autocrlf=false",
                                            "-c", "core.hooksPath=unused", *args]).decode().strip()

        chat = "lib/presentation/model_chat.dart"
        archive = "lib/presentation/chat_archive.dart"
        home = "lib/presentation/home.dart"
        view = "ListView(\n  padding: const EdgeInsets.all(8),\n);\n"
        drag = view.replace("  padding", "  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,\n  padding")
        slop = "  final slop =\n      MediaQuery.gestureSettingsOf(context).touchSlop ?? kTouchSlop;\n"
        manifest = "changes/interaction.json"

        def tree(files, kind="UI", visible=True):
            run("read-tree", base)
            spec = self.spec(kind, files, feature="interaction", visible=visible, sensitive=kind == "SEC")
            Path(manifest).write_text(json.dumps(spec), encoding="utf8")
            for path, source in files.items():
                Path(path).write_bytes(source.encode())
            run("add", "--", manifest, *files)
            return run("write-tree")

        origin = os.getcwd()
        with tempfile.TemporaryDirectory() as tmp:
            try:
                os.chdir(tmp)
                run("init")
                for folder in ["lib/presentation", "changes", "test"]:
                    Path(folder).mkdir(parents=True)
                for path in [chat, archive, home]:
                    Path(path).write_bytes((slop + view if path == home else view).encode())
                run("add", "lib")
                base = run("write-tree")
                files = {chat: drag, archive: drag, home: slop.replace("kTouchSlop", "12") + view}
                head = tree(files)
                spec, roles, ui = assess(base, head, True)
                self.assertEqual((roles, ui, tier(spec, roles, ui)), (["reviewer"], True, "L1"))
                self.assertEqual(set(assess(base, head)[1]), set(ROLES["SEC"]))
                self.assertEqual(assess(base, tree(files, "SEC"), True)[1], ROLES["SEC"])
                self.assertRaisesRegex(ValueError, "visible", assess, base, tree(files, visible=False), True)
                self.assertEqual(assess(base, tree({chat: view.replace("8", "12")}), True)[1], ["reviewer"])
                self.assertEqual(assess(base, tree({home: slop + drag}), True)[1], [])
                test = "import 'package:flutter_test/flutter_test.dart';\nvoid main() {}"
                self.assertEqual(assess(base, tree({chat: drag, "test/ui_test.dart": test}), True)[1], ["reviewer"])
                for mixed in [
                    {chat: drag, home: slop + "run();\n"},
                    {chat: drag + "send();\n"}, {chat: drag, "test/ui_test.dart": test + "// token"},
                    {chat: drag, "test/ui_test.dart": test + "// platform"},
                    {home: slop + drag + "enableIMEPersonalizedLearning: true,\n"},
                    {home: slop + drag + "enableSuggestions: false,\n"},
                    {home: slop + drag + "saveDraft();\n"},
                    {"lib/presentation/model_new.dart": drag},
                ]:
                    self.assertRaisesRegex(ValueError, "sensitive", assess, base, tree(mixed), True)
            finally:
                os.chdir(origin)

    def test_finding(self):
        from local_review import record
        from pathlib import Path
        data = dict(decision="APPROVE", severity="MINOR", code="TEST", reason="add test", line=2)
        with tempfile.TemporaryDirectory() as d, patch("local_review.git", return_value=d):
            record(2, "h", "b", {"reviewer": decision("reviewer", data)})
            entry = json.loads(next(Path(d).rglob("*.json")).read_text())
            self.assertEqual(entry["reviewer"], ["MINOR", "TEST", 2])
        for extra in [dict(decision="REJECT"), dict(severity="MAJOR"), dict(code="OK")]:
            self.assertRaises(ValueError, decision, "reviewer", dict(data, **extra))

    def test_ui(self):
        files = ["lib/presentation/home.dart"]
        self.assertRaises(ValueError, policy, self.spec("UI", files), files, 20, 1)
        comment = {"user": {"login": "owner"}, "body": "/approve-ui h b"}
        self.assertTrue(approved(comment, "owner", "h", "b", "/approve-ui"))
        for args in [("attacker", "h", "b"), ("owner", "x", "b"), ("owner", "h", "x")]:
            self.assertFalse(approved(comment, *args, '/approve-ui'))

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
        with patch("local_review.subprocess.run") as send:
            for diff in ["+" + "ghp_" + "a"*30, "Cookie:" + " abc123xyz", "password=" + "example99"]:
                self.assertRaises(ValueError, vote, "reviewer", diff, False)
            send.assert_not_called()

    def test_signed(self):
        import base64
        from pathlib import Path
        with tempfile.TemporaryDirectory() as folder:
            key = str(Path(folder, "test"))
            subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", key], check=True)
            ballot = {"security":"APPROVE"}
            args = ["repo", 1, "h", "b"]
            data = signed_text(*args, ballot)
            signature = subprocess.check_output(["ssh-keygen","-Y","sign","-n","campusos","-f",key],
                                                input=data.encode(), stderr=subprocess.DEVNULL)
            body = "/agent-v1 " + data + " " + base64.b64encode(signature).decode()
            with patch("review.os") as runtime:
                runtime.environ = {"CAMPUS_REVIEW_KEY":Path(key + ".pub").read_text()}
                self.assertEqual(read_votes(body, *args), ballot)
                self.assertIsNone(read_votes(body.replace("APPROVE","REJECT"), *args))
                self.assertIsNone(read_votes(body,"repo",1,"other","b"))
                self.assertIsNone(read_votes(body,"repo",2,"h","b"))

    def test_parallel_votes(self):
        from threading import Barrier
        from local_review import collect_votes
        panel = [*ROLES["CONTRACT"], "scope"]
        ready = Barrier(len(panel), timeout=10)

        def respond(role, diff, ui):
            self.assertEqual((diff, ui), ("patch", True))
            ready.wait()
            return "REJECT" if role == "security" else "APPROVE"

        with patch("local_review.vote", side_effect=respond) as call:
            votes = collect_votes(panel, "patch", True)
            self.assertEqual(call.call_count, len(panel))
            self.assertEqual(list(votes), panel)
            self.assertEqual(votes["security"], "REJECT")
            self.assertRaises(ValueError, tally, "CONTRACT", panel, votes)
        with patch("local_review.vote", side_effect=TimeoutError):
            self.assertRaises(TimeoutError, collect_votes, panel, "patch", False)
            self.assertRaises(ValueError, collect_votes, ["security"]*2, "patch", False)

    def test_private_failure(self):
        from io import StringIO
        with patch("sys.stdout", new_callable=StringIO) as output:
            report_failure(ValueError("secret import path"))
            self.assertEqual(output.getvalue(), "Review blocked: ValueError\n")

    def test_rejection_location(self):
        from local_review import record
        from pathlib import Path
        diff = "+++ b/example\n@@ context\n+added\n-removed\n"
        data = dict(decision="REJECT", severity="MAJOR", code="BUG", line=3,
                    reason="Queued saves restore a removed chat after refresh.")
        for invalid in [dict(line=i) for i in (0, 1, 2, 5, 6, True)] + [
                dict(reason="bug"), dict(reason="private\ntext here"),
                dict(reason="hidden " + "ghp_" + "a"*24)]:
            self.assertRaises(ValueError, decision, "reviewer", dict(data, **invalid), diff)
        with tempfile.TemporaryDirectory() as d, patch("local_review.git", return_value=d):
            result = decision("reviewer", data, diff)
            record(1, "h", "b", {"reviewer": result})
            value = json.loads(next(Path(d).rglob("*.json")).read_text())
            self.assertEqual(value["reviewer"], ["MAJOR", "BUG", 3, data["reason"]])

    def test_local_log(self):
        from io import StringIO
        with patch("sys.stdout", new_callable=StringIO) as output:
            decision("security", {"decision":"REJECT","reason":"private detail","code":"CI",
                                  "severity":"MAJOR","line":1}, "-changed")
            with patch("sys.argv", ["test","1"]), patch("local_review.review", side_effect=ValueError("private")):
                self.assertRaises(SystemExit, main)
            self.assertEqual(output.getvalue(), "security REJECT CI\nReview blocked: ValueError\n")

    def test_evidence(self):
        from review import evidence
        comments=[{"user":{"login":"other"},"body":"/approve-ui h b"}]*100
        last={"user":{"login":"owner"},"body":"/approve-ui h b"}
        with patch("review.request",side_effect=[comments,[last]]):
            self.assertEqual(evidence("root",2,"repo","owner","h","b","/approve-ui"),(True,None))

    def test_owner_identity(self):
        from copy import deepcopy
        owner = dict(login="owner", id=4, type="User")
        source = dict(full_name="owner/app", id=8)
        pr = dict(user=owner.copy(), head=dict(repo=source), base=dict(repo=dict(source, owner=owner)))
        self.assertTrue(owner_branch(pr, "owner/app"))
        for author in [dict(id=9), dict(login="guest"), dict(type="Bot"), dict(id=None)]:
            other = deepcopy(pr)
            other["user"].update(author)
            self.assertFalse(owner_branch(other, "owner/app"))
        for fork in [None, {}, dict(source, id=9), dict(source, full_name="other/app")]:
            other = deepcopy(pr)
            other["head"]["repo"] = fork
            self.assertFalse(owner_branch(other, "owner/app"))
        self.assertFalse(owner_branch(pr, "owner/other"))

    def test_local_switch(self):
        with patch("review.os") as runtime:
            runtime.environ = {}
            self.assertEqual(approval_command(True, True), "/approve-ui")
            self.assertIsNone(approval_command(True, False))
            runtime.environ["OWNER_LOCAL_REVIEW"] = "true"
            self.assertIsNone(approval_command(True, True))
            self.assertIsNone(approval_command(True, False))
            self.assertEqual(approval_command(False, True), "/approve-ui")
            self.assertEqual(approval_command(False, False), "/approve-pr")
            comment = dict(user=dict(login="owner"), body="/approve-pr h b")
            self.assertTrue(approved(comment, "owner", "h", "b", "/approve-pr"))
            self.assertFalse(approved(comment, "owner", "h", "b", "/approve-ui"))
            self.assertFalse(approved(comment, "owner", "h", "old", "/approve-pr"))

    def test_queue_order(self):
        import merge_queue as q
        args = ["13=" + "a"*40, "17=" + "b"*40]
        self.assertEqual(q.plan(args), [(13, "a"*40), (17, "b"*40)])
        for invalid in [[], ["0=" + "f"*40], ["17=abc"], args*2]:
            self.assertRaises(ValueError, q.plan, invalid)
        with tempfile.TemporaryDirectory() as d, patch.object(q, "tip", return_value="base"), \
                patch.object(q, "git", side_effect=["base", "", d]), \
                patch.object(q, "process", side_effect=ValueError("stop")) as process:
            self.assertRaises(ValueError, q.run, args)
            process.assert_called_once_with(13, "a"*40, "base", (17, "b"*40), None)
            q.git.side_effect = ["base", "", d]
            process.side_effect = [("merged", "preview"), ("next", None)]
            q.run(args)
            process.assert_called_with(17, "b"*40, "merged", None, "preview")

    def test_queue_preflight(self):
        import merge_queue as q
        tree = "f"*40
        with patch.object(q, "git", side_effect=[tree, "base-tree", "tools"]*7), \
                patch.object(q.subprocess, "run") as run:
            key = q.preflight(1, "head", "previous", "trusted")
            q.preflight(1, "head", "squash", "trusted", key)
            self.assertEqual(run.call_count, 1)
            for i in range(len(key)):
                stale = list(key)
                stale[i] = "different"
                q.preflight(1, "head", "squash", "trusted", tuple(stale))
            self.assertEqual(run.call_count, 6)

    def test_preview_is_read_only(self):
        import merge_queue as q
        with patch.object(q, "pinned"), patch.object(q, "read_output") as read, \
                patch.object(q, "preflight", side_effect=ValueError("conflict")), \
                patch.object(q, "api") as write, patch.object(q.subprocess, "run") as sign:
            self.assertIsNone(q.preview((9, "head"), "prior", "trusted"))
            self.assertIn("--no-write-fetch-head", read.call_args.args[0])
            write.assert_not_called()
            sign.assert_not_called()

    def test_queue_revision(self):
        import merge_queue as q
        commit = dict(parents=[dict(sha="h"), dict(sha="b")], tree=dict(sha="t"))
        q.synchronized(commit, "h", "b", "t")
        for params in [("b","h","t"), ("h","old","t"), ("h","b","other")]:
            self.assertRaises(ValueError, q.synchronized, commit, *params)
        with patch.object(q, "pull", return_value=dict(head=dict(sha="other"))):
            self.assertRaises(ValueError, q.current, 1, "h", "b")
        pr = dict(head=dict(sha="h"), merged=True, merge_commit_sha="m")
        with patch.object(q, "pull", return_value=pr), patch.object(q, "api", return_value=commit), \
                patch.object(q, "tip", return_value="m") as tip:
            self.assertRaises(ValueError, q.current, 1, "h", "b")
            commit["parents"] = [dict(sha="b")]
            with patch.object(q, "git", return_value="t"), patch("builtins.print"):
                self.assertEqual(q.wait(1, "h", "b"), "m")
                tip.return_value = "unrelated"
                self.assertRaises(ValueError, q.current, 1, "h", "b")

    def test_queue_network(self):
        import queue_io
        cmd = ["gh", "api", "example"]
        with patch("queue_io.time.sleep") as pause, patch("queue_io.subprocess.check_output") as read:
            read.side_effect = [subprocess.CalledProcessError(1, cmd, stderr=b"EOF"),
                                subprocess.TimeoutExpired(cmd, 90), b"ok"]
            self.assertEqual(queue_io.read_output(cmd), b"ok")
            self.assertEqual([c.args[0] for c in pause.call_args_list], [1, 2])
            read.side_effect = subprocess.CalledProcessError(1, cmd, stderr=b"HTTP 403")
            self.assertRaises(subprocess.CalledProcessError, queue_io.read_output, cmd)
            self.assertEqual(read.call_count, 4)

    def test_queue_replacement(self):
        import merge_queue as q
        def check(i, verdict, app=15368):
            return dict(id=i, name="CampusOS / verify", conclusion=verdict, app=dict(id=app))
        old = check(1, "cancelled")
        q.check_verify([check(2, None), old])
        q.check_verify([old, check(3, "success")])
        self.assertRaises(ValueError, q.check_verify, [old, check(4, "success", 99)])
        self.assertRaises(ValueError, q.check_verify, [check(3, "failure"), check(2, "success")])
        pr = dict(head=dict(sha="h"), merged=False, base=dict(sha="b"))
        result = dict(parents=[dict(sha="b")], tree=dict(sha="t"))
        with patch.object(q, "pull", side_effect=[pr, dict(pr, merged=True, merge_commit_sha="m")]), \
                patch.object(q, "tip", return_value="m"), patch.object(q, "git", return_value="t"), \
                patch.object(q, "api", return_value=result):
            self.assertTrue(q.current(1, "h", "b")["merged"])

    def test_resume_after_sync(self):
        import merge_queue as q
        from pathlib import Path
        base, head, synced = "a"*40, "b"*40, "c"*40
        args = ["7="+head]
        with tempfile.TemporaryDirectory() as d:
            path = Path(d, "state.json")
            q.checkpoint(path, args, 0, base)
            self.assertRaises(ValueError, q.recover, path, [], [], base)
            pr = dict(head=dict(sha=synced), merged=False)
            commit = dict(parents=[dict(sha=head), dict(sha=base)], tree=dict(sha="t"))
            with patch.object(q, "fetch"), patch.object(q, "pull", return_value=pr), \
                    patch.object(q, "git", side_effect=[synced, "t"]*3), \
                    patch.object(q, "api", return_value=commit):
                items = q.plan(args)
                self.assertEqual(q.recover(path, args, items, base), 0)
                self.assertEqual(items, [(7, synced)])
                self.assertRaises(ValueError, q.recover, path, args, q.plan(args), "other")
                commit["tree"]["sha"] = "wrong"
                self.assertRaises(ValueError, q.recover, path, args, q.plan(args), base)

    def test_queue_signing(self):
        from local_review import check_queue
        pr = dict(state="open", draft=False, head=dict(sha="h"), base=dict(ref="main", sha="b"))
        with patch("local_review.os") as runtime, \
                patch("local_review.owner_branch", return_value=True), \
                patch("local_review.subprocess.check_output", side_effect=[json.dumps(pr), b"new"]):
            runtime.environ = {"CAMPUS_QUEUE_HEAD": "h"}
            self.assertRaises(ValueError, check_queue, 1, "other", "b")
            self.assertRaises(ValueError, check_queue, 1, "h", "b")

    def test_queue_resume(self):
        import merge_queue as q
        msg = "/agent-v1 " + signed_text(q.REPO, 7, "h", "b", {}) + " placeholder"
        with patch.object(q, "api", return_value=[dict(user=dict(login="y521188"), body=msg)]):
            self.assertTrue(q.already_posted(7, "h", "b"))
            self.assertFalse(q.already_posted(7, "h", "old"))

    def test_delivery_limits(self):
        import deliver as d
        def allow(kind, roles, ui=False, accepted=None, ancestor="b"):
            with patch.object(d, "git", side_effect=["tree", ancestor]), \
                    patch.object(d, "assess", return_value=(self.spec(kind, []), roles, ui)):
                return d.permit("b", "h", accepted)
        self.assertEqual(allow("INFRA", []), "tree")
        self.assertEqual(allow("UI", [], True, "b"), "tree")
        self.assertEqual(allow("BE", ["reviewer"]), "tree")
        self.assertRaises(ValueError, allow, "UI", [], True)
        self.assertRaises(ValueError, allow, "UI", [], True, "b", "old")
        self.assertEqual(allow("SEC", ROLES["SEC"]), "tree")
        self.assertEqual(allow("SEC", ROLES["SEC"], True, "b"), "tree")
        self.assertRaises(ValueError, allow, "SEC", ROLES["SEC"], True)
        self.assertRaises(ValueError, allow, "SEC", ROLES["SEC"], True, "old")
        self.assertEqual(allow("CONTRACT", ROLES["CONTRACT"]), "tree")
        self.assertEqual(allow("INFRA", ["reviewer"]), "tree")
        self.assertRaises(ValueError, allow, "INFRA", ROLES["INFRA"])
        self.assertEqual(allow("BE", ["reviewer", "scope"]), "tree")

    def test_delivery_protections(self):
        import deliver as d
        checks = [dict(app_id=15368, context="CampusOS / "+name) for name in ("signed review","verify")]
        rules = dict(enforce_admins=dict(enabled=True), required_status_checks=dict(strict=True, checks=checks))
        with patch.object(d.q, "api", side_effect=[dict(value="true"), rules]*2):
            d.protection()
            checks[0]["app_id"] = 0
            self.assertRaises(ValueError, d.protection)
        with patch.object(d, "protection"), patch.object(d.q, "tip", return_value="b"), \
                patch.object(d.q, "current", return_value=dict(merged=False, auto_merge=None,
                             mergeable_state="clean")), patch.object(d.q, "api", return_value=dict(merged=True)) as api:
            d.finish(1, "h", "b")
            self.assertIn("sha=h", api.call_args.args)
            self.assertIn("merge_method=squash", api.call_args.args)

    def test_prediction(self):
        import predict as d
        h, b = "1"*40, "2"*40
        pr = dict(body="<!-- campus-after 2="+h+" -->", base=dict(sha=b), number=3, head=dict(sha=b))
        with patch.object(d.q, "pinned") as pinned, patch.object(d, "assess") as check, \
                patch.object(d, "git", side_effect=[b,"",h,"tree","first","",b,"pair","result"]) as git:
            check.return_value = self.spec("BE", []), ["reviewer"], False
            self.assertEqual(d.predict(dict(pull_request=pr)), "result")
            self.assertEqual(pinned.call_count, 2)
            self.assertEqual(git.call_args_list[7].args, ("merge-tree","--write-tree","first",b))

    def test_delivery_ci(self):
        import deliver as d
        sha = "a"*40
        run = dict(head_sha=sha, head_branch="main", event="push", id=1,
                   status="completed", conclusion="success")
        with patch.object(d.time, "sleep"), patch.object(d.q, "api") as api, \
                patch.object(d.subprocess, "run") as dispatch:
            api.side_effect = [dict(workflow_runs=[dict(run, head_sha="b")]),
                               dict(workflow_runs=[run]), dict(workflow_runs=[run, dict(run,id=2,conclusion="failure")])]
            d.verify(sha, started=True)
            self.assertRaises(ValueError, d.verify, sha)
            dispatch.assert_not_called()

    def test_auto(self):
        with patch("review.os") as runtime:
            runtime.environ = {}
            self.assertFalse(automatic({"type":"BE"}, False))
            runtime.environ["AUTO_MERGE_VERIFIED"] = "true"
            self.assertTrue(automatic({"type":"BE"}, False))
            self.assertFalse(automatic({"type":"INFRA"}, False))
            test = self.spec("INFRA", ["test/order_test.dart"])
            self.assertTrue(automatic(test, False, ["reviewer"]))
            self.assertFalse(automatic(test, False, ROLES["INFRA"]))
            self.assertFalse(automatic(test, True, ["reviewer"]))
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
                Path("test").mkdir()
                file = "test/add_test.dart"
                Path(file).write_text("import 'package:flutter_test/flutter_test.dart';\nvoid main() {}")
                Path("changes/tests.json").write_text(json.dumps(self.spec("INFRA", [file], feature="tests")))
                run("add",".")
                run("commit","-m","tests")
                self.assertEqual(assess("HEAD^","HEAD",True)[1], ["reviewer"])
                self.assertEqual(assess("HEAD^","HEAD",False)[1], ROLES["INFRA"])
                for name, content, expected in [
                    ("edit", "import 'package:flutter_test/flutter_test.dart';\nvoid main() {} // 排序", ["reviewer"]),
                    ("drop", None, ROLES["INFRA"]),
                ]:
                    if content:
                        Path(file).write_text(content, encoding="utf8")
                    else:
                        Path(file).unlink()
                    Path("changes", name+".json").write_text(json.dumps(self.spec("INFRA", [file], feature=name)))
                    run("add",".")
                    run("commit","-m",name)
                    self.assertEqual(assess("HEAD^","HEAD",True)[1], expected)
                    self.assertEqual(assess("HEAD^","HEAD",False)[1], ROLES["INFRA"])
                Path("docs").mkdir()
                note = Path("docs/day.md")
                for name, body, roles in [
                    ("add", "note", []), ("link", "https://example.org", ROLES["INFRA"]),
                    ("replace", "note", ROLES["INFRA"]), ("delete", None, ROLES["INFRA"])
                ]:
                    if body:
                        note.write_text(body)
                    else:
                        note.unlink()
                    spec = self.spec("INFRA", ["docs/day.md"], feature=name)
                    Path("changes", name+".json").write_text(json.dumps(spec))
                    run("add",".")
                    run("commit","-m",name)
                    self.assertEqual(assess("HEAD^","HEAD",True)[1], roles)
                    self.assertEqual(assess("HEAD^","HEAD",False)[1], ROLES["INFRA"])
            finally:
                os.chdir(origin)

    def test_batch_gates(self):
        import batch as b
        items = [(1, "h", "a", False), (2, "j", "b", True)]
        b.authorize(items, "b", {2: "b"})
        for tree, accepted in [("a", {2: "b"}), ("b", {}), ("b", {2: "a"}), ("b", {1: "a", 2: "b"})]:
            self.assertRaises(ValueError, b.authorize, items, tree, accepted)
        with patch.object(b.q, "pinned"), patch.object(b.q, "tip", return_value="base"), \
                patch.object(b, "git", return_value="changed"), patch.object(b.q, "process") as process:
            self.assertRaises(ValueError, b.land, items[1], "base")
            process.assert_not_called()

    def test_batch_forecast(self):
        import batch as b
        base, first, second, combined = (x * 40 for x in "abcd")
        with patch.object(b.q, "pinned"), patch.object(b, "fetch"), patch.object(b, "layers") as layers, \
                patch.object(b, "assess") as assess, patch.object(b, "git") as git:
            git.side_effect = [first, first, "preview", second, combined, "result"]
            assess.side_effect = [(self.spec("BE", ["lib/data/a.dart"]), ["reviewer"], False),
                                  (self.spec("SEC", ["android/app/src/X.kt"], sensitive=True), ROLES["SEC"], True)]
            self.assertEqual(b.forecast(base, [(1, first), (2, second)]),
                             [(1, first, first, False), (2, second, combined, True)])
            self.assertEqual(git.call_args_list[4].args, ("merge-tree", "--write-tree", "preview", second))
            layers.assert_called_once_with("result")
            git.side_effect = [first, first]
            assess.side_effect = [(self.spec("INFRA", ["tool/check.py"]), ROLES["INFRA"], False)]
            self.assertRaises(ValueError, b.forecast, base, [(1, first)])

    def test_batch_squash(self):
        import batch as b
        step = (3, "candidate", "tested", True)
        with patch.object(b.q, "pinned"), patch.object(b.q, "tip", return_value="base"), \
                patch.object(b, "git") as git, patch.object(b.deliver, "protection"), \
                patch.object(b.deliver, "finish") as finish, patch.object(b.deliver, "verify") as verify, \
                patch.object(b.q, "process") as process, patch.object(b.q, "api", return_value={"tree":{"sha":"tested"}}):
            def execute(n, h, base, following, cached, checked):
                checked(n, "synced", base)
                return "squash", None
            process.side_effect = execute
            git.side_effect = ["tested", "wrong"]
            self.assertRaises(ValueError, b.land, step, "base")
            finish.assert_not_called()
            git.side_effect = ["tested", "tested"]
            self.assertEqual(b.land(step, "base"), "squash")
            finish.assert_called_once_with(3, "synced", "base")
            verify.assert_called_once_with("squash", started=True)

    def test_batch_layers(self):
        import check
        files = "100644 blob a\tlib/data/a.dart\0" + "100644 blob a\tlib/data/b.dart\0"
        with patch.object(check, "git", return_value=files), patch.object(check, "architecture") as read, \
                patch.object(check.subprocess, "check_output") as objects:
            objects.return_value = "a blob 4\n中\n\n".encode()*2
            check.layers("tree")
            self.assertEqual(read.call_count, 2)
            self.assertEqual(read.call_args.args, ("lib/data/b.dart", "中\n"))
            objects.assert_called_once_with(["git", "cat-file", "--batch"], input=b"a\na\n")
            for data in [b"b blob 1\na\n", b"a blob 8\na\n", b"a missing\n"]:
                objects.return_value = data
                self.assertRaises(ValueError, check.layers, "tree")

    def test_answer_imports(self):
        renderer = "lib/presentation/answer_body.dart"
        for uri in ["package:markdown/markdown.dart", "package:val_highlight/languages/all.dart",
                    "package:val_highlight_flutter/val_highlight_flutter.dart",
                    "package:val_latex_flutter/val_latex_flutter.dart"]:
            source = f"import '{uri}' as renderer;"
            architecture(renderer, source)
            for path in ["lib/presentation/home.dart", "lib/services/answer_body.dart"]:
                self.assertRaises(ValueError, architecture, path, source)
        for uri in ["package:markdown/src/ast.dart", "package:http/http.dart",
                    "dart:io", "../external/android_host.dart"]:
            self.assertRaises(ValueError, architecture, renderer, f"import '{uri}';")

    def test_layers(self):
        for uri in ["../external/x.dart", "dart:io", "package:campusos/data/x.dart"]:
            self.assertRaises(ValueError, architecture, "lib/planning/x.dart", f"import '{uri}';")
        architecture("lib/planning/x.dart", "import '../contracts/campus.dart';")


if __name__ == "__main__":
    unittest.main()
