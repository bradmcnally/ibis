#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ONLY= ./test.sh
./build.sh
version=$(cat VERSION)
archive="outputs/Ibis-v$version-Source.zip"
scratch=$(mktemp -d /tmp/ibis-release.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
zip -qr "$scratch/source.zip" Sources Tests Assets README.md LICENSE VERSION build.sh test.sh release.sh Ibis.jpg -x '*/.DS_Store'
mv "$scratch/source.zip" "$archive"
unzip -tq "$archive"
unzip -tq "outputs/Ibis-v$version-macOS.zip"
