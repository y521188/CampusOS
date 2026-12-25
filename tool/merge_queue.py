"""Run from trusted main. Only GitHub synchronizes candidates or merges into main."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

from check import git, require
from local_review import REPO
from review import owner_branch

URL = "https://github.com/" + REPO + ".git"
SHA = re.compile("[0-9a-f]{40}")


def plan(args):
    items = []
    for item in args:
        match = re.fullmatch(r"([1-9][0-9]*)=([0-9a-f]{40})", item)
        require(match, "expected PR=full-head-SHA")
        items.append((int(match[1]), match[2]))
    require(items and len(dict(items)) == len(items), "empty or duplicate PR list")
    return items


def api(path, *args):
    return json.loads(subprocess.check_output(
        ["gh", "api", f"repos/{REPO}/{path}", *args], timeout=60))


def pull(number):
    pr = api(f"pulls/{number}")
    require(pr["number"] == number and owner_branch(pr, REPO) and not pr["draft"]
            and pr["base"]["ref"] == "main" and pr["head"]["ref"] != "main"
            and SHA.fullmatch(pr["head"]["sha"]), "ineligible PR")
    require(pr["state"] == "open" or pr["merged"], "closed without merge")
    return pr


def tip():
    sha = api("branches/main")["commit"]["sha"]
    require(SHA.fullmatch(sha), "bad main")
    return sha


def synchronized(commit, head, base, tree):
    require([p["sha"] for p in commit["parents"]] == [head, base]
            and commit["tree"]["sha"] == tree, "unexpected update")


def pinned(number, head):
    pr = pull(number)
    require(not pr["merged"] and pr["head"]["sha"] == head, "expected open pinned PR")


def prepare(number, head, base, directory):
    git("fetch", "--no-tags", "--no-recurse-submodules", URL, f"refs/pull/{number}/head")
    require(git("rev-parse", "FETCH_HEAD").strip() == head, "head changed")
    tree = git("merge-tree", "--write-tree", base, head).strip()
    require(SHA.fullmatch(tree), "conflict")
    subprocess.run([sys.executable, "-B", "tool/check.py", "--plan", base, tree],
                   cwd=directory, check=True)
    if git("merge-base", base, head).strip() == base:
        return head
    pinned(number, head)
    require(tip() == base, "main moved")
    api(f"pulls/{number}/update-branch", "-X", "PUT", "-f", "expected_head_sha=" + head)
    for _ in range(30):
        pr = pull(number)
        new = pr["head"]["sha"]
        if new != head:
            synchronized(api("git/commits/" + new), head, base, tree)
            print(f"Updated {number}={new}", flush=True)
            return new
        time.sleep(3)
    raise TimeoutError("check updated branch before resuming")


def already_posted(number, head, base):
    # Presence only suppresses duplicate billing. Only the protected workflow verifies votes.
    prefix = "/agent-v1 " + json.dumps([REPO, number, head, base], separators=(",", ":"))[:-1] + ","
    for page in range(1, 21):
        comments = api(f"issues/{number}/comments?per_page=100&page={page}")
        if any((c.get("user") or {}).get("login") == REPO.split("/")[0]
               and c["body"].startswith(prefix) for c in comments):
            return True
        if len(comments) < 100:
            return False
    raise ValueError("too many comments")


def current(number, head, base):
    pr = pull(number)
    require(pr["head"]["sha"] == head, "PR changed")
    if pr["merged"]:
        require(tip() == pr["merge_commit_sha"], "main advanced outside this queue")
        result = api("git/commits/" + pr["merge_commit_sha"])
        require([p["sha"] for p in result["parents"]] == [base]
                and result["tree"]["sha"] == git("rev-parse", head + "^{tree}").strip(),
                "unexpected merge result")
    else:
        require(pr["base"]["sha"] == base and tip() == base, "main or PR baseline changed")
    return pr


def wait(number, head, base):
    deadline = time.monotonic() + 3600
    previous = None
    while time.monotonic() < deadline:
        pr = current(number, head, base)
        if pr["merged"]:
            print(f"Merged #{number}", flush=True)
            return pr["merge_commit_sha"]
        status = pr["mergeable_state"]
        if status != previous:
            print(f"#{number} {status} — waiting for GitHub or owner squash", flush=True)
            previous = status
        require(status not in {"dirty", "behind", "unstable"}, "check conflicts or CI")
        if status == "blocked":
            checks = api(f"commits/{head}/check-runs")["check_runs"]
            require(not any(c["name"] == "CampusOS / verify" and c["conclusion"] in
                            {"failure", "cancelled", "timed_out"} for c in checks), "verify failed")
            signed = api(f"commits/{head}/status")["statuses"]
            require(not any(s["context"] == "CampusOS / signed review" and s["state"] in
                            {"failure", "error"} for s in signed), "review failed")
        time.sleep(20)
    raise TimeoutError("merge pending")


def process(number, head, base):
    pinned(number, head)
    require(tip() == base, "unexpected main")
    print(f"Preparing #{number} on {base}", flush=True)
    git("fetch", "--no-tags", "--no-recurse-submodules", URL, "refs/heads/main")
    require(git("rev-parse", "FETCH_HEAD").strip() == base, "main moved")
    with tempfile.TemporaryDirectory() as root:
        directory = str(Path(root, "main"))
        git("worktree", "add", "--detach", directory, base)
        try:
            head = prepare(number, head, base, directory)
            git("fetch", "--no-tags", "--no-recurse-submodules", URL, f"refs/pull/{number}/head")
            require(git("rev-parse", "FETCH_HEAD").strip() == head, "head changed")
            if not current(number, head, base)["merged"] and not already_posted(number, head, base):
                subprocess.run([sys.executable, "-B", "tool/local_review.py", str(number)],
                               cwd=directory, check=True, env=dict(os.environ, CAMPUS_QUEUE_HEAD=head))
        finally:
            git("worktree", "remove", directory)
    return wait(number, head, base)


def run(args):
    items = plan(args)
    base = git("rev-parse", "HEAD").strip()
    require(not git("status", "--porcelain") and base == tip(),
            "start from clean latest main")
    common = Path(git("rev-parse", "--git-common-dir").strip())
    with (common / "campus-queue.lock").open("a+b") as lock:
        if os.name == "nt":
            import msvcrt
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for number, head in items:
            base = process(number, head, base)


if __name__ == "__main__":
    run(sys.argv[1:])
