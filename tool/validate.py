"""Local development checks. Run only in a test workspace, never on the signing host."""
import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import posixpath
import re
import subprocess
import sys
import time

from check import assess, checks, git, layers, require


@contextmanager
def timed(stage):
    start = time.monotonic()
    state = "failed"
    try:
        yield
        state = "passed"
    finally:
        print(f"timing {stage} {state} {time.monotonic()-start:.1f}s", flush=True)


def snapshot():
    require(not git("rev-parse", "--show-prefix").strip(), "start at repository root")
    require(not git("diff", "--name-only", "--") and
            not git("ls-files", "--others", "--exclude-standard"),
            "stage all changes before testing")
    return git("write-tree").strip()


def impacted(files, sources):
    """Reverse Dart imports, including tests importing helpers. Empty means run all."""
    if not files or not set(files) <= sources.keys():
        return []
    users = {name: set() for name in sources}
    for name, text in sources.items():
        # Native fixtures embed Kotlin imports without Dart string literals.
        text = re.sub(r"(?m)^import \w+(?:\.[\w*]+)+(?: as \w+)?\r?$", "", text)
        for directive in re.finditer(r"""(?m)\b(?:import|export)(?=[\s/'"])|^\s*part\b""", text):
            match = re.match(r"""\s*['"]([\w./:-]+)['"](?:\s+(?:as|show|hide)\s+[\w, ]+)?\s*;""",
                             text[directive.end():])
            if not match or directive.group().strip() == "part":
                return []
            uri = match[1]
            if uri.startswith("package:campusos/"):
                path = "lib/" + uri.split("/", 1)[1]
            elif uri.startswith(("dart:", "package:")):
                continue
            else:
                path = posixpath.join(posixpath.dirname(name), uri)
            path = posixpath.normpath(path)
            if path not in users:
                return []
            users[path].add(name)
    tests = set()
    for root in files:
        pending, seen = [root], set()
        while pending:
            node = pending.pop()
            if node not in seen:
                seen.add(node)
                pending.extend(users[node] - seen)
        related = {p for p in seen if re.fullmatch(r"test/[\w/]+_test\.dart", p)}
        if not related:
            return []
        tests.update(related)
    return sorted(tests)


def plan(mode, base, tree, also):
    if mode == "combined":
        require(base == tree == git("rev-parse", "HEAD^{tree}").strip(), "wrong combined tree")
        layers(tree)
        return "full", []
    commit = git("rev-parse", "--verify", "--end-of-options", base + "^{commit}").strip()
    git("merge-base", "--is-ancestor", commit, "HEAD")
    spec, roles, _ = assess(commit, tree, True)
    layers(tree)
    level = checks(spec, roles)
    if level == "docs":
        git("diff", "--check", commit, tree, "--")
    if mode != "repair" or level != "test":
        return level, []
    sources = {p: Path(p).read_text(encoding="utf8")
               for p in git("ls-files", "-z", "--", "lib", "test").split("\0") if p.endswith(".dart")}
    require(all(re.fullmatch(r"test/[\w/]+_test\.dart", p) and p in sources for p in also),
            "unknown regression test")
    selected = impacted(spec["files"], sources)
    return level, sorted(set(selected).union(also)) if selected else []


def run(stage, *cmd):
    with timed(stage):
        subprocess.run(cmd, check=True)


def validate(mode, base, also):
    require(not also or mode == "repair", "extra tests are only for repair")
    with timed("plan"):
        tree = snapshot()
        level, tests = plan(mode, base, tree, also)
    print(f"{mode} tree={tree} level={level} tests={len(tests) or ('none' if level == 'docs' else 'all')}",
          flush=True)
    if level != "docs":
        suffix = ".bat" if os.name == "nt" else ""
        run("policy", sys.executable, "-B", "tool/test_check.py")
        run("deps", "flutter" + suffix, "pub", "get", "--enforce-lockfile")
        run("analysis", "dart" + suffix, "analyze")
        run("targeted" if tests else "regression", "flutter" + suffix, "test", "--no-pub",
            "--concurrency=2", *tests)
        if level == "full":
            run("android", sys.executable, "-B", "tool/android_compile.py")
    require(snapshot() == tree, "workspace changed during validation")
    if mode == "repair":
        print("Intermediate only. Run final before submitting.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["repair", "final", "combined"])
    parser.add_argument("base", help="PR base commit, or exact tree for combined")
    parser.add_argument("--also", action="append", default=[], help="additional regression test path")
    args = parser.parse_args()
    with timed(args.mode):
        validate(args.mode, args.base, args.also)
