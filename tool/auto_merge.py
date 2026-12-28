"""Run only from the trusted default branch after the Android PR workflow."""
import json
import os
from pathlib import Path
import subprocess
import time

import merge_queue as q
from check import require


def candidate(event):
    run = event["workflow_run"]
    if (event["repository"]["full_name"] != q.REPO or
            run.get("event") != "pull_request" or run.get("conclusion") != "success" or
            run.get("path") != ".github/workflows/ci.yml" or
            (run.get("head_repository") or {}).get("id") != event["repository"]["id"] or
            len(run["pull_requests"]) != 1):
        return None
    ref = run["pull_requests"][0]
    head, base = ref["head"]["sha"], ref["base"]["sha"]
    if (ref["base"]["ref"] != "main" or run["head_sha"] != head or
            not q.SHA.fullmatch(head) or not q.SHA.fullmatch(base)):
        return None
    return int(ref["number"]), head, base


def land(event):
    item = candidate(event)
    if not item:
        return
    number, head, base = item
    run_id = int(event["workflow_run"]["id"])
    jobs = q.api(f"actions/runs/{run_id}/jobs?filter=latest")["jobs"]
    require(any(j["name"] == "CampusOS / verify" and j["conclusion"] == "success"
                and j["head_sha"] == head for j in jobs), "no successful verification")
    for _ in range(20):
        pr = q.api(f"pulls/{number}")
        if (pr["state"] != "open" or pr["draft"] or pr.get("auto_merge") or
                not q.owner_branch(pr, q.REPO) or pr["head"]["sha"] != head or
                pr["base"]["ref"] != "main" or pr["base"]["sha"] != base or
                pr["head"]["ref"] == "main"):
            return
        if pr["mergeable_state"] == "clean":
            break
        if pr["mergeable_state"] not in {"unknown", "blocked"}:
            return
        time.sleep(3)
    else:
        return
    if q.tip() != base:
        return
    # Strict branch protection handles concurrent changes. Never retry a write.
    result = q.api(f"pulls/{number}/merge", "-X", "PUT", "-f", "sha=" + head,
                   "-f", "merge_method=squash")
    require(result["merged"], "squash declined")
    sha = result["sha"]
    require(q.SHA.fullmatch(sha), "missing squash SHA")
    print(f"Merged #{number} {sha}")
    # A merge by GITHUB_TOKEN does not normally trigger push workflows.
    if q.tip() == sha and not q.api(
            f"actions/workflows/ci.yml/runs?branch=main&head_sha={sha}")["workflow_runs"]:
        subprocess.run(["gh", "workflow", "run", "ci.yml", "--ref", "main",
                        "--repo", q.REPO], check=True, timeout=60)


if __name__ == "__main__":
    land(json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf8")))
