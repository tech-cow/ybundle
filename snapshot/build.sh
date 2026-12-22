#!/bin/zsh
# Build with Apple's Command Line Tools. No network, package manager, or Xcode project.
set -euo pipefail
cd "${0:A:h}"
case "${1:-}" in
    --libs-only|'') ;;
    *) print -u2 'Usage: ./build.sh [--libs-only]'; exit 2 ;;
esac
export LC_ALL=C
out="$PWD/build"
obj="$out/obj"
mkdir -p "$obj" "$out/module-cache" "$out/tmp"
export TMPDIR="$out/tmp"
sdk=$(xcrun --sdk macosx --show-sdk-path)
compiler=$(xcrun --find swiftc)
target="$(uname -m)-apple-macosx15.0"
common=(-target "$target" -sdk "$sdk" -swift-version 6 -parse-as-library
        -module-cache-path "$out/module-cache" -I "$obj"
        -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=."
        -file-prefix-map "$HOME=~" -debug-prefix-map "$HOME=~")

# Some CLT installations retain the old SwiftBridging declaration alongside
# bridging.modulemap. Hide the duplicate only from these compiler invocations.
inc="$(xcode-select -p)/usr/include/swift"
if [[ -f "$inc/bridging.modulemap" && -f "$inc/module.modulemap" ]] &&
    grep -q 'module SwiftBridging' "$inc/bridging.modulemap" &&
    grep -q 'module SwiftBridging' "$inc/module.modulemap"; then
    touch "$out/empty.modulemap"
    cat > "$out/overlay.yaml" <<YAML
{
    'version': 0,
    'roots': [
        { 'type': 'file', 'name': '$inc/module.modulemap', 'external-contents': '$out/empty.modulemap' }
    ]
}
YAML
    common+=(-vfsoverlay "$out/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$out/overlay.yaml")
elif [[ -f "$out/overlay.yaml" ]]; then
    unlink "$out/overlay.yaml"
fi

# Hash the actual sources, options, SDK and toolchain. Each other module uses SharedKit.
config=$({ "$compiler" --version 2>&1; xcrun --sdk macosx --show-sdk-version; print -r -- "$compiler" "$common[@]" "-Osize"; } | shasum -a 256)
shared=''
for mod in SharedKit CaptureKit AnnotationKit OCRKit; do
    inputs=(Vendor/$mod/Sources/$mod/**/*.swift)
    key=$({ print -r -- "$config" "$shared"; shasum -a 256 "${inputs[@]}"; } | shasum -a 256 | cut -d' ' -f1)
    stamp="$obj/$mod.sha256"
    if [[ ! -s "$obj/lib$mod.a" || ! -s "$obj/$mod.swiftmodule" || ! -f "$stamp" || "$(<"$stamp")" != "$key" ]]; then
        print "Building $mod"
        : > "$stamp"
        "$compiler" "${common[@]}" -whole-module-optimization -Osize -module-name "$mod" \
            -emit-module -emit-module-path "$obj/$mod.swiftmodule" \
            -emit-library -static -o "$obj/lib$mod.a" "${inputs[@]}"
        print -r -- "$key" > "$stamp"
    else
        print "Reusing $mod"
    fi
    if [[ "$mod" == SharedKit ]]; then shared="$key"; fi
done
if [[ "${1:-}" == --libs-only ]]; then exit 0; fi

app="$out/Snapshot.app"
stage=$(mktemp -d "$out/tmp/stage.XXXXXXXX")
staged="$stage/Snapshot.app"
contents="$staged/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
print 'Building Snapshot'
"$compiler" "${common[@]}" -module-name Snapshot -whole-module-optimization -Osize \
    Sources/*.swift -L "$obj" -lCaptureKit -lAnnotationKit -lOCRKit -lSharedKit \
    -framework Carbon -framework AppKit -framework ScreenCaptureKit \
    -o "$contents/MacOS/Snapshot"
cp Vendor/Capso-LICENSE Resources/Defaults.json "$contents/Resources/"
"$compiler" "${common[@]}" Tools/AppIcon.swift -o "$stage/AppIcon"
"$stage/AppIcon" "$stage/Snapshot.iconset"
iconutil -c icns "$stage/Snapshot.iconset" -o "$contents/Resources/Snapshot.icns"
strip -S -x "$contents/MacOS/Snapshot"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.tech-cow.ybundle.snapshot</string>
<key>CFBundleName</key><string>Snapshot</string>
<key>CFBundleDisplayName</key><string>Snapshot</string>
<key>CFBundleExecutable</key><string>Snapshot</string>
<key>CFBundleIconFile</key><string>Snapshot</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSScreenCaptureUsageDescription</key><string>Snapshot captures the area you select for inline annotation, scrolling screenshots or video recording.</string>
<key>NSScreenRecordingUsageDescription</key><string>Snapshot captures the area you select for inline annotation, scrolling screenshots or video recording.</string>
</dict></plist>
PLIST
plutil -lint "$contents/Info.plist"
codesign --force --sign - --timestamp=none "$staged"
codesign --verify --strict "$staged"
if [[ -e "$app" ]]; then
    mv "$app" "$stage/previous.app"
    if ! mv "$staged" "$app"; then mv "$stage/previous.app" "$app"; exit 1; fi
else
    mv "$staged" "$app"
fi
# Only the private, freshly created staging directory is disposable.
find "$stage" -depth -delete
print "Built $app"
