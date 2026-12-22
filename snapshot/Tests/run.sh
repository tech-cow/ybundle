#!/bin/zsh
# Default checks use synthetic data and do not request screen recording access.
set -euo pipefail
cd "${0:A:h:h}"
case "${1:-}" in
    ''|--recording) ;;
    *) print -u2 'Usage: ./Tests/run.sh [--recording]'; exit 2 ;;
esac
app="$PWD/build/Snapshot.app"
bin="$app/Contents/MacOS/Snapshot"
if [[ ! -x "$bin" || ! -s build/obj/libCaptureKit.a ]]; then ./build.sh; fi
codesign --verify --strict "$app"
plutil -lint "$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == io.github.tech-cow.ybundle.snapshot ]]
cmp Resources/Defaults.json "$app/Contents/Resources/Defaults.json"
[[ -s "$app/Contents/Resources/Snapshot.icns" ]]
if LC_ALL=C grep -aFq -e "$PWD/" -e "$HOME/" "$bin"; then
    print -u2 'Unexpected local path in executable'
    exit 1
fi
work=$(mktemp -d)
trap 'find "$work" -depth -delete' EXIT
compiler=$(xcrun --find swiftc)
test_args=(-target "$(uname -m)-apple-macosx15.0" -swift-version 6 -parse-as-library
         -sdk "$(xcrun --sdk macosx --show-sdk-path)" -module-cache-path "$PWD/build/module-cache")
if [[ -f build/overlay.yaml ]]; then
    test_args+=(-vfsoverlay "$PWD/build/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$PWD/build/overlay.yaml")
fi
"$compiler" "${test_args[@]}" -I build/obj -L build/obj -lCaptureKit -lSharedKit \
    Sources/LongShot.swift Tests/LongShotTests.swift -o "$work/longshot"
"$work/longshot"
"$bin" --self-test "$work/self-test"
if [[ "${1:-}" != --recording ]]; then exit 0; fi

# Substitute only the source/crop for the recorder regression. Its actual
# stream, stopping logic, writer, and delegates are the shipping code.
python3 Tools/FixtureRecorder.py "$work" 320 180
"$compiler" "${test_args[@]}" "$work/FixtureRecorder.swift" Tests/StopCaptureTest.swift -o "$work/stopcheck"
"$work/stopcheck" "$work/test.mp4" || {
    result=$?
    if [[ $result == 77 ]]; then print 'No synthetic recording made.'; fi
    exit "$result"
}
if command -v ffprobe >/dev/null; then
    ffprobe -v error -show_entries stream=codec_name,width,height,nb_frames,duration -of compact "$work/test.mp4"
fi
