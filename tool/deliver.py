"""Merge-only owner delivery during the iteration phase. Run from trusted main."""
import argparse
import re

import merge_queue as q
from check import git, require
from merge_queue import REPO


def protection():
    require(q.api("actions/variables/AUTO_MERGE_VERIFIED")["value"] == "true", "auto disabled")
    rules = q.api("branches/main/protection")
    checks = rules["required_status_checks"]
    require(rules["enforce_admins"]["enabled"] and checks["strict"] and
            "CampusOS / verify" in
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


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("head")
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--pr", type=int)
    action.add_argument("--branch")
    parser.add_argument("--accepted-base", help=argparse.SUPPRESS)
    parser.add_argument("--title")
    parser.add_argument("--body")
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    base = git("rev-parse", "HEAD").strip()
    require(q.SHA.fullmatch(args.head) and not git("status", "--porcelain")
            and base == q.tip(), "clean latest main required")
    number = args.pr
    if args.verify:
        require(number and number > 0, "invalid PR")
        pr = q.pull(number)
        require(pr["merged"] and pr["merge_commit_sha"] == args.head, "expected merged PR and squash")
        print("Merged", args.head, "(quality checks deferred)")
        return
    if args.accepted_base:
        require(args.accepted_base == base, "outdated base pin")
    if args.branch:
        require(re.fullmatch(r"[a-z]+/[a-z0-9-]+", args.branch) and args.title and args.body,
                "supply branch, title and body")
        require(q.api("git/ref/heads/" + args.branch)["object"]["sha"] == args.head,
                "push exact branch first")
        pr = q.api("pulls", "-X", "POST", "-f", "head=" + args.branch, "-f", "base=main",
                   "-f", "title=" + args.title, "-f", "body=" + args.body)
        number = pr["number"]
        print(f"https://github.com/{REPO}/pull/{number}", flush=True)
    require(number > 0, "invalid PR")
    # The workflow can finish while we are receiving the PR number.
    pr = q.pull(number)
    require(pr["head"]["sha"] == args.head, "candidate changed")
    if pr["merged"]:
        print("Merged", pr["merge_commit_sha"])
        return
    require(pr["base"]["sha"] == base, "main moved; sync before merging")
    print("Squash", q.wait(number, args.head, base, finish), flush=True)


if __name__ == "__main__":
    main()
