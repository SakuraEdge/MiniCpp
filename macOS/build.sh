#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -eq 0 ]]; then
    architectures=("$(uname -m)")
elif [[ $# -eq 1 && $1 == --universal ]]; then
    architectures=(arm64 x86_64)
else
    printf '用法：%s [--universal]\n' "$0" >&2
    exit 1
fi

plutil -lint Info.plist
minimum="$(plutil -extract LSMinimumSystemVersion raw Info.plist)"
dist="$(cd .. && pwd)/dist"
mkdir -p "$dist"
stage="$(mktemp -d "$dist/.macos.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/image/MiniCpp.app"
contents="$bundle/Contents"
executable="$contents/MacOS/MiniCpp"
icons="$stage/MiniCpp.iconset"
mkdir -p "$contents/MacOS" "$contents/Resources" "$icons"
cp Info.plist "$contents/"
cp ../LICENSE "$contents/Resources/"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        sips -s format png -z "$pixels" "$pixels" ../design/icons/mini-cpp.svg \
            --out "$icons/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$icons" -o "$contents/Resources/MiniCpp.icns"

sign_bundle() {
    codesign --force --sign - --timestamp=none "$bundle"
    codesign --verify --strict --deep --all-architectures "$bundle"
    xcrun lipo "$executable" -verify_arch "$@"
}

binaries=()
archives=()
for architecture in "${architectures[@]}"; do
    triple="${architecture}-apple-macosx${minimum}"
    swift build -c release --triple "$triple"
    binary="$(swift build -c release --triple "$triple" --show-bin-path)/MiniCpp"
    binaries+=("$binary")
    install -m 755 "$binary" "$executable"
    sign_bundle "$architecture"
    archive="MiniCpp-macOS-${architecture}.zip"
    ditto -c -k --keepParent --sequesterRsrc "$bundle" "$stage/$archive"
    archives+=("$archive")
done

if [[ ${#architectures[@]} -gt 1 ]]; then
    xcrun lipo -create "${binaries[@]}" -output "$executable"
    chmod 755 "$executable"
    sign_bundle "${architectures[@]}"
    ln -s /Applications "$stage/image/Applications"
    image="MiniCpp-macOS-universal.dmg"
    hdiutil create -quiet -volname MiniCpp -fs HFS+ -srcfolder "$stage/image" \
        -format UDZO "$stage/$image"
    hdiutil verify -quiet "$stage/$image"
    archives+=("$image")
fi

if [[ -e "$dist/MiniCpp.app" ]]; then mv "$dist/MiniCpp.app" "$stage/previous.app"; fi
mv "$bundle" "$dist/"
printf '输出：%s\n' "$dist/MiniCpp.app"
for archive in "${archives[@]}"; do
    mv "$stage/$archive" "$dist/"
    printf '      %s\n' "$dist/$archive"
done
