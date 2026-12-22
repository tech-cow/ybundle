#!/bin/zsh
# Build and package an app bundle from this checkout. Never package an installed app.
set -euo pipefail
cd "${0:A:h:h}"
./build.sh
./Tests/run.sh
./Tests/profile.sh
app=build/Snapshot.app
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
arch=$(uname -m)
dir=build/release
mkdir -p "$dir"
file="Snapshot-$version-macos-$arch.zip"
# -X strips local owner IDs and extended metadata. Start with a fresh archive.
stage=$(mktemp -d "$PWD/build/tmp/archive.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
(cd build && /usr/bin/zip -Xqry "$stage/$file" Snapshot.app)
mv "$stage/$file" "$dir/$file"
cp Resources/Defaults.json "$dir/Snapshot.defaults.json"
cd "$dir"
shasum -a 256 "$file" Snapshot.defaults.json > SHA256SUMS
shasum -a 256 -c SHA256SUMS
