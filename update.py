#!/usr/bin/env python3
"""Refresh the pinned FFmpeg versions from endoflife.date."""

import datetime
import json
from pathlib import Path
from urllib import request

FFMPEG_RELEASES = "https://endoflife.date/api/ffmpeg.json"
VERSIONS_FILE = Path(__file__).with_name("ffmpeg-versions.json")
RELEASED_YEARS_AGO = 3
KEEP_RECENT_MAJORS = 2


def select_versions(releases, today):
    candidates = []
    for release in releases:
        if release["eol"]:
            continue
        latest_date = datetime.date.fromisoformat(release["latestReleaseDate"])
        if (today - latest_date).days <= RELEASED_YEARS_AGO * 365:
            candidates.append(tuple(map(int, release["latest"].split("."))))

    recent_majors = sorted({version[0] for version in candidates}, reverse=True)[
        :KEEP_RECENT_MAJORS
    ]
    return [
        ".".join(map(str, version))
        for version in sorted(candidates)
        if version[0] in recent_majors
    ]


def main():
    with request.urlopen(FFMPEG_RELEASES, timeout=30) as response:
        versions = select_versions(json.load(response), datetime.date.today())
    if not versions:
        raise SystemExit(
            "No supported FFmpeg releases found; keeping the existing pins."
        )

    VERSIONS_FILE.write_text(json.dumps(versions, indent=2) + "\n", encoding="utf-8")
    print(f"Pinned FFmpeg versions: {', '.join(versions)}")


if __name__ == "__main__":
    main()
