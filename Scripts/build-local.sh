#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 022
mode=${1:-dev}
out=${2:-"$PWD/.build/local"}
case "$mode" in
    dev|source|source-pinned|source-fallback|universal|notarized) ;;
    *) echo 'usage: build-local.sh [dev|source|source-pinned|source-fallback|universal|notarized] [output directory]' >&2; exit 2 ;;
esac
xcrun --find swift >/dev/null || { echo '需要 Swift 5.9+ 命令行工具' >&2; exit 1; }
xcrun --sdk macosx --show-sdk-path >/dev/null
arch=$(uname -m)
[[ "$arch" == arm64 || "$arch" == x86_64 ]]
config() { /usr/bin/plutil -extract "$1" raw Release.json; }
version=$(config version)
build=$(config build)
number='(0|[1-9][0-9]*)'
[[ "$version" =~ ^$number\.$number\.$number$ && "$build" =~ ^[1-9][0-9]*$ ]]
for part in ${version//./ } "$build"; do
    [[ ${#part} -lt 11 && $part -lt 2147483648 ]] || exit 2
done
name="Token Receipt"
id=$(config bundleID)
if [[ $mode == dev ]]; then
    name="Token Receipt Dev"
    id="local.tokenreceipt.dev"
else
    ! grep -q '<' Release.json || { echo '请完成正式发布配置' >&2; exit 2; }
    [[ $(config publicKey | base64 -D | wc -c) -eq 32 ]]
fi
mkdir -p "$out"
out=$(cd "$out" && pwd)
stage=$(mktemp -d "$out/.assemble.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/$name.app"
resources="$app/Contents/Resources"
binary="$app/Contents/MacOS/TokenReceipt"
mkdir -p "$app/Contents/MacOS" "$resources/Assets"
compile() {
    local platform=$1
    # The assembled app ships its own assets. SwiftPM's generated resource
    # accessor on older toolchains embeds the absolute build directory.
    local flags=(-c release --arch "$platform" -Xswiftc -DRECEIPT_APP_BUNDLE -Xswiftc -gnone -Xcc -g0
        -Xswiftc -debug-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=." -Xlinker -dead_strip)
    # Only temporary signed rehearsal archives use this reserved identity.
    if [[ "$id" == local.tokenreceipt.integration.* ]]; then
        flags+=(-Xswiftc -DRECEIPT_INTEGRATION)
    fi
    swift build "${flags[@]}" --product TokenReceipt >&2
    local path
    path=$(swift build "${flags[@]}" --show-bin-path)
    cp "$path/TokenReceipt" "$stage/$platform"
}
compile "$arch"
if [[ $mode == universal || $mode == notarized ]]; then
    if [[ $arch == arm64 ]]; then compile x86_64; else compile arm64; fi
    lipo -create "$stage/arm64" "$stage/x86_64" -output "$binary"
    for platform in arm64 x86_64; do
        lipo "$binary" -verify_arch "$platform"
    done
else
    cp "$stage/$arch" "$binary"
    if [[ $mode == source || $mode == source-pinned || $mode == source-fallback ]]; then
        printf '1\n' > "$resources/SourceBuild.txt"
        # Old updaters always invoke "source". New explicit --build installs
        # use source-pinned and stay on that channel for future releases.
        if [[ $mode == source ]]; then printf '1\n' > "$resources/LegacySource.txt"; fi
        if [[ $mode == source-fallback ]]; then printf '1\n' > "$resources/AutomaticSource.txt"; fi
    fi
fi
cp Sources/TokenReceipt/Assets/{Stock.png,Help.txt,Help.en.txt} "$resources/Assets"
cp LICENSE "$resources/LICENSE.txt"
if [[ $mode != dev ]]; then
    cp Release.json "$resources/"
    config publicKey > "$resources/UpdateKey.txt"
fi
info="$app/Contents/Info.plist"
cp Info.plist "$info"
set_field() { /usr/bin/plutil -insert "$1" -string "$2" "$info"; }
set_field CFBundleVersion "$build"
set_field CFBundleShortVersionString "$version"
set_field CFBundleIdentifier "$id"
set_field CFBundleName "$name"
set_field CFBundleDisplayName "$name"
set_field LSMinimumSystemVersion "$(config minimumOS)"
plutil -lint "$info"
icons="$stage/AppIcon.iconset"
mkdir "$icons"
"$stage/$arch" --render-dir "$stage" --icon-only
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$stage/AppIcon.png" --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size*2))" "$((size*2))" "$stage/AppIcon.png" --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$resources/AppIcon.icns"
strip -S "$binary"
if LC_ALL=C grep -aqF "$PWD/" "$binary"; then echo '构建目录进入了可执行文件' >&2; exit 1; fi
if [[ $mode == notarized ]]; then
    [[ -n "$(config teamID)" ]] || exit 2
    codesign --force --timestamp --options runtime --sign "${DEVELOPER_ID:?}" "$app"
else
    if [[ $mode == universal && -n "$(config teamID)" ]]; then
        echo 'A configured Developer ID requires the notarized channel.' >&2; exit 2
    fi
    codesign --force --sign - "$app"
fi
codesign --verify --deep --strict --all-architectures "$app"
target="$out/$name.app"
if [[ -e "$target" || -L "$target" ]]; then
    if [[ $mode == dev && "$out" == "$PWD/.build/local" && ! -L "$target" && "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == "$id" ]]; then
        mv "$target" "$stage/previous"
    else
        echo "拒绝覆盖已有安装 $target" >&2; exit 1
    fi
fi
mv "$app" "$target"
echo "$target"
