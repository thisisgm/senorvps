#!/bin/bash
set -euo pipefail

if (( $# < 1 || $# > 3 )); then
  echo "Usage: $0 <current_version> [keep_releases] [grace_hours]" >&2
  exit 1
fi

for command in aws python3; do
  command -v "$command" >/dev/null || { printf '%s is required\n' "$command" >&2; exit 1; }
done

export AWS_PAGER=
exec python3 - "$@" <<'PY'
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from datetime import datetime


CACHE_KEY = re.compile(r"(?:[0-9a-df-np-sv-z]{32}\.narinfo|nar/[^/\s]+)")
GC_KEY = re.compile(r"gc/([1-9][0-9]*)\.keys")
MISSING_OBJECT = re.compile(
    r"(?:fatal error: )?An error occurred \((?:404|NoSuchKey)\) "
    r"when calling the (?:HeadObject|GetObject) operation:"
)


def positive_int(name, value):
    if not re.fullmatch(r"0*[1-9][0-9]*", value):
        raise ValueError(f"{name} must be a positive integer")
    return int(value)


def aws(*args):
    return subprocess.run(
        ["aws", *args, "--endpoint-url", os.environ["R2_ENDPOINT"]],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )


def aws_output(response):
    if response.returncode:
        raise ValueError(response.stderr.decode(errors="replace").strip() or "AWS command failed")
    return response.stdout


def load_keep_set(bucket, min_keep, current_version):
    keep = set()
    for version in range(min_keep, current_version + 1):
        key = f"gc/{version}.keys"
        result = aws("s3", "cp", f"s3://{bucket}/{key}", "-", "--only-show-errors")
        if result.returncode and MISSING_OBJECT.match(result.stderr.decode(errors="replace")):
            print(f"skipping R2 prune: missing {key} for keep window {min_keep}..{current_version}")
            return None
        lines = aws_output(result).decode("utf-8").split("\n")
        if lines[-1] == "":
            lines.pop()
        if not lines or any(not CACHE_KEY.fullmatch(line) for line in lines):
            raise ValueError(f"empty or invalid cache key manifest: {key}")
        keep.update(lines)
    return dict.fromkeys(sorted(keep))


def list_objects(bucket):
    args = (
        "s3api", "list-objects-v2", "--bucket", bucket, "--output", "json", "--no-paginate"
    )
    extra = ()
    seen_tokens = set()
    while True:
        page = json.loads(aws_output(aws(*args, *extra)))
        objects = page.get("Contents", [])
        truncated = page["IsTruncated"]
        if not isinstance(objects, list) or not isinstance(truncated, bool):
            raise ValueError("invalid object listing")
        yield from objects
        if not truncated:
            return
        token = page["NextContinuationToken"]
        if not isinstance(token, str) or not token or token in seen_tokens:
            raise ValueError("invalid continuation token in object listing")
        seen_tokens.add(token)
        extra = ("--continuation-token", token)


def delete_objects(bucket, keys):
    for start in range(0, len(keys), 1000):
        batch = {"Objects": [{"Key": key} for key in keys[start:start + 1000]]}
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8") as request:
            json.dump(batch, request)
            request.flush()
            result = json.loads(aws_output(aws(
                "s3api", "delete-objects", "--bucket", bucket, "--output", "json",
                "--delete", f"file://{request.name}",
            )))
        errors = result.get("Errors", [])
        if not isinstance(errors, list) or errors:
            raise ValueError(f"delete-objects reported errors: {json.dumps(errors)}")


def main():
    current_version = positive_int("current_version", sys.argv[1])
    keep_releases = positive_int("keep_releases", sys.argv[2] if len(sys.argv) > 2 else "7")
    grace_hours = positive_int("grace_hours", sys.argv[3] if len(sys.argv) > 3 else "24")
    min_keep_keys = positive_int("MIN_KEEP_KEYS", os.getenv("MIN_KEEP_KEYS", "50"))
    dry_run = os.getenv("DRY_RUN", "0")
    if dry_run not in ("0", "1"):
        raise ValueError("DRY_RUN must be 0 or 1")
    now = os.getenv("NOW_EPOCH", str(int(time.time())))
    if not re.fullmatch(r"-?[0-9]+", now):
        raise ValueError("NOW_EPOCH must be an integer")
    cutoff = int(now) - grace_hours * 3600
    bucket = os.getenv("R2_BUCKET")
    if not bucket or not os.getenv("R2_ENDPOINT"):
        raise ValueError("R2_BUCKET and R2_ENDPOINT are required")

    if current_version <= keep_releases:
        print(f"skipping R2 prune: release {current_version} is within retention of {keep_releases}")
        return

    min_keep = current_version - keep_releases + 1
    keep = load_keep_set(bucket, min_keep, current_version)
    if keep is None:
        return
    if len(keep) < min_keep_keys:
        raise ValueError(f"keep set has {len(keep)} keys, fewer than MIN_KEEP_KEYS={min_keep_keys}")

    cache_keys = []
    gc_keys = []
    kept = grace = 0
    for obj in list_objects(bucket):
        key = obj["Key"]
        gc = GC_KEY.fullmatch(key)
        if CACHE_KEY.fullmatch(key) and key not in keep:
            candidates = cache_keys
        elif gc and int(gc[1]) < min_keep:
            candidates = gc_keys
        else:
            kept += 1
            continue
        stamp = obj["LastModified"]
        modified = datetime.fromisoformat(stamp[:-1] + "+00:00" if stamp.endswith("Z") else stamp)
        if modified.utcoffset() is None:
            raise ValueError(f"missing timezone for object {key!r}")
        if modified.timestamp() >= cutoff:
            grace += 1
        else:
            candidates.append(key)

    if dry_run == "0":
        delete_objects(bucket, cache_keys)
        delete_objects(bucket, gc_keys)
    label = "would prune" if dry_run == "1" else "pruned"
    print(f"R2 prune: {label} {len(cache_keys)} cache objects and {len(gc_keys)} old GC manifests. "
          f"Kept {kept} objects and skipped {grace} within the grace period")


try:
    main()
except (AttributeError, KeyError, OSError, OverflowError, TypeError, ValueError) as error:
    sys.exit(f"R2 prune refused or failed: {error}")
PY
