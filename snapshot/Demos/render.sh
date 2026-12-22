#!/bin/zsh
# Build the documentation fixture using the same isolated recorder as the test.
set -euo pipefail
cd "${0:A:h:h}"
[[ -s build/obj/libCaptureKit.a ]] || ./build.sh --libs-only
mkdir -p build/demos docs/media
args=(-target "$(uname -m)-apple-macosx15.0" -swift-version 6 -parse-as-library
      -sdk "$(xcrun --sdk macosx --show-sdk-path)" -module-cache-path "$PWD/build/module-cache"
      -I build/obj -L build/obj -lCaptureKit -lSharedKit -lAnnotationKit -lOCRKit)
if [[ -f build/overlay.yaml ]]; then
    args+=(-vfsoverlay "$PWD/build/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$PWD/build/overlay.yaml")
fi
work=$(mktemp -d)
trap 'find "$work" -depth -delete' EXIT
python3 Tools/FixtureRecorder.py "$work" 896 460
files=(Sources/*.swift)
files=("${(@)files:#Sources/InlineApp.swift}")
files=("${(@)files:#Sources/InlineRecorder.swift}")
"$(xcrun --find swiftc)" "${args[@]}" -whole-module-optimization "$work/FixtureRecorder.swift" Demos/Studio.swift "${files[@]}" -o "$work/studio"
"$work/studio" "$work" "$@"
cp "$work"/*.png docs/media/
if [[ "${1:-}" == --stills ]]; then exit 0; fi
for name in focus markup; do
    cp "$work/$name.mp4" build/demos/
    ffmpeg -loglevel error -y -i "$work/$name.mp4" -map_metadata -1 -filter_complex 'fps=12,split[x][y];[x]palettegen=max_colors=160:stats_mode=full[p];[y][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle' -loop 0 "docs/media/$name.gif"
done
