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


if __name__ == "__main__":
    raise SystemExit("Signed review retired. Use tool/deliver.py.")
