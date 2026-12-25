"""Run from trusted main. Only GitHub synchronizes candidates or merges into main."""
import json
from contextlib import contextmanager
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

from check import git, require
from local_review import REPO
from queue_io import fetch, read_output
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
    command = ["gh", "api", f"repos/{REPO}/{path}", *args]
    if args:  # Never blindly replay an update after losing the response.
        return json.loads(subprocess.check_output(command, timeout=60))
    return json.loads(read_output(command))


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


def preflight(number, head, base, directory, cached=None):
    tree = git("merge-tree", "--write-tree", base, head).strip()
    require(SHA.fullmatch(tree), "conflict")
    # The trusted tools, baseline tree and merged tree must match byte for byte.
    key = (number, head, git("rev-parse", base + "^{tree}").strip(), tree,
           git("-C", directory, "rev-parse", "HEAD:tool").strip())
    if cached != key:
        subprocess.run([sys.executable, "-B", "tool/check.py", "--plan", base, tree],
                       cwd=directory, check=True, timeout=180)
    else:
        print(f"Reused tree checks for #{number}", flush=True)
    return key


def preview(item, predecessor, directory):
    number, head = item
    try:
        pinned(number, head)
        # Do not touch FETCH_HEAD while the current reviewer is fetching refs.
        read_output(["git", "fetch", "--no-write-fetch-head", "--no-tags",
                     "--no-recurse-submodules", URL, f"refs/pull/{number}/head"])
        pinned(number, head)
        result = preflight(number, head, predecessor, directory)
        print(f"Preflight passed for #{number}", flush=True)
        return result
    except (ValueError, OSError, subprocess.SubprocessError):
        print(f"Preflight unavailable for #{number}; recheck at queue front", flush=True)
        return None


def prepare(number, head, base, directory, cached):
    fetch(URL, f"refs/pull/{number}/head")
    require(git("rev-parse", "FETCH_HEAD").strip() == head, "head changed")
    tree = preflight(number, head, base, directory, cached)[3]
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
    if not pr["merged"] and tip() != base:
        # The authorized squash may have landed between the two reads.
        pr = pull(number)
        require(pr["merged"] and pr["head"]["sha"] == head, "unexpected main")
    if pr["merged"]:
        require(tip() == pr["merge_commit_sha"], "main advanced outside this queue")
        result = api("git/commits/" + pr["merge_commit_sha"])
        require([p["sha"] for p in result["parents"]] == [base]
                and result["tree"]["sha"] == git("rev-parse", head + "^{tree}").strip(),
                "unexpected merge result")
    else:
        require(pr["base"]["sha"] == base, "PR baseline changed")
    return pr


def check_verify(checks):
    # A replacement run can cancel an older build for the very same commit.
    builds = [c for c in checks if c["name"] == "CampusOS / verify"
              and (c.get("app") or {}).get("id") == 15368]
    if builds:
        latest = max(builds, key=lambda c: c["id"])
        require(latest["conclusion"] in (None, "success"), "verify failed")


def wait(number, head, base, finish=None):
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
        if status == "clean" and finish:
            finish(number, head, base)
            finish = None  # never replay a write
        if status == "blocked":
            check_verify(api(f"commits/{head}/check-runs?per_page=100")["check_runs"])
            signed = api(f"commits/{head}/status")["statuses"]
            require(not any(s["context"] == "CampusOS / signed review" and s["state"] in
                            {"failure", "error"} for s in signed), "review failed")
        time.sleep(5 if status == "clean" else 12)
    raise TimeoutError("merge pending")


def process(number, head, base, following, cached, finish=None):
    pinned(number, head)
    require(tip() == base, "unexpected main")
    print(f"Preparing #{number} on {base}", flush=True)
    fetch(URL, "refs/heads/main")
    require(git("rev-parse", "FETCH_HEAD").strip() == base, "main moved")
    with tempfile.TemporaryDirectory() as root:
        directory = str(Path(root, "main"))
        git("worktree", "add", "--detach", directory, base)
        try:
            head = prepare(number, head, base, directory, cached)
            fetch(URL, f"refs/pull/{number}/head")
            require(git("rev-parse", "FETCH_HEAD").strip() == head, "head changed")
            with ThreadPoolExecutor(max_workers=1) as pool:
                pending = pool.submit(preview, following, head, directory) if following else None
                if not current(number, head, base)["merged"] and not already_posted(number, head, base):
                    subprocess.run([sys.executable, "-B", "tool/local_review.py", str(number)],
                                   cwd=directory, check=True, env=dict(os.environ, CAMPUS_QUEUE_HEAD=head))
                merged = wait(number, head, base, finish)
                return merged, pending.result() if pending else None
        finally:
            git("worktree", "remove", directory)


def checkpoint(path, args, index, base):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps([args, index, base]), encoding="ascii")
    os.replace(tmp, path)


def recover(path, args, items, live):
    saved, index, base = json.loads(path.read_text(encoding="ascii"))
    require(saved == args and type(index) is int and 0 <= index < len(items)
            and SHA.fullmatch(base), "wrong queue checkpoint")
    number, head = items[index]
    pr = pull(number)
    actual = pr["head"]["sha"]
    fetch(URL, f"refs/pull/{number}/head")
    require(git("rev-parse", "FETCH_HEAD").strip() == actual, "changed while resuming")
    if actual != head:
        # A previous update-branch may have succeeded despite a lost response.
        tree = git("merge-tree", "--write-tree", base, head).strip()
        synchronized(api("git/commits/" + actual), head, base, tree)
    if pr["merged"]:
        require(current(number, actual, base)["merge_commit_sha"] == live, "unexpected merge")
        return index + 1
    require(live == base, "main changed while stopped")
    items[index] = (number, actual)
    return index


@contextmanager
def queue_lock(common):
    with (common / "campus-queue.lock").open("a+b") as lock:
        if os.name == "nt":
            import msvcrt
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


def run(args):
    resume = args[:1] == ["--resume"]
    if resume:
        args = args[1:]
    items = plan(args)
    base = git("rev-parse", "HEAD").strip()
    require(not git("status", "--porcelain") and base == tip(),
            "start from clean latest main")
    common = Path(git("rev-parse", "--git-common-dir").strip())
    with queue_lock(common):
        state = common / "campus-queue.json"
        start = recover(state, args, items, base) if resume else 0
        cached = None
        for index in range(start, len(items)):
            number, head = items[index]
            checkpoint(state, args, index, base)
            following = items[index + 1] if index + 1 < len(items) else None
            base, cached = process(number, head, base, following, cached)
        state.unlink(missing_ok=True)


if __name__ == "__main__":
    run(sys.argv[1:])
