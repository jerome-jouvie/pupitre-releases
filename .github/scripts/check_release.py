#!/usr/bin/env python3
"""Checks the files of a Pupitre release against what the release process promises.

    check_release.py <folder> [--public-key HEX] [--allow-missing]

<folder> holds every asset of the release (downloaded by the workflow). Checked, in this order:
  1. the names follow pupitre-<version>-<commit>-<system>-<arch>[-variant][.extension], with one version
     and one commit for all files;
  2. every file of the set the process publishes is there (unless --allow-missing);
  3. SHA256SUMS lists every file, with the right hash, and lists nothing that is not there;
  4. SHA256SUMS.sig is a valid Ed25519 signature of SHA256SUMS by the author's public key (the key the
     program carries, crates/pupitre-app/src/update_key.rs): the updates trust nothing else.
Exit status 0 only if everything holds; every problem is printed.
"""
import argparse
import hashlib
import re
import sys
from pathlib import Path

# The key the application trusts (update_key.rs). A key change is published by hand, then changed here.
PUBLIC_KEY = "a693e7a73270020750958c70874824fb9faaf2a4d86292fee8b99ab5d14f7e17"

NAME = re.compile(
    r"^pupitre-(?P<version>\d+\.\d+\.\d+(?:-[0-9A-Za-z.]+)?)-(?P<commit>[0-9a-f]{10})-"
    r"(?P<system>linux|windows|macos)-(?P<arch>x64|arm64|universal)(?P<rest>.*)$"
)

# What a release holds, as (system-arch, ending). "" is the bare program.
EXPECTED = [
    ("linux-x64", ""), ("linux-x64", ".deb"), ("linux-x64", ".rpm"), ("linux-x64", ".AppImage"),
    ("linux-x64", ".tar.gz"), ("linux-x64", ".flatpak"),
    ("windows-x64", ".exe"), ("windows-x64", ".msi"), ("windows-x64", "-portable.zip"),
    ("windows-arm64", ".exe"), ("windows-arm64", ".msi"), ("windows-arm64", "-portable.zip"),
    ("macos-universal", ".zip"), ("macos-universal", ".dmg"),
]
NOT_PROGRAM_FILES = {"SHA256SUMS", "SHA256SUMS.sig", "notes.md"}


def verify_signature(public_hex: str, data: bytes, signature_hex: str) -> str | None:
    """None if valid, otherwise why not."""
    try:
        from cryptography.exceptions import InvalidSignature
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
    except ImportError:
        return "the 'cryptography' package is missing (pip install cryptography)"
    try:
        key = Ed25519PublicKey.from_public_bytes(bytes.fromhex(public_hex.strip()))
        signature = bytes.fromhex(signature_hex.strip())
    except ValueError:
        return "the key or the signature is not hexadecimal of the right size"
    try:
        key.verify(signature, data)
    except InvalidSignature:
        return "the signature does not match SHA256SUMS"
    return None


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=Path)
    parser.add_argument("--public-key", default=PUBLIC_KEY)
    parser.add_argument("--allow-missing", action="store_true",
                        help="an older release may lack formats added later")
    args = parser.parse_args()

    problems: list[str] = []
    files = sorted(p for p in args.folder.iterdir() if p.is_file())
    names = [p.name for p in files if p.name not in NOT_PROGRAM_FILES]

    versions, commits = set(), set()
    found = set()
    for name in names:
        match = NAME.match(name)
        if not match:
            if not name.endswith(".zsync"):  # the AppImage update information
                problems.append(f"the name {name!r} does not follow the naming scheme")
            continue
        versions.add(match["version"])
        commits.add(match["commit"])
        found.add((f"{match['system']}-{match['arch']}", match["rest"]))
    if len(versions) > 1:
        problems.append(f"several versions in one release: {sorted(versions)}")
    if len(commits) > 1:
        problems.append(f"several commits in one release: {sorted(commits)}")
    if not args.allow_missing:
        for target, ending in EXPECTED:
            if (target, ending) not in found:
                problems.append(f"missing: {target} {ending or '(the bare program)'}")

    sums = args.folder / "SHA256SUMS"
    if not sums.is_file():
        problems.append("SHA256SUMS is missing")
    else:
        listed = {}
        for line in sums.read_text(encoding="utf-8").splitlines():
            digest, _, name = line.partition("  ")
            listed[name.strip()] = digest.strip()
        for name in names:
            if name not in listed:
                problems.append(f"{name} is not in SHA256SUMS")
        for name, digest in listed.items():
            path = args.folder / name
            if not path.is_file():
                problems.append(f"SHA256SUMS lists {name}, which is not in the release")
            elif hashlib.sha256(path.read_bytes()).hexdigest() != digest:
                problems.append(f"the hash of {name} is not the one in SHA256SUMS")
        signature = args.folder / "SHA256SUMS.sig"
        if not signature.is_file():
            problems.append("SHA256SUMS.sig is missing: the updates would refuse this release")
        else:
            why = verify_signature(args.public_key, sums.read_bytes(), signature.read_text())
            if why:
                problems.append(why)

    for problem in problems:
        print(f"FAIL: {problem}")
    if problems:
        return 1
    print(f"OK: {len(names)} files, version {', '.join(sorted(versions))}, commit {', '.join(sorted(commits))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
