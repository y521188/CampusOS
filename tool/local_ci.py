"""Run the owner-selected workspace locally. Publishing never executes candidate code."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from check import git, require
import merge_queue as q

CONTEXT = "CampusOS / local tests"


def result_path(base, tree):
    require(q.SHA.fullmatch(base) and q.SHA.fullmatch(tree), "invalid revision")
    return Path.home() / ".cache" / "campusos" / "local-ci-v1" / f"{base}-{tree}.json"


def snapshot():
    require(not git("diff", "--name-only") and not git("ls-files", "--others", "--exclude-standard"),
            "stage all changes before testing")
    return git("write-tree").strip()


def verify_local(base):
    # Local refs and cached SDKs work even if GitHub is unreachable.
    base = git("rev-parse", "--verify", base + "^{commit}").strip()
    tree = snapshot()
    path = result_path(base, tree)
    path.unlink(missing_ok=True)
    python = [sys.executable, "-B"]
    flutter = "flutter.bat" if os.name == "nt" else "flutter"
    dart = "dart.bat" if os.name == "nt" else "dart"
    plan = subprocess.check_output(python + ["tool/check.py", "--plan", base, tree],
                                   encoding="utf8").strip()
    require(plan in ("docs", "test", "full"), "unknown check level")
    # Keep the same Android coverage as the hosted PR workflow.
    if plan == "test" and git("diff", "--name-only", base, tree, "--", "lib"):
        plan = "full"
    commands = []
    if plan != "docs":
        commands.extend([python + ["tool/test_check.py"],
                         [flutter, "pub", "get", "--offline", "--enforce-lockfile"],
                         [dart, "analyze"], [flutter, "test", "--no-pub", "-j", "4"]])
    if plan == "full":
        commands.append(python + ["tool/android_compile.py"])
    for command in commands:
        print("Running", *command, flush=True)
        subprocess.run(command, check=True)
    require(snapshot() == tree, "files changed during tests")
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as tmp:
        json.dump(dict(base=base, tree=tree, plan=plan, repo=q.REPO), tmp)
    os.replace(tmp.name, path)
    print("Passed locally", plan, base, tree, flush=True)


def publish(base, head):
    """From trusted main, after a push and before opening the PR."""
    require(q.SHA.fullmatch(head), "invalid candidate")
    tree = git("rev-parse", head + "^{tree}").strip()
    path = result_path(base, tree)
    if not path.is_file():
        return False  # Existing workflows without local results keep hosted testing.
    data = json.loads(path.read_text(encoding="utf8"))
    require(data.get("plan") in ("docs", "test", "full") and
            data == dict(base=base, tree=tree, plan=data["plan"], repo=q.REPO),
            "wrong local test result")
    require(git("merge-base", base, head).strip() == base and
            git("merge-tree", "--write-tree", base, head).strip() == tree, "sync and retest")
    description = f"v1 {base} {tree}"
    statuses = q.api(f"commits/{head}/statuses?per_page=100")
    prior = next((s for s in statuses if s["context"] == CONTEXT), None)
    if not (prior and prior["state"] == "success" and prior["description"] == description
            and prior["creator"]["login"] == q.REPO.split("/")[0]):
        status = q.api(f"statuses/{head}", "-X", "POST", "-f", "context=" + CONTEXT,
                       "-f", "description=" + description, "-f", "state=success")
        require(status["creator"]["login"] == q.REPO.split("/")[0], "expected owner")
    print("Local checks published for", head, flush=True)
    return True


if __name__ == "__main__":
    from check import require_review_phase
    require_review_phase()
    require(len(sys.argv) <= 2, "usage: python -B tool/local_ci.py [BASE]")
    verify_local(sys.argv[1] if len(sys.argv) == 2 else "origin/main")
