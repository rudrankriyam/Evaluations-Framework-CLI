#!/bin/zsh

set -euo pipefail

version=4.202.2
checksum=cb2b4dbaeecea5b12650e5ff93d16bb287d8288e92fe0aac73fd9009cb6646e4
destination=${1:?"usage: install-tuist.sh <directory>"}

mkdir -p "$destination"
curl --fail --silent --show-error --location --retry 3 \
    --output "$destination/tuist.zip" \
    "https://github.com/tuist/tuist/releases/download/$version/tuist.zip"
print "$checksum  $destination/tuist.zip" | shasum -a 256 --check --quiet - >&2
/usr/bin/ditto -x -k "$destination/tuist.zip" "$destination"
print "$destination/tuist"
