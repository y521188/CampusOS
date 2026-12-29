"""Plan related owner PRs as one local test tree. Each actual revision still passes its own gates."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import deliver
import merge_queue as q
from check import assess, checks, git, layers, queueable, require
from queue_io import fetch


def forecast(base, items):
    parent = base
    steps = []
    levels = ["docs", "test", "full"]
    level = 0
    for number, head in items:
        q.pinned(number, head)
        fetch(q.URL, f"refs/pull/{number}/head")
        require(git("rev-parse", "FETCH_HEAD").strip() == head, "head changed")
        tree = git("merge-tree", "--write-tree", parent, head).strip()
        require(q.SHA.fullmatch(tree), "merge conflict")
        spec, roles, ui = assess(parent, tree, True)
        require(queueable(spec, roles), "invalid delivery type")
        level = max(level, levels.index(checks(spec, roles)))
        steps.append((number, head, tree, ui))
        # Squash has exactly one parent. This local object never updates any ref.
        parent = git("-c", "user.name=preview", "-c", "user.email=preview",
                     "commit-tree", tree, "-p", parent, "-m", "batch preview").strip()
        print(f"#{number} head={head} tree={tree} visible={ui}", flush=True)
    layers(parent)
    print("Combined commit", parent, "tree", steps[-1][2], "plan", levels[level], flush=True)
    return steps


def authorize(steps, verified, accepted):
    require(verified == steps[-1][2], "combined tree changed")
    pins = {n: t for n, _, t, ui in steps if ui}
    require(all(pins.get(n) == t for n, t in accepted.items()), "unexpected optional tree pin")


def land(step, base):
    number, head, tree, _ = step
    q.pinned(number, head)
    require(q.tip() == base and git("merge-tree", "--write-tree", base, head).strip() == tree,
            "plan changed")
    deliver.protection()

    def checked(n, h, b):
        require((n, b) == (number, base) and git("rev-parse", h + "^{tree}").strip() == tree,
                "candidate changed")
        deliver.finish(n, h, b)

    sha, _ = q.process(number, head, base, None, None, checked)
    # q.current also checks the exact head and sole parent of the real squash.
    require(q.api("git/commits/" + sha)["tree"]["sha"] == tree, "squash changed")
    deliver.verify(sha, started=True)
    return sha


def run(base, steps):
    common = Path(git("rev-parse", "--git-common-dir").strip())
    builds = []
    with ThreadPoolExecutor(max_workers=3) as pool:
        try:
            with q.queue_lock(common):
                require(not (common / "campus-queue.json").exists()
                        and not any((common / "campus-ready").glob("*=*")), "another queue is active")
                for step in steps:
                    for job in builds:
                        if job.done():
                            job.result()
                    base = land(step, base)
                    builds.append(pool.submit(deliver.verify, base, dispatch=False))
        finally:
            for job in builds:
                job.result()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("base")
    parser.add_argument("items", nargs="+")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--plan", action="store_true")
    mode.add_argument("--verified-tree")
    parser.add_argument("--accepted", action="append", default=[], help=argparse.SUPPRESS)
    args = parser.parse_args()
    require(q.SHA.fullmatch(args.base) and git("rev-parse", "HEAD").strip() == args.base == q.tip()
            and not git("status", "--porcelain"), "use clean latest main")
    steps = forecast(args.base, q.plan(args.items))
    if args.plan:
        require(not args.accepted, "unexpected tree pins for planning")
        return
    accepted = dict(q.plan(args.accepted)) if args.accepted else {}
    authorize(steps, args.verified_tree, accepted)
    run(args.base, steps)


if __name__ == "__main__":
    from check import require_review_phase
    require_review_phase()
    main()
