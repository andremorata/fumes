#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
destination=${1:-build/novo/Fumes.app}
[[ "$destination" == *.app ]] || destination="$destination/Fumes.app"
if [[ -L "$destination" ]] || { [[ -e "$destination" ]] &&
    [[ $(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist") != com.andremorata.fumes ]]; }; then
    echo "O destino não é um bundle do Fumes." >&2
    exit 1
fi
swift build -c release -j 4
bin=$(swift build -c release --show-bin-path)
parent=$(dirname "$destination")
mkdir -p "$parent"
stage=$(mktemp -d "$parent/.fumes.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Fumes.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Fumes" "$app/Contents/MacOS/"
# Retira os caminhos da máquina de compilação antes de assinar a cópia.
strip -S -no_code_signature_warning "$app/Contents/MacOS/Fumes"
resources="$bin/Fumes_FumesCore.bundle"
if [[ -d "$resources/Contents/Resources" ]]; then resources="$resources/Contents/Resources"; fi
cp -R "$resources"/*.lproj "$resources"/*.svg "$resources"/LobeIcons-LICENSE.txt "$app/Contents/Resources/"
cp Support/Info.plist "$app/Contents/"
plist="$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$(date +%y%m%d.%H%M)" "$plist"
icons=design/icone/escolhido
if [[ -f "$icons/1024.png" ]]; then
    mkdir "$stage/AppIcon.iconset"
    for size in 16 32 128 256 512; do
        cp "$icons/$size.png" "$stage/AppIcon.iconset/icon_${size}x${size}.png"
        cp "$icons/$((size * 2)).png" "$stage/AppIcon.iconset/icon_${size}x${size}@2x.png"
    done
    iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
    plutil -insert CFBundleIconFile -string AppIcon.icns "$plist"
fi
identity=${CODESIGN_IDENTITY:--}
if [[ "$identity" == - ]]; then
    codesign --force --options runtime --sign - "$app"
else
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --strict --deep "$app"
swift -e '
import Darwin
let src = CommandLine.arguments[1], dst = CommandLine.arguments[2]
let flags = access(dst, F_OK) == 0 ? RENAME_SWAP : RENAME_EXCL
guard renamex_np(src, dst, UInt32(flags)) == 0 else { perror("renamex_np"); exit(1) }
' "$app" "$destination"
