"""Advisory only. Run in the disposable read-only pull_request job."""
import json
import os
import re

import merge_queue as q
from check import assess, git, require, queueable


def predict(event):
    candidate = event["pull_request"]
    match = re.search(r"<!-- campus-after ([1-9][0-9]*=[a-f0-9]{40}) -->", candidate["body"])
    require(match, "no preview")
    previous = q.plan([match[1]])[0]
    base = git("rev-parse", "HEAD").strip()
    require(base == candidate["base"]["sha"] and previous[0] != candidate["number"], "bad pair")
    parent = base
    for number, head in [previous, (candidate["number"], candidate["head"]["sha"])]:
        q.pinned(number, head)
        git("fetch", "--no-tags", "--no-recurse-submodules", q.URL, f"refs/pull/{number}/head")
        require(git("rev-parse", "FETCH_HEAD").strip() == head, "preview outdated")
        tree = git("merge-tree", "--write-tree", parent, head).strip()
        spec, roles, ui = assess(parent, tree, True)
        require(queueable(spec, roles), "engineering change")
        parent = git("-c", "user.name=preview", "-c", "user.email=preview",
                     "commit-tree", tree, "-p", parent, "-m", "preview").strip()
    return parent


if __name__ == "__main__":
    from check import require_review_phase
    require_review_phase()
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf8") as f:
        result = predict(json.load(f))
    # No hooks, credentials, cache saves, artifacts, status writes or signing.
    os.environ.pop("GH_TOKEN", None)
    git("-c", "core.hooksPath=/dev/null", "checkout", "--detach", result)
    print("Advisory tree", git("rev-parse", "HEAD^{tree}").strip())
