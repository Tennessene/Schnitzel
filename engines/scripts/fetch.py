#!/usr/bin/env python3
#
# fetch.py: downloads the engine build's inputs and checks their SHA-256.
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage:
#   python3 engines/scripts/fetch.py --check                    check inputs.json only
#   python3 engines/scripts/fetch.py --dest DIR                 download everything to DIR
#   python3 engines/scripts/fetch.py --dest DIR --only gmp,sdl2 download some inputs
#   python3 engines/scripts/fetch.py --dest DIR --milestone M1  inputs a milestone needs
#   python3 engines/scripts/fetch.py --check-mirror             every input is in the mirror
#
# Each input is downloaded from its own URL first. If that fails or the file no longer matches
# its pin (GitHub's generated archives can change), the same file is taken from the sources
# mirror named in engines/mirror.json (a release of a separate repository); its SHA-256 must
# match the pin too, so the mirror can't change what is built. --no-mirror turns that off.
#
# Files already in DIR with the right size and SHA-256 are kept. A download whose size or
# SHA-256 doesn't match is deleted and the script fails, so a bad file is never used.
# Downloads use curl, which is on every Mac and GitHub runner and uses the system's
# certificate store (some Python installs have none). Otherwise only the Python standard
# library is used (Python 3.9 or later).

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

SCHEMA_VERSION = 1
REQUIRED_KEYS = ("id", "name", "version", "file", "url", "sha256", "size", "license", "checksumSource", "milestone")
MILESTONE = re.compile(r"^M[1-9]$")
SHA256 = re.compile(r"^[0-9a-f]{64}$")
SAFE_FILE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._+-]*$")
SAFE_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)?$")
USER_AGENT = "Schnitzel-engine-build (+https://github.com/Tennessene/Schnitzel)"
CHUNK = 1 << 20


class InputError(Exception):
    """inputs.json is malformed or a download doesn't match its pin."""


def load(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def validate(document, allow_insecure=False):
    """Returns the list of inputs, or raises InputError naming every problem found."""
    problems = []
    if document.get("schemaVersion") != SCHEMA_VERSION:
        problems.append(f"schemaVersion must be {SCHEMA_VERSION}")
    inputs = document.get("inputs")
    if not isinstance(inputs, list) or not inputs:
        raise InputError("inputs must be a non-empty list")

    seen_ids, seen_files = set(), set()
    for index, entry in enumerate(inputs):
        label = entry.get("id", f"#{index}") if isinstance(entry, dict) else f"#{index}"
        if not isinstance(entry, dict):
            problems.append(f"{label}: must be an object")
            continue
        for key in REQUIRED_KEYS:
            if key not in entry or entry[key] in ("", None):
                problems.append(f"{label}: missing {key}")
        if entry.get("id") in seen_ids:
            problems.append(f"{label}: duplicate id")
        seen_ids.add(entry.get("id"))
        if entry.get("file") in seen_files:
            problems.append(f"{label}: duplicate file name")
        seen_files.add(entry.get("file"))
        if "file" in entry and not SAFE_FILE.match(str(entry["file"])):
            problems.append(f"{label}: file name {entry['file']!r} must be a plain name")
        if "sha256" in entry and not SHA256.match(str(entry["sha256"])):
            problems.append(f"{label}: sha256 must be 64 lowercase hex characters")
        if "size" in entry and (not isinstance(entry["size"], int) or entry["size"] <= 0):
            problems.append(f"{label}: size must be a positive number of bytes")
        if "milestone" in entry and not MILESTONE.match(str(entry["milestone"])):
            problems.append(f"{label}: milestone must look like M1 to M9")
        url = str(entry.get("url", ""))
        if not (url.startswith("https://") or (allow_insecure and url.startswith(("http://", "file://")))):
            problems.append(f"{label}: url must use https")
    if problems:
        raise InputError("inputs.json has problems:\n  " + "\n  ".join(problems))
    return inputs


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(CHUNK), b""):
            digest.update(chunk)
    return digest.hexdigest()


def is_valid(path, entry):
    return path.is_file() and path.stat().st_size == entry["size"] and sha256_of(path) == entry["sha256"]


# A server that accepts the connection and then sends (almost) nothing counts as failed after
# this many seconds, so the mirror is tried long before the CI job's own time limit.
STALL_SECONDS = 60


def transfer(url, path, allow_insecure=False):
    """Downloads `url` to `path` with curl. Raises on any failure."""
    curl = shutil.which("curl")
    if not curl:
        raise RuntimeError("curl is required but wasn't found")
    command = [curl, "--fail", "--location", "--silent", "--show-error", "--max-time", "1800",
               "--connect-timeout", "30", "--speed-limit", "1024", "--speed-time", str(STALL_SECONDS),
               "--user-agent", USER_AGENT, "--output", str(path)]
    if not allow_insecure:
        command += ["--proto", "=https", "--proto-redir", "=https"]
    result = subprocess.run(command + [url], capture_output=True, text=True)
    if result.returncode != 0:
        raise RuntimeError((result.stderr or "").strip() or f"curl exited with {result.returncode}")


def load_mirror(path):
    """mirror.json's contents, checked."""
    mirror = load(path)
    if mirror.get("schemaVersion") != 1 or not all(
            isinstance(mirror.get(key), str) and SAFE_NAME.match(mirror[key]) for key in ("repository", "release")):
        raise InputError(f"{path}: needs schemaVersion 1, a repository (owner/name) and a release tag")
    return mirror


def mirror_url(mirror, entry):
    """The URL of `entry`'s file in the sources mirror (`mirror` as in mirror.json)."""
    return f"https://github.com/{mirror['repository']}/releases/download/{mirror['release']}/{entry['file']}"


def fetch_from(entry, url, partial, retries, log, allow_insecure):
    """Downloads `url` to `partial` and checks it. Raises InputError on a mismatch (not
    retried: the file is wrong, not the connection) or after `retries` network failures."""
    last_error = None
    for attempt in range(1, retries + 1):
        try:
            transfer(url, partial, allow_insecure=allow_insecure)
        except Exception as error:  # Network errors: try again.
            partial.unlink(missing_ok=True)
            last_error = error
            if attempt < retries:
                log(f"retry   {entry['id']}: {error} (attempt {attempt} of {retries})")
                time.sleep(2 * attempt)
            continue
        size = partial.stat().st_size
        actual = sha256_of(partial)
        if size != entry["size"] or actual != entry["sha256"]:
            partial.unlink(missing_ok=True)
            raise InputError(
                f"{entry['id']}: download doesn't match its pin\n"
                f"  expected {entry['size']} bytes, sha256 {entry['sha256']}\n"
                f"  got      {size} bytes, sha256 {actual}\n"
                f"  from {url}")
        return size
    raise InputError(f"{entry['id']}: couldn't download {url}: {last_error}")


def download(entry, destination, retries=3, log=print, allow_insecure=False, mirror=None):
    """Downloads one input into `destination` (a folder), checks it and returns its path.
    With `mirror` (mirror.json's contents), a failed or mismatching download is tried again
    from the sources mirror."""
    target = destination / entry["file"]
    if is_valid(target, entry):
        log(f"ok      {entry['id']} {entry['version']} (already downloaded)")
        return target
    if target.exists():
        log(f"replace {entry['id']}: the existing file doesn't match its pin")
        target.unlink()

    partial = destination / (entry["file"] + ".part")
    sources = [("", entry["url"])] + ([(" from the mirror", mirror_url(mirror, entry))] if mirror else [])
    problems = []
    for where, url in sources:
        try:
            size = fetch_from(entry, url, partial, retries, log, allow_insecure)
        except InputError as error:
            problems.append(str(error))
            if where == "" and mirror:
                log(f"mirror  {entry['id']}: {str(error).splitlines()[0]}; trying the sources mirror")
            continue
        os.replace(partial, target)
        log(f"fetched {entry['id']} {entry['version']}{where} ({size} bytes, sha256 ok)")
        return target
    raise InputError("\n".join(problems))


def check_mirror(inputs, release):
    """Compares the inputs with the mirror's release (GitHub's API answer for it): every file
    must be there under its pinned name, with its pinned size and SHA-256 (GitHub's digest).
    Returns a list of problems."""
    assets = {asset["name"]: asset for asset in release.get("assets", [])}
    problems = []
    if release.get("draft") or release.get("prerelease"):
        problems.append("the mirror's release must be published, not a draft or pre-release")
    for entry in inputs:
        asset = assets.get(entry["file"])
        if asset is None:
            problems.append(f"{entry['id']}: {entry['file']} isn't in the mirror")
        elif asset.get("size") != entry["size"] or asset.get("digest") != f"sha256:{entry['sha256']}":
            problems.append(f"{entry['id']}: the mirror's {entry['file']} doesn't match its pin "
                            f"({asset.get('size')} bytes, {asset.get('digest')})")
    return problems


def mirror_release(mirror):
    """GitHub's API answer for the mirror's release (curl; GH_TOKEN or GITHUB_TOKEN if set)."""
    curl = shutil.which("curl")
    if not curl:
        raise RuntimeError("curl is required but wasn't found")
    url = f"https://api.github.com/repos/{mirror['repository']}/releases/tags/{mirror['release']}"
    command = [curl, "--fail", "--location", "--silent", "--show-error", "--max-time", "120",
               "--proto", "=https", "--user-agent", USER_AGENT,
               "--header", "Accept: application/vnd.github+json"]
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token:
        command += ["--header", f"Authorization: Bearer {token}"]
    result = subprocess.run(command + [url], capture_output=True, text=True)
    if result.returncode != 0:
        raise InputError(f"couldn't read the mirror's release {url}: {(result.stderr or '').strip()}")
    return json.loads(result.stdout)


def select(inputs, only=None, milestone=None):
    chosen = inputs
    if only:
        wanted = set(only)
        unknown = wanted - {entry["id"] for entry in inputs}
        if unknown:
            raise InputError("unknown input id(s): " + ", ".join(sorted(unknown)))
        chosen = [entry for entry in chosen if entry["id"] in wanted]
    if milestone:
        limit = int(milestone[1:])
        chosen = [entry for entry in chosen if int(entry["milestone"][1:]) <= limit]
    return chosen


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--inputs", default=str(Path(__file__).resolve().parent.parent / "inputs.json"))
    parser.add_argument("--dest", help="folder to download into")
    parser.add_argument("--check", action="store_true", help="only check inputs.json")
    parser.add_argument("--only", help="comma-separated input ids")
    parser.add_argument("--milestone", help="inputs needed up to this milestone, e.g. M2")
    parser.add_argument("--summary", help="append a Markdown table of the inputs to this file")
    parser.add_argument("--mirror", default=str(Path(__file__).resolve().parent.parent / "mirror.json"),
                        help="the sources mirror to fall back to (default: engines/mirror.json)")
    parser.add_argument("--no-mirror", action="store_true", help="only use each input's own URL")
    parser.add_argument("--check-mirror", action="store_true",
                        help="check that every input is in the mirror with its pinned size and SHA-256")
    args = parser.parse_args(argv)

    try:
        inputs = validate(load(args.inputs))
        if args.milestone and not MILESTONE.match(args.milestone):
            raise InputError("--milestone must look like M1 to M9")
        chosen = select(inputs, args.only.split(",") if args.only else None, args.milestone)
        if args.summary:
            with open(args.summary, "a", encoding="utf-8") as summary:
                summary.write("| Input | Version | SHA-256 | Milestone |\n|---|---|---|---|\n")
                for entry in chosen:
                    summary.write(f"| {entry['name']} | {entry['version']} | `{entry['sha256'][:16]}…` | {entry['milestone']} |\n")
        if args.check:
            print(f"inputs.json is valid: {len(inputs)} inputs")
            return 0
        mirror = None if args.no_mirror else load_mirror(args.mirror)
        if args.check_mirror:
            if mirror is None:
                raise InputError("--check-mirror needs the mirror (drop --no-mirror)")
            problems = check_mirror(inputs, mirror_release(mirror))
            if problems:
                raise InputError("the sources mirror is incomplete:\n  " + "\n  ".join(problems)
                                 + "\n  (upload the pinned files to the mirror's release; see SCHNITZEL_PLAN.md)")
            print(f"all {len(inputs)} inputs are in the mirror {mirror['repository']} ({mirror['release']}) and match their pins")
            return 0
        if not args.dest:
            raise InputError("--dest is required unless --check is given")
        destination = Path(args.dest)
        destination.mkdir(parents=True, exist_ok=True)
        for entry in chosen:
            download(entry, destination, mirror=mirror)
        print(f"all {len(chosen)} inputs present and verified in {destination}")
        return 0
    except InputError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
