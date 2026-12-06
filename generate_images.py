#!/usr/bin/env python3
"""Render Docker build contexts and CI matrices from the pinned FFmpeg versions."""

import argparse
import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent
TEMPLATES = ROOT / "templates"
VERSIONS_FILE = ROOT / "ffmpeg-versions.json"
CONTEXT_SCRIPTS = (
    "build_source.sh",
    "download_tarballs.sh",
    "generate-source-of-truth-ffmpeg-versions.py",
    "install_ffmpeg.sh",
)

DEFAULT_PLATFORMS = "linux/amd64,linux/arm64"
X86_ONLY_PLATFORMS = "linux/amd64"
VARIANTS = {
    "ubuntu2404": ("ubuntu", DEFAULT_PLATFORMS),
    "ubuntu2404-edge": ("ubuntu-edge", DEFAULT_PLATFORMS),
    "alpine320": ("alpine", DEFAULT_PLATFORMS),
    "scratch320": ("scratch", DEFAULT_PLATFORMS),
    "vaapi2404": ("vaapi", X86_ONLY_PLATFORMS),
    "amf2404": ("amf", X86_ONLY_PLATFORMS),
    "nvidia2404": ("nvidia", X86_ONLY_PLATFORMS),
    "qsv2404": ("qsv", X86_ONLY_PLATFORMS),
}
LATEST_VARIANT = "ubuntu2404"
SKIP_VARIANTS = {
    **dict.fromkeys(("2.8", "3.4", "4.2", "4.3", "4.4", "5.1"), VARIANTS),
    "6.1": ("nvidia2404", "scratch320"),
}


def version_parts(version):
    return tuple(map(int, version.split(".")))


def release_line(version):
    return ".".join(version.split(".")[:2])


def read_versions(path):
    versions = json.loads(path.read_text(encoding="utf-8"))
    if (
        not isinstance(versions, list)
        or not versions
        or any(
            not isinstance(version, str)
            or not re.fullmatch(r"\d+\.\d+(\.\d+)?", version)
            for version in versions
        )
    ):
        raise ValueError(f"{path}: expected a nonempty list of FFmpeg release versions")
    if len({release_line(version) for version in versions}) != len(versions):
        raise ValueError(f"{path}: expected one pinned version per FFmpeg release line")

    return sorted(versions, key=version_parts)


def configure_flags(version, parent, template):
    major, minor = version_parts(version)[:2]
    release = (major, minor)
    flags = [
        "--disable-debug",
        "--disable-doc",
        "--disable-ffplay",
        "--enable-shared",
        "--extra-libs=-ldl",
        "--enable-gpl",
        "--enable-fontconfig",
        "--enable-libass",
        "--enable-libbluray",
        # https://ffmpeg.org/ffmpeg-filters.html#drawtext-1
        "--enable-libfreetype",
        "--enable-libharfbuzz",
        "--enable-libfontconfig",
        "--enable-libfribidi",
        "--enable-libmp3lame",
        "--enable-libopencore-amrnb",
        "--enable-libopencore-amrwb",
        "--enable-libopus",
        "--enable-librubberband",
        "--enable-libtheora",
        "--enable-libvidstab",
        "--enable-libvorbis",
        "--enable-libvpx",
        "--enable-libwebp",
        "--enable-libx264",
        "--enable-libx265",
        "--enable-libxvid",
        "--enable-libzimg",
        "--enable-libzmq",
        "--enable-nonfree",
        "--enable-openssl",
        "--enable-small",
        "--enable-version3",
        '--prefix="${PREFIX}"',
    ]
    cflags = ["-I${PREFIX}/include"]
    ldflags = ["-L${PREFIX}/lib"]

    if release != (2, 8):
        flags.extend(["--enable-libopenjpeg", "--enable-libkvazaar"])
    if major >= 4:
        flags.extend(["--enable-libaom", "--extra-libs=-lpthread", "--enable-libsrt"])
    if release >= (4, 2):
        flags.append("--enable-libaribb24")
    if release >= (4, 3) and "meson" in template:
        flags.append("--enable-libvmaf")
    if major >= 3 and parent == "vaapi":
        flags.append("--enable-vaapi")
    if parent == "amf":
        cflags.append("-I/usr/local/include")
        flags.append("--enable-amf")
    if major >= 6 and parent == "qsv":
        flags.append("--enable-libvpl")
    # libavresample was removed in FFmpeg 5.
    if major < 5:
        flags.append("--enable-avresample")
    if parent == "nvidia":
        cflags.extend(["-I${PREFIX}/include/ffnvcodec", "-I/usr/local/cuda/include/"])
        ldflags.extend(["-L/usr/local/cuda/lib64", "-L/usr/local/cuda/lib32/"])
        flags.extend(["--enable-nvenc", "--enable-cuda-nvcc"])
        if major >= 4:
            flags.extend(["--enable-cuda", "--enable-cuvid", "--enable-libnpp"])

    if release >= (5, 1):
        flags.extend(
            [
                "--extra-libs=-lm",
                "--ld=g++",
                # libvmaf static linking on amd64 and arm64.
                "--extra-ldflags=-L/opt/ffmpeg/lib/x86_64-linux-gnu",
                "--extra-ldflags=-L/opt/ffmpeg/lib/aarch64-linux-gnu",
                "--enable-libfdk-aac",
                "--enable-libsvtav1",
                "--enable-libdav1d",
            ]
        )
        cflags.extend(
            ["-I/usr/include/x86_64-linux-gnu", "-I/usr/include/aarch64-linux-gnu"]
        )
        ldflags.extend(["-L/usr/lib/x86_64-linux-gnu", "-L/usr/lib/aarch64-linux-gnu"])
        ldflags.append("-L/usr/lib")
    else:
        flags.append("--enable-libfdk_aac")
    if major >= 8:
        flags.append("--enable-whisper")

    flags.append('--extra-cflags="{}"'.format(" ".join(cflags)))
    flags.append('--extra-ldflags="{}"'.format(" ".join(ldflags)))
    return " \\\n        ".join(sorted(flags))


def image_entries(versions):
    for version in versions:
        line = release_line(version)
        compatible = VARIANTS.keys() - SKIP_VARIANTS.get(line, ())
        for name, (parent, platforms) in VARIANTS.items():
            if name not in compatible:
                continue
            parent_variant = max(v for v in compatible if VARIANTS[v][0] == parent)
            yield {
                "major_version": version.split(".")[0],
                "version": line,
                "long_version": version,
                "variant": name,
                "parent": parent,
                "is_parent": str(name == parent_variant),
                "is_latest": str(name == LATEST_VARIANT and version == versions[-1]),
                "platforms": platforms,
            }


def context_files(image):
    variant = image["variant"]
    parent = image["parent"]
    version = image["long_version"]
    distro = "alpine-scratch" if parent == "scratch" else parent
    template = (TEMPLATES / f"Dockerfile-template.{variant}").read_text(
        encoding="utf-8"
    )
    env = (TEMPLATES / f"Dockerfile-env-{distro}").read_text(encoding="utf-8")
    run = (TEMPLATES / f"Dockerfile-run-{distro}").read_text(encoding="utf-8")
    flags = configure_flags(version, parent, template)
    dockerfile = template.replace("%%ENV%%", env).replace("%%RUN%%", run)
    dockerfile = dockerfile.replace("%%FFMPEG_CONFIG_FLAGS%%", flags)
    dockerfile = dockerfile.replace("%%FFMPEG_VERSION%%", version)

    files = {name: (ROOT / name).read_bytes() for name in CONTEXT_SCRIPTS}
    files["build_source.sh"] = files["build_source.sh"].replace(
        b"%%FFMPEG_CONFIG_FLAGS%%", flags.encode()
    )
    files["Dockerfile"] = dockerfile.encode()
    return files


def write_context(output, image):
    directory = output / image["version"] / image["variant"]
    directory.mkdir(parents=True, exist_ok=True)
    for name, content in context_files(image).items():
        path = directory / name
        path.write_bytes(content)
        path.chmod(0o644 if name == "Dockerfile" else 0o755)


def context_hash(files):
    # Match the Git tree IDs already used for staging tags. This lets CI reuse
    # existing images after the generated contexts are removed from Git.
    tree = b""
    for name, content in sorted(files.items()):
        mode = "100644" if name == "Dockerfile" else "100755"
        blob = hashlib.sha1(f"blob {len(content)}\0".encode() + content).digest()
        tree += f"{mode} {name}\0".encode() + blob
    return hashlib.sha1(f"tree {len(tree)}\0".encode() + tree).hexdigest()


def github_matrix(images):
    build = []
    manifest = []
    for image in images:
        entry = {**image, "context_hash": context_hash(context_files(image))}
        manifest.append(entry)
        for platform in image["platforms"].split(","):
            arch = platform.removeprefix("linux/")
            runner = "ubuntu-latest" if arch == "amd64" else "ubuntu-24.04-arm"
            build.append(
                {**entry, "platform": platform, "arch": arch, "runner": runner}
            )
    return {"build": build, "manifest": manifest}


def gitlab_pipeline(images):
    stages = sorted({image["parent"] for image in images})
    pipeline = {"include": [{"local": ".gitlab/build.yml"}], "stages": stages}
    for image in images:
        job = f'{image["long_version"]}-{image["variant"]}'
        pipeline[job] = {
            "extends": ".docker",
            "stage": image["parent"],
            "variables": {key.upper(): value for key, value in image.items()},
        }
    return pipeline


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", help="generate one release line, e.g. 9.0")
    parser.add_argument(
        "--variant", choices=VARIANTS, help="generate one image variant"
    )
    parser.add_argument("--output", type=Path, default=ROOT / "docker-images")
    parser.add_argument("--matrix", choices=("github", "gitlab"))
    parser.add_argument(
        "--previous-versions",
        type=Path,
        help="with --matrix github, select releases changed since this version list",
    )
    args = parser.parse_args()
    if args.previous_versions and args.matrix != "github":
        parser.error("--previous-versions requires --matrix github")
    try:
        versions = read_versions(VERSIONS_FILE)
        previous = (
            read_versions(args.previous_versions) if args.previous_versions else None
        )
    except ValueError as error:
        parser.error(str(error))

    images = [
        image
        for image in image_entries(versions)
        if (not args.version or image["version"] == args.version)
        and (not args.variant or image["variant"] == args.variant)
    ]
    if not images:
        parser.error("no buildable images match the selected releases and variants")

    if args.matrix == "github":
        if previous is not None:
            changed = set(versions) - set(previous)
            if versions[-1] != previous[-1]:
                changed.add(versions[-1])
            images = [image for image in images if image["long_version"] in changed]
        print(json.dumps(github_matrix(images)))
    elif args.matrix == "gitlab":
        print(json.dumps(gitlab_pipeline(images), indent=2))
    else:
        for image in images:
            write_context(args.output, image)


if __name__ == "__main__":
    main()
