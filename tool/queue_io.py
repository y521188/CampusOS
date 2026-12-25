"""Only repeat idempotent reads on transient transport errors."""
import re
import subprocess
import time

TRANSIENT = re.compile(
    rb"\bEOF\b|timed? ?out|connection (?:was )?(?:reset|aborted|refused)|"
    rb"connection was forcibly closed|could not resolve host|temporary failure|"
    rb"TLS handshake timeout|HTTP (?:408|429|50[0234])\b", re.I)


def read_output(cmd):
    for delay in (1, 2, 4, None):
        try:
            return subprocess.check_output(cmd, stderr=subprocess.PIPE, timeout=90)
        except subprocess.CalledProcessError as exc:
            if not delay or not TRANSIENT.search(exc.stderr or b""):
                raise
        except subprocess.TimeoutExpired:
            if not delay:
                raise
        time.sleep(delay)


def fetch(url, *refs):
    read_output(["git", "fetch", "--no-tags", "--no-recurse-submodules", url, *refs])
