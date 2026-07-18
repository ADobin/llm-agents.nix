#!/usr/bin/env nix
#! nix shell --inputs-from .# nixpkgs#python3 --command python3
"""Update copilot-desktop from the github/app GitHub releases.

The GitHub Copilot app (github/app) ships only prebuilt binaries; there is no
source tree. This script reads the latest GitHub release, selects the per-arch
.deb assets, and records their download URLs and SRI hashes in hashes.json. The
hashes are derived from the release asset `digest` fields, so the multi-hundred
megabyte packages never have to be downloaded.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent.parent / "scripts"))

from updater import fetch_json, load_hashes, save_hashes, should_update
from updater.hash import hex_to_sri

OWNER = "github"
REPO = "app"
RELEASES_LATEST = f"https://api.github.com/repos/{OWNER}/{REPO}/releases/latest"

# Map nix platform -> release asset filename.
PLATFORMS = {
    "x86_64-linux": "GitHub-Copilot-linux-x64.deb",
    "aarch64-linux": "GitHub-Copilot-linux-arm64.deb",
}

HASHES_FILE = Path(__file__).parent / "hashes.json"


def main() -> None:
    """Refresh hashes.json when a newer release is available."""
    current = load_hashes(HASHES_FILE)

    release = fetch_json(RELEASES_LATEST)
    if not isinstance(release, dict):
        msg = f"Expected dict from GitHub API, got {type(release)}"
        raise TypeError(msg)

    version = str(release["tag_name"]).removeprefix("v")
    assets = {asset["name"]: asset for asset in release["assets"]}

    urls = {}
    hashes = {}
    for platform, filename in PLATFORMS.items():
        asset = assets.get(filename)
        if asset is None:
            msg = f"Release {version} is missing asset {filename}"
            raise RuntimeError(msg)
        digest = str(asset.get("digest", ""))
        if not digest.startswith("sha256:"):
            msg = f"Asset {filename} has no sha256 digest (got {digest!r})"
            raise RuntimeError(msg)
        urls[platform] = asset["browser_download_url"]
        hashes[platform] = hex_to_sri(digest.removeprefix("sha256:"))

    changed = (
        should_update(current.get("version", ""), version)
        or urls != current.get("urls", {})
        or hashes != current.get("hashes", {})
    )

    if not changed:
        print("copilot-desktop: already up to date")
        return

    save_hashes(
        HASHES_FILE,
        {"version": version, "urls": urls, "hashes": hashes},
    )
    print(f"Updated to {version}")


if __name__ == "__main__":
    main()
