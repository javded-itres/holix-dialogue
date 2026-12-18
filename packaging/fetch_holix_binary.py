#!/usr/bin/env python3
"""Download the current Holix agent binary into DEST.

DEST becomes the unpacked holix/ directory (holix or holix.exe plus its libraries).
"""
from __future__ import annotations

import json
import os
import platform
import shutil
import sys
import tarfile
import tempfile
import urllib.request
import zipfile


def asset_suffix() -> str:
    chosen = os.environ.get("HOLIX_BIN_SUFFIX", "").strip()
    if chosen:
        return chosen
    system = platform.system()
    machine = platform.machine().lower()
    if system == "Darwin":
        return "macos-arm64.tar.gz" if machine in {"arm64", "aarch64"} else "macos-x64.tar.gz"
    if system == "Windows":
        return "windows-x64.zip"
    if machine in {"aarch64", "arm64"}:
        return "linux-arm64.tar.gz"
    return "linux-x64.tar.gz"


def latest_url(suffix: str) -> str:
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "holix-desktop"}
    token = os.environ.get("GITHUB_TOKEN", "").strip()
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(
        "https://api.github.com/repos/javded-itres/Holix/releases?per_page=20",
        headers=headers,
    )
    with urllib.request.urlopen(request, timeout=60) as response:
        releases = json.load(response)
    tag = os.environ.get("HOLIX_BIN_TAG", "").strip()
    for release in releases:
        name = str(release.get("tag_name") or "")
        if not name.startswith("holix-bin-"):
            continue
        if tag and name != tag:
            continue
        for asset in release.get("assets") or []:
            asset_name = str(asset.get("name") or "")
            if asset_name.endswith(suffix):
                return str(asset["browser_download_url"])
    raise SystemExit(f"no Holix binary asset ending with {suffix}")


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: fetch_holix_binary.py DEST")
    dest = os.path.abspath(sys.argv[1])
    suffix = asset_suffix()
    url = latest_url(suffix)
    print(f"download {url}")
    tmp = tempfile.mkdtemp(prefix="holix-bin-")
    try:
        archive = os.path.join(tmp, "holix.bin")
        urllib.request.urlretrieve(url, archive)
        extracted = os.path.join(tmp, "extract")
        os.makedirs(extracted)
        if suffix.endswith(".zip"):
            with zipfile.ZipFile(archive) as bundle:
                bundle.extractall(extracted)
        else:
            with tarfile.open(archive, "r:gz") as bundle:
                bundle.extractall(extracted)
        source = os.path.join(extracted, "holix")
        if not os.path.isdir(source):
            raise SystemExit("archive does not contain holix/")
        if os.path.exists(dest):
            shutil.rmtree(dest)
        shutil.copytree(source, dest)
        exe_name = "holix.exe" if suffix.startswith("windows") else "holix"
        exe = os.path.join(dest, exe_name)
        if not os.path.isfile(exe):
            raise SystemExit(f"archive does not contain {exe_name}")
        if exe_name == "holix":
            os.chmod(exe, 0o755)
        print(f"installed {exe}")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
