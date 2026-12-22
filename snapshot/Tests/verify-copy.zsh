#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
app="${1:-$PWD/build/Snapshot.app}"
bin="$app/Contents/MacOS/Snapshot"
for tool in ffmpeg ffprobe; do
    if ! command -v "$tool" >/dev/null; then
        print -u2 "$tool is required for this optional test (brew install ffmpeg)"
        exit 2
    fi
done
if [[ ! -x "$bin" ]]; then print -u2 'Build Snapshot first with ./build.sh'; exit 2; fi
dir=$(mktemp -d)
trap 'find "$dir" -depth -delete' EXIT
if [[ -n "${2:-}" ]]; then
  cp "$2" "$dir/录制样例 1.mp4"
else
  ffmpeg -v error -f lavfi -i testsrc2=size=640x360:rate=30:duration=2 -an -c:v libx264 -pix_fmt yuv420p "$dir/录制样例 1.mp4"
fi
"$bin" --check-recording-copy "$dir/录制样例 1.mp4"
for f in "$dir"/*;do
 ffprobe -v error -show_entries stream=codec_name,width,height,nb_frames,duration -of compact "$f"
 ffmpeg -v error -xerror -i "$f" -f null -
done
