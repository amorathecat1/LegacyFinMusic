#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cache="${LEGACYFIN_BUILD_CACHE:-$root/.build}"
mkdir -p "$cache" "$root/packages"
cache="$(cd "$cache" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

fetch_archive() {
    local file="$1" url="$2" hash="$3"
    if [[ ! -f "$file" ]]; then
        curl --fail --location --retry 3 --output "$scratch/archive" "$url"
        printf '%s  %s\n' "$hash" "$scratch/archive" | sha256sum --check --status
        mv "$scratch/archive" "$file"
    fi
    printf '%s  %s\n' "$hash" "$file" | sha256sum --check
}

fetch_archive "$cache/ios-toolchain.tar.xz" \
    https://github.com/L1ghtmann/llvm-project/releases/download/test-210562a/iOSToolchain-x86_64.tar.xz \
    a72a7a577e2fbe2838b6b5e9c72034fa7d114af96f0e1d4b016f18730ce4056e
fetch_archive "$cache/ios-sdk-10.3.tar.xz" \
    https://github.com/theos/sdks/releases/download/master-146e41f/iPhoneOS10.3.sdk.tar.xz \
    bc32f1dd2a7a474bc3c74c225d2b3ad182f56f1cd1c9a432c39e83d0555acc0c

tar -xJf "$cache/ios-toolchain.tar.xz" -C "$scratch"
tar -xJf "$cache/ios-sdk-10.3.tar.xz" -C "$scratch"
tools="$scratch/linux/iphone/bin"
sdk="$scratch/iPhoneOS10.3.sdk"
export PATH="$tools:$PATH"

app="$scratch/Payload/LegacyFinMusic.app"
binary="$app/LegacyFinMusic"
mkdir -p "$app"
cp "$root/Resources/Info.plist" "$app/Info.plist"
printf 'APPL????' > "$app/PkgInfo"

target=(-target armv7-apple-ios8.0 -isysroot "$sdk")
objects=()
for source in "$root"/Sources/*.m; do
    object="$scratch/$(basename "$source" .m).o"
    "$tools/clang" "${target[@]}" -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter \
        -Werror=unguarded-availability -c "$source" -o "$object"
    objects+=("$object")
done

"$tools/clang" "${target[@]}" -fuse-ld="$tools/ld" "${objects[@]}" \
    -framework Foundation -framework UIKit -framework AVFoundation -framework MediaPlayer \
    -framework CoreMedia -framework CoreGraphics -framework CFNetwork -o "$binary"
"$tools/ldid" -S "$binary"

[[ "$("$tools/lipo" -archs "$binary")" == armv7 ]]
"$tools/otool" -l "$binary" > "$scratch/load-commands.txt"
awk '
    $1 == "cmd" { command = $2 }
    command == "LC_VERSION_MIN_IPHONEOS" && $1 == "version" && $2 == "8.0" { deployment = 1 }
    command == "LC_CODE_SIGNATURE" && $1 == "datasize" && $2 > 0 { signed = 1 }
    END { exit !(deployment && signed) }
' "$scratch/load-commands.txt"
version="$(python3 - "$app/Info.plist" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    plist = plistlib.load(source)
assert plist["MinimumOSVersion"] == "8.0"
assert plist["UIDeviceFamily"] == [1, 2]
assert "audio" in plist["UIBackgroundModes"]
print(plist["CFBundleShortVersionString"])
PY
)"
ipa="LegacyFinMusic-$version-armv7.ipa"
(cd "$scratch" && zip -qr "$ipa" Payload)
unzip -tq "$scratch/$ipa"
mv -f "$scratch/$ipa" "$root/packages/$ipa"
printf 'Built packages/%s\n' "$ipa"
