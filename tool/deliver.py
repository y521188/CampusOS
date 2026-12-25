"""Owner delivery from a clean, trusted main. No candidate programs run locally."""
import argparse
import contextlib
from pathlib import Path
import re
import subprocess
import time

import merge_queue as q
from check import assess, git, require, queueable
from local_review import REPO
from queue_io import fetch


def permit(base, head, accepted):
    tree = git("merge-tree", "--write-tree", base, head).strip()
    spec, roles, ui = assess(base, tree, True)
    require(queueable(spec, roles), "engineering changes need separate manual merge")
    if ui:
        require(accepted == base and git("merge-base", base, head).strip() == base,
                "owner acceptance required for current head and base")
    else:
        require(not accepted, "unexpected UI acceptance")
    return tree


def protection():
    require(q.api("actions/variables/AUTO_MERGE_VERIFIED")["value"] == "true", "auto disabled")
    rules = q.api("branches/main/protection")
    checks = rules["required_status_checks"]
    require(rules["enforce_admins"]["enabled"] and checks["strict"] and
            {"CampusOS / signed review", "CampusOS / verify"} <=
            {c["context"] for c in checks["checks"] if c["app_id"] == 15368}, "unsafe protection")


def finish(number, head, base):
    protection()
    pr = q.current(number, head, base)
    if pr["merged"] or pr["auto_merge"]:
        return
    require(pr["mergeable_state"] == "clean" and q.tip() == base, "not ready")
    result = q.api(f"pulls/{number}/merge", "-X", "PUT", "-f", "sha=" + head,
                   "-f", "merge_method=squash")
    require(result["merged"], "merge declined")


def verify(sha, started=False, dispatch=True):
    require(q.SHA.fullmatch(sha), "invalid squash")
    for tick in range(120):
        runs = q.api(f"actions/workflows/ci.yml/runs?branch=main&head_sha={sha}")["workflow_runs"]
        matches = [r for r in runs if r["head_sha"] == sha and r["head_branch"] == "main"
                   and r["event"] in ("push", "workflow_dispatch")]
        if matches:
            if started:
                return
            latest = max(matches, key=lambda r: r["id"])
            if latest["status"] == "completed":
                require(latest["conclusion"] == "success", "main CI failed")
                print("Verified main", sha, flush=True)
                return
        elif tick == 1 and dispatch:
            # Merges made with the workflow token may produce no push build.
            require(q.tip() == sha, "cannot dispatch for a different main")
            subprocess.run(["gh", "workflow", "run", "ci.yml", "--ref", "main",
                            "--repo", REPO], timeout=60, check=True)
        time.sleep(15)
    raise TimeoutError("main CI pending")


def guarded(number, head, accepted, following, tools):
    base = q.tip()
    fetch(q.URL, "refs/heads/main", f"refs/pull/{number}/head")
    require(tools == git("rev-parse", base + ":tool").strip(),
            "restart from updated trusted main")
    q.pinned(number, head)
    protection()
    tree = permit(base, head, accepted)

    def checked(n, h, b):
        require((n, b) == (number, base) and git("rev-parse", h + "^{tree}").strip() == tree,
                "tree changed")
        permit(b, h, accepted)
        finish(n, h, b)

    sha, _ = q.process(number, head, base, following, None, checked)
    # Reserve a build for this exact squash before allowing main to advance.
    verify(sha, started=True)
    return sha


def enqueue(number, head, accepted, tools):
    common = Path(git("rev-parse", "--git-common-dir").strip())
    folder = common / "campus-ready"
    folder.mkdir(exist_ok=True)
    ticket = folder / f"{time.time_ns()}-{number}={head}"
    ticket.touch(exist_ok=False)
    try:
        for _ in range(1800):
            tickets = sorted(folder.glob("*=*"))
            if tickets[0] == ticket:
                with contextlib.ExitStack() as stack:
                    try:
                        stack.enter_context(q.queue_lock(common))
                    except (BlockingIOError, PermissionError):
                        time.sleep(3)
                        continue
                    require(not (common / "campus-queue.json").exists(), "resume existing queue first")
                    following = q.plan([tickets[1].name.split("-", 1)[1]])[0] if len(tickets) > 1 else None
                    return guarded(number, head, accepted, following, tools)
            time.sleep(3)
        raise TimeoutError("waiting for delivery slot")
    finally:
        ticket.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("head")
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--pr", type=int)
    action.add_argument("--branch")
    parser.add_argument("--accepted-base")
    parser.add_argument("--title")
    parser.add_argument("--body")
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    tools = git("rev-parse", "HEAD:tool").strip()
    require(q.SHA.fullmatch(args.head) and not git("status", "--porcelain")
            and git("rev-parse", "HEAD").strip() == q.tip(), "clean latest main required")
    number = args.pr
    if args.verify:
        require(number and number > 0, "invalid PR")
        pr = q.pull(number)
        require(pr["merged"] and pr["merge_commit_sha"] == args.head, "expected merged PR and squash")
        return verify(args.head)
    if args.accepted_base:
        require(args.accepted_base == q.tip(), "outdated UI acceptance")
    if args.branch:
        require(re.fullmatch(r"[a-z]+/[a-z0-9-]+", args.branch) and args.title and args.body,
                "supply branch, title and body")
        require(q.api("git/ref/heads/" + args.branch)["object"]["sha"] == args.head,
                "push exact branch first")
        pending = sorted((Path(git("rev-parse", "--git-common-dir").strip()) /
                          "campus-ready").glob("*=*"))
        if pending and not args.accepted_base:
            prior = pending[-1].name.split("-", 1)[1]
            q.plan([prior])
            args.body += f"\n\n<!-- campus-after {prior} -->"
        pr = q.api("pulls", "-X", "POST", "-f", "head=" + args.branch, "-f", "base=main",
                   "-f", "title=" + args.title, "-f", "body=" + args.body)
        number = pr["number"]
        print(f"https://github.com/{REPO}/pull/{number}", flush=True)
    require(number > 0, "invalid PR")
    q.pinned(number, args.head)
    verify(enqueue(number, args.head, args.accepted_base, tools), dispatch=False)


if __name__ == "__main__":
    main()
