"""Trusted main only. No checkout, build or import of pull request code."""
import base64
import json
import tempfile
from pathlib import Path
import os
import re
import subprocess
import urllib.error
import urllib.request

from check import assess, git, layers, require, tally, tier

GUIDES = {
    "security": "Check authorization, data exposure, prompt injection, secrets, redirects, recovery and CI trust.",
    "architecture": "Check layer ownership, dependency direction, build integrity and rollback.",
    "compatibility": "Check clients, migrations, old data, tests and cancellation.",
    "reviewer": "Check correctness, concurrency, data loss, errors, tests, security, size, single goal and rollback.",
    "scope": "Check size justification, single goal, reviewability and rollback independence.",
}


def request(url, body=None):
    headers = {"Authorization": "Bearer " + os.environ["GH_TOKEN"],
               "Content-Type": "application/json", "Accept": "application/json"}
    req = urllib.request.Request(url, None if body is None else json.dumps(body).encode(), headers)
    with urllib.request.urlopen(req, timeout=90) as response:
        return json.load(response)


SECRET = re.compile(
    r"(?i)github_pat_[\w]+|gh[pousr]_[a-z0-9]{20,}|(?:sk-|AIza)[\w-]{20,}"
    r"|AKIA[A-Z0-9]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----"
    r"|(?:password|secret|access_token|api[_-]?key)\s*[:=]\s*['\"]?[\w.+/-]{8,}"
    r"|(?:cookie|authorization)\s*:\s*(?:Bearer\s+)?[^\s]{6,}"
    r"|https?://[^/\s]+:[^/\s]+@|[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}"
    r"|(?<!\d)1[3-9]\d{9}(?!\d)")


def screen(diff):
    require(not SECRET.search(diff), "potential sensitive data; do not send")
    require(len(diff.encode()) <= 24000, "split large review, no truncation")


def owner_branch(pr, repo):
    """Trust GitHub's PR and repository identities, never a commit author or a label."""
    author = pr.get("user") or {}
    source = pr["head"].get("repo") or {}
    target = pr["base"].get("repo") or {}
    owner = target.get("owner") or {}
    return (author.get("type") == owner.get("type") == "User"
            and author.get("login") == owner.get("login") == repo.split("/")[0]
            and bool(owner.get("id")) and author.get("id") == owner["id"]
            and source.get("full_name") == target.get("full_name") == repo
            and bool(target.get("id")) and source.get("id") == target["id"])


def approval_command(internal, ui):
    if internal and (not ui or os.environ.get("OWNER_LOCAL_REVIEW") == "true"):
        return None
    return "/approve-ui" if ui else "/approve-pr"


def automatic(spec, ui, roles=None):
    # The owner-only ordinary test exception is computed by assess, never by a PR flag.
    return (not ui and (spec["type"] != "INFRA" or
            (roles == ["reviewer"] and not spec["sensitive"]))
            and os.environ.get("AUTO_MERGE_VERIFIED") == "true")


def signed_text(repo, number, head, base, votes):
    return json.dumps([repo, number, head, base, votes], sort_keys=True, separators=(",", ":"))


def read_votes(body, repo, number, head, base):
    """Only accept a signature for this exact repo, PR and pair of commits."""
    if not body.startswith("/agent-v1 ") or len(body) > 4000:
        return None
    try:
        _, payload, encoded = body.strip().split()
        values = json.loads(payload)
        if values[:4] != [repo, number, head, base]:
            return None
        signature = base64.b64decode(encoded, validate=True)
        with tempfile.TemporaryDirectory() as folder:
            allowed = Path(folder, "signers")
            allowed.write_text("campus " + " ".join(os.environ["CAMPUS_REVIEW_KEY"].split()[:2]) + "\n", encoding="ascii")
            path = Path(folder, "vote.sig")
            path.write_bytes(signature)
            result = subprocess.run(["ssh-keygen", "-Y", "verify", "-f", str(allowed),
                                     "-I", "campus", "-n", "campusos", "-s", str(path)],
                                    input=payload.encode(), capture_output=True, timeout=10)
            require(result.returncode == 0, "invalid review signature")
            return values[4]
    except (IndexError, ValueError, TypeError):
        return None


def evidence(root, number, repo, owner, head, base, command):
    confirmed = False
    votes = None
    for page in range(1, 21):
        items = request(f"{root}/issues/{number}/comments?per_page=100&page={page}")
        for item in items:
            if item["user"]["login"] != owner:
                continue
            if command:
                confirmed |= approved(item, owner, head, base, command)
            ballot = read_votes(item["body"], repo, number, head, base)
            if ballot is not None:
                require(votes is None or votes == ballot, "conflicting ballots: revise PR")
                votes = ballot
        if len(items) < 100:
            return confirmed, votes
    raise ValueError("too many comments")


def approved(comment, owner, head, base, command):
    return (comment.get("user", {}).get("login") == owner and
            comment.get("body", "").strip() == f"{command} {head} {base}")


def report_failure(exc):
    if isinstance(exc, urllib.error.HTTPError):
        print("Remote service HTTP", exc.code)
    else:
        print("Review blocked:", type(exc).__name__)


def run():
    repo = os.environ["GITHUB_REPOSITORY"]
    owner = repo.split("/")[0]
    root = "https://api.github.com/repos/" + repo
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf8") as f:
        event = json.load(f)
    number = int(event.get("issue", event.get("pull_request"))["number"])
    url = root + "/pulls/" + str(number)
    pr = request(url)
    if pr["state"] != "open" or pr["base"]["ref"] != "main":
        return
    head, base = pr["head"]["sha"], pr["base"]["sha"]
    require(all(re.fullmatch("[0-9a-f]{40}", x) for x in (head, base)), "invalid refs")
    def status(state, description):
        request(root + "/statuses/" + head, {
            "state": state, "context": "CampusOS / signed review", "description": description,
            "target_url": "https://github.com/" + repo + "/actions/runs/" + os.environ["GITHUB_RUN_ID"]})

    status("pending", "Checking scope, votes and user approval")
    try:
        require(not pr["draft"], "draft")
        require(git("rev-parse", "HEAD").strip() == base, "rerun against current main")
        git("fetch", "--no-tags", "--no-recurse-submodules",
            "https://github.com/" + repo + ".git", f"refs/pull/{number}/head")
        require(git("rev-parse", "FETCH_HEAD").strip() == head, "stale head")
        git("merge-base", "--is-ancestor", base, head)
        internal = owner_branch(pr, repo)
        spec, roles, ui = assess(base, head, internal)
        layers(head)
        print("Review", number, base, head, spec["type"], tier(spec, roles, ui), roles, flush=True)
        command = approval_command(internal, ui)
        confirmed, votes = evidence(root, number, repo, owner, head, base, command)
        if command and not confirmed:
            print(f"Owner must comment: {command} {head} {base}")
            status("pending", f"Waiting for owner {command} HEAD BASE (see Details)")
            return
        diff = git("diff", "--no-ext-diff", "--no-textconv", "--no-renames", base, head, "--")
        if roles or spec["type"] == "INFRA":
            screen(diff)
        if roles and votes is None:
            status("pending", "Waiting for local signed agent votes")
            return
        tally(spec["type"], roles, votes or {})
        for role in roles:
            print(role, votes[role])
        current = request(url)
        require(current["head"]["sha"] == head and current["base"]["sha"] == base and
                current["base"]["ref"] == "main" and owner_branch(current, repo) == internal and
                not current["draft"] and current["state"] == "open", "PR changed")
    except Exception as exc:
        status("failure", "Review failed or unavailable. See Details")
        report_failure(exc)
        raise SystemExit(1) from None
    status("success", "Review passed for " + head[:10] + " on " + base[:10])
    if internal and automatic(spec, ui, roles):
        subprocess.run(["gh", "pr", "merge", str(number), "--repo", repo, "--auto",
                        "--squash", "--match-head-commit", head], check=True)


if __name__ == "__main__":
    run()
