"""Validate a complete PR. Read objects without checking out candidate files."""
import io
import json
import posixpath
import re
import subprocess
import sys

LAYERS = {
    "contracts": set(), "planning": {"contracts"},
    "services": {"contracts", "planning"},
    "external": {"contracts"}, "monitoring": {"contracts"},
    "data": {"contracts"}, "presentation": {"contracts", "services"},
    "bootstrap": {"contracts", "data", "services", "external", "monitoring"},
}
def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def architecture(path, source):
    layer = "bootstrap" if path == "lib/bootstrap.dart" else (
        "presentation" if path == "lib/main.dart" else path.split("/")[1])
    require(layer in LAYERS, "unknown layer " + path)
    source = re.sub(r"/\*.*?\*/", " ", source, flags=re.S)
    for directive, body in re.findall(r"(?m)(?:^|(?<=;))\s*(import|export|part)\b([^;]*);", source):
        require(directive == "import", "exports and parts disabled: " + path)
        match = re.fullmatch(r"""\s*['"]([\w.:/-]+)['"](?:\s+(?:as|show|hide)\s+[\w, ]+)?\s*""", body)
        require(match, "unsupported import: " + path)
        uri = match[1]
        if uri in {"dart:async", "dart:collection", "dart:math", "dart:convert"}:
            continue
        if layer == "presentation" and (uri.startswith("package:flutter/") or uri == "dart:ui"):
            continue
        if path == "lib/presentation/answer_body.dart" and uri in {
            "package:markdown/markdown.dart",
            "package:val_highlight/languages/all.dart",
            "package:val_highlight_flutter/val_highlight_flutter.dart",
            "package:val_latex_flutter/val_latex_flutter.dart",
        }:
            continue
        if path == "lib/external/android_host.dart" and uri == "package:flutter/services.dart":
            continue
        require(":" not in uri or uri.startswith("package:campusos/"), "external import: " + uri)
        target = posixpath.normpath(posixpath.join(posixpath.dirname(path), uri))
        if uri.startswith("package:campusos/"):
            target = posixpath.normpath("lib/" + uri.split("/", 1)[1])
        dest = target.split("/")[1] if target.startswith("lib/") else ""
        if target == "lib/bootstrap.dart" and path == "lib/main.dart":
            continue
        require(dest in LAYERS[layer] | {layer}, f"forbidden: {path} -> {uri}")



ROLES = {"UI": [], "BE": ["reviewer"], "SEC": ["security", "reviewer"],
         "CONTRACT": ["architecture", "security", "compatibility"],
         "INFRA": ["architecture", "security"]}

CI_PLAN_VERSION = 1
PROTECTED = re.compile(
    r"auth|cookie|credential|token|session|portal|secret|login|permission|account|"
    r"password|api[_-]?key|webview|methodchannel|androidhost|model|browser|"
    r"consent|grant|submit|submission|work[_-]?(reader|writer|panel|list)|"
    r"transport|draftsync|syncdraft|writeanswer|fillanswer|回填|交卷|验证码|"
    r"accessibility|gesture|phone_?control|device_?action|privacy|personaldata|chat_?archive|keystore|clipboard|microphone|locationdata|"
    r"隐私|通讯录|个人信息|定位数据|录音|剪贴板|加密|身份认证|"
    r"javascript|dart:io|Process\.|登录|密码|密钥|授权|凭据|提交作业|"
    r"审批|审核|签名|凭证|权限|安全|策略|指令|approv|\breview|security|policy|instruction", re.I)


def git(*args):
    return subprocess.check_output(["git", *args]).decode("utf8")


def scope(path):
    if path.startswith("lib/contracts/"):
        return "CONTRACT"
    if (path.startswith(("assets/", "lib/presentation/", "android/app/src/main/res/"))
            or path == "lib/main.dart"):
        return "UI"
    if path.startswith("android/app/src/"):
        return "SEC"
    if path.startswith("lib/"):
        if (path.startswith(("lib/external/", "lib/services/")) or
                path == "lib/bootstrap.dart" or PROTECTED.search(path)):
            return "SEC"
        return "BE"
    if path.startswith("test/") and path.endswith(".dart") and not path.endswith("/flutter_test_config.dart"):
        return "TEST"
    if path == "README.md" or (re.fullmatch(r"docs/[\w-]+\.md", path) and
            not re.search(r"agent|claude|gemini|skill|instruction", path, re.I)):
        return "DOC"
    return "INFRA"


def pure_service(body):
    # Numeric expression functions only. Even identifiers must be parameters.
    num = r"(?:int|double|num)"
    arg = num + r" [a-z][a-zA-Z]*"
    for line in body.strip().split("\n"):
        m = re.fullmatch(num + r" [a-z][a-zA-Z]*\(("+arg+r"(?:, "+arg+r")*)\) => ([a-zA-Z0-9 +*/%().-]+);", line)
        if not m or ".." in line or "//" in line or "/*" in line:
            return False
        names = [x.split()[1] for x in m[1].split(", ")]
        if not set(re.findall("[a-zA-Z]+", m[2])) <= set(names):
            return False
    return True


def ordinary_test(body):
    imports = r"import 'package:(?:flutter_test/flutter_test|campusos/(?:planning|services/pure)/[a-z_]+)\.dart';"
    rest = re.sub(imports, "", body)
    return ("import 'package:flutter_test/flutter_test.dart';" in body
            and not PROTECTED.search(body) and "://" not in body
            and not re.search(r"import|export|part|external|native|binding|channel|platform|network|asset|file|socket|http|process|isolate|zone|override|ignore|skip|@|\\", rest, re.I))


def spacing_only(before, after):
    old, new = before.splitlines(), after.splitlines()
    if len(old) != len(new) or old == new:
        return False
    style = re.compile(r"(\s*(?:padding|margin): (?:const )?EdgeInsets\.all\()([0-9]{1,2})(\),)")
    for a, b in zip(old, new):
        if a != b:
            x, y = style.fullmatch(a), style.fullmatch(b)
            if not x or not y or x[1] != y[1] or max(int(x[2]), int(y[2])) > 32:
                return False
    return True


def tier(spec, roles, ui):
    if spec["sensitive"] or "security" in roles or "scope" in roles:
        return "L3"
    if spec["type"] == "BE":
        return "L2"
    return "L1" if roles or ui else "L0"


def queueable(spec, roles):
    """Called only on trusted assess() output for a verified owner branch."""
    if spec["type"] == "INFRA":
        return not spec["sensitive"] and roles in ([], ["reviewer"])
    return spec["type"] in {"UI", "BE", "SEC", "CONTRACT"}


def policy(spec, files, lines, count, sensitive_diff=False, owner_notes=False,
           new_tests=False, pure=(), spacing=False):
    kind = spec["type"]
    require(kind in ROLES, "invalid type")
    require(spec["files"] == sorted(files), "files must list the exact sorted PR paths")
    for key in ("goal", "acceptance", "rollback"):
        require(isinstance(spec[key], str) and 5 <= len(spec[key].strip()) <= 500, key)
    require(type(spec["visible"]) is bool and type(spec["sensitive"]) is bool, "use booleans")
    scopes = {"BE" if p in pure else scope(p) for p in files}
    groups = scopes - {"TEST", "DOC"}
    ui = "UI" in groups or spec["visible"] or any(p.startswith("android/app/src/") for p in files)
    require(not ui or spec["visible"], "visible changes must set visible=true")
    protected = any(scope(p) in {"UI", "TEST", "DOC"} and (
        p == "lib/main.dart" or
        (PROTECTED.search(p) and not (spacing and p == "lib/presentation/model_chat.dart"))
        or re.match(r"android/app/src/main/res/(xml|raw)[/-]", p) or
        p.startswith("assets/") and p.lower().endswith((".js", ".html", ".wasm"))) for p in files)
    if "SEC" in groups or protected or sensitive_diff:
        require(spec["sensitive"], "sensitive change must set sensitive=true")
    if groups == {"SEC", "BE"}:
        groups.remove("BE")
    if groups in ({"BE"}, {"UI"}) and spec["sensitive"]:
        groups = {"SEC"}
    require(groups == {kind} or (not groups and kind == "INFRA"), "split unrelated scopes")
    require(not spec["sensitive"] or kind in ("SEC", "CONTRACT", "INFRA"), "security review required")
    require(lines <= 600 and count <= 15, "split PR: >600 lines or >15 production files")
    roles = list(ROLES[kind])
    if (owner_notes and scopes == {"DOC"} and "README.md" not in files
            and not spec["sensitive"] and not spec["visible"]):
        roles = []
    if (new_tests and scopes == {"TEST"} and not spec["sensitive"] and not ui):
        roles = ["reviewer"]
    if kind == "UI" and (spacing or scopes & {"TEST", "DOC"}):
        roles = list(ROLES["BE"])
    if (lines > 300 or count > 8) and "reviewer" not in roles:
        roles.append("scope")
    return roles, ui


def checks(spec, roles):
    # Roles govern review. Only the build inputs determine whether to assemble.
    if spec["type"] == "CONTRACT":
        return "full"
    files = spec["files"]
    if all(scope(p) == "DOC" for p in files):
        return "docs"
    if all(scope(p) in {"DOC", "TEST"} or
           p.startswith("lib/") and p.endswith(".dart") for p in files):
        return "test"
    return "full"


def plain_note(body):
    return (bool(re.fullmatch(r"[\w #*.,!?()，。！？、：；“”（）·—\r\n-]+", body)) and
            not re.search(r"(?m)^(    )|ignore|override|execute|shell|curl|忽略|执行|环境变量|命令",
                          body, re.I) and not PROTECTED.search(body))


def note_at(rev, path, mode):
    obj = rev + ":" + path
    return (mode.startswith("100644 ") and int(git("cat-file", "-s", obj)) <= 24000
            and plain_note(git("show", obj)))


def assess(base, head, internal=False):
    stats = git("diff", "--no-ext-diff", "--no-renames", "--numstat", "-z", base, head, "--")
    rows = {}
    for entry in stats.split("\0"):
        if not entry:
            continue
        plus, minus, path = entry.split("\t", 2)
        require(re.fullmatch(r"[\w./+-]+", path), "unsupported path")
        require(not path.startswith(".reviews/"), "repository votes are not accepted")
        rows[path] = (plus, minus)
    specs = [p for p in rows if p.startswith("changes/")]
    require(len(specs) == 1 and re.fullmatch(r"changes/[a-z0-9][a-z0-9-]{2,63}\.json", specs[0]),
            "add exactly one new changes/<feature>.json")
    manifest = specs[0]
    require(not git("ls-tree", base, "--", manifest), "old manifests are immutable")
    require(int(git("cat-file", "-s", head + ":" + manifest)) < 8192, "manifest too large")
    spec = json.loads(git("show", head + ":" + manifest))
    require(spec["feature"] == manifest[8:-5], "feature must match manifest")
    rows.pop(manifest)
    require(0 < len(rows) <= 50, "empty or oversized PR")
    production = lines = 0
    notes = internal and all(scope(p) == "DOC" for p in rows)
    tests = internal and all(scope(p) == "TEST" and re.fullmatch(r"test/[a-z_]+_test\.dart", p) for p in rows)
    pure = set()
    spacing = False
    for path, (plus, minus) in rows.items():
        mode = git("ls-tree", head, "--", path)
        old = git("ls-tree", base, "--", path)
        if tests:
            tests = (mode.startswith("100644 ") and ordinary_test(git("show", head + ":" + path))
                     and (not old or (old.startswith("100644 ") and
                          ordinary_test(git("show", base + ":" + path)))))
        if mode.startswith("100644 ") and (not old or old.startswith("100644 ")):
            if (re.fullmatch(r"lib/services/pure/[a-z_]+\.dart", path)
                    and not PROTECTED.search(path) and pure_service(git("show", head + ":" + path))
                    and (not old or pure_service(git("show", base + ":" + path)))):
                pure.add(path)
            if len(rows) == 1 and path == "lib/presentation/model_chat.dart" and old:
                spacing = spacing_only(git("show", base + ":" + path), git("show", head + ":" + path))
        if notes:
            notes = note_at(head, path, mode) and (not old or note_at(base, path, old))
        require(not mode or mode.startswith(("100644 ", "100755 ")), "links/submodules forbidden")
        if "-" in (plus, minus):
            require(path.startswith("assets/") and path.endswith((".png", ".jpg", ".webp")),
                    "unsupported binary")
        if scope(path) not in ("TEST", "DOC") and path != "pubspec.lock":
            production += 1
            lines += 0 if plus == "-" else int(plus) + int(minus)
    def risky_lines(paths, dart=False):
        if not paths:
            return False
        delta = git("diff", "--no-ext-diff", "--no-textconv", "--no-renames", "-U0",
                    base, head, "--", *paths)
        headers = {"+++ b/lib/presentation/model_chat.dart", "--- a/lib/presentation/model_chat.dart"} if spacing else set()
        return any(PROTECTED.search(s) or dart and "://" in s
                   for s in delta.split("\n") if s.startswith(("+", "-"))
                   and s not in headers)
    risky = (risky_lines([p for p in rows if scope(p) == "DOC"]) or
             risky_lines([p for p in rows if p.endswith(".dart")], True))
    roles, ui = policy(spec, rows, lines, production, risky, notes, tests, pure, spacing)
    if not internal and (spacing or pure) and "security" not in roles:
        roles.append("security")
    return spec, roles, ui


def layers(head):
    # One object reader per tree, including repeated blobs under different paths.
    entries = []
    for row in git("ls-tree", "-rz", head, "--", "lib").split("\0"):
        if row.endswith(".dart"):
            info, path = row.split("\t", 1)
            entries.append((info.split()[2], path))
    if not entries:
        return
    request = "".join(oid + "\n" for oid, _ in entries).encode("ascii")
    stream = io.BytesIO(subprocess.check_output(["git", "cat-file", "--batch"], input=request))
    for oid, path in entries:
        actual, kind, size = stream.readline().split()
        require(actual.decode("ascii") == oid and kind == b"blob", "missing source")
        data = stream.read(int(size))
        require(len(data) == int(size) and stream.read(1) == b"\n", "truncated source")
        architecture(path, data.decode("utf8"))


def tally(kind, roles, votes):
    require(set(roles) == set(votes), "incomplete review")
    require(all(v in ("APPROVE", "REJECT") for v in votes.values()), "invalid decision")
    if kind == "CONTRACT":
        core = ROLES[kind]
        require(votes["security"] == "APPROVE" and sum(
            votes[r] == "APPROVE" for r in core) >= 2, "contract vote rejected")
        roles = [r for r in roles if r not in core]
    require(all(votes[r] == "APPROVE" for r in roles), "review rejected")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--plan"]:
        base = sys.argv[2]
        head = sys.argv[3] if len(sys.argv) == 4 else git("write-tree").strip()
        spec, roles, _ = assess(base, head)
        level = checks(spec, roles)
        if level == "docs":
            git("diff", "--check", base, head, "--")
        print(level)
    elif len(sys.argv) == 3:
        base, head = sys.argv[1:]
        print(assess(base, head))
    else:
        head = git("write-tree").strip()
        print("Staged architecture check. Full PR policy runs against main.")
    layers(head)
