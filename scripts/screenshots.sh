#!/bin/zsh
# Takes the pictures in docs/ again, light and dark. Needs Xcode and a Retina display.
# Builds a temporary copy of the project with example Macs in it. The app itself is not changed, opened or connected to anything.
set -euo pipefail
cd "${0:A:h}/.."

work=$(mktemp -d "${TMPDIR:-/tmp}/screenshots.XXXXXX")
id=local.screenshots.example
trap 'rm -rf "$work"; sleep 1; defaults delete $id >/dev/null 2>&1 || true' EXIT
cp -R App Core Info.plist *.xcodeproj "$work/"
cp scripts/Screenshots.swift "$work/App/"

# Changes one thing in the copy, and stops if the code no longer looks as expected.
change() {
    grep -qE "$2" "$work/$1" || { echo "scripts/screenshots.sh no longer fits $1: $2"; exit 1; }
    sed -i '' -E "s/$2/$3/g" "$work/$1"
}
main=$(cd "$work" && grep -l '^@main' App/*.swift | grep -v Screenshots)
change $main '^@main$' ''
change App/Pairings.swift 'URL\.applicationSupportDirectory' 'URL.temporaryDirectory.appending(path: "\\(getpid())")'
change App/Outputs.swift 'static let shared = Outputs\(\)' 'static let shared = Outputs(scan: { (exampleOutputs, exampleOutputs[0]) })'
change App/SourceEngine.swift '@Published private\(set\)' '@Published'
change App/SourceEngine.swift 'guard browser == nil else \{ return \}' 'return'
change App/SpeakerEngine.swift '@Published private\(set\)' '@Published'
change App/PairingViews.swift 'panel\.center\(\)' 'panel.setFrameOrigin(NSPoint(x: -20000, y: 0))'
change $(cd "$work" && echo *.xcodeproj)/project.pbxproj 'PRODUCT_BUNDLE_IDENTIFIER = [^;]*' "PRODUCT_BUNDLE_IDENTIFIER = $id"

echo "Building…"
xcodebuild -project "$work"/*.xcodeproj -scheme "$(basename *.xcodeproj .xcodeproj)" -configuration Debug \
    -derivedDataPath "$work/build" -quiet ONLY_ACTIVE_ARCH=YES build 2>&1 | { grep "error:" | grep -v "exit code 0" || true }
app=("$work"/build/Build/Products/Debug/*.app/Contents/MacOS/*(.x))
mkdir -p docs "$work/docs"
for theme in light dark; do
    for picture in main pin menu; do "$app[1]" $picture $theme "$work/docs/$picture-$theme.png" 2>/dev/null & done
    wait
done

taken=("$work"/docs/*.png(N))
[[ $#taken == 6 ]] || { echo "Only $#taken of 6 pictures came out. Nothing in docs/ was changed. Try again."; exit 1; }

# Keeps only the picture itself: no dates, program names or colour profiles.
python3 - "$work"/docs/*.png <<'PY'
import struct, sys
for path in sys.argv[1:]:
    data, out, at = open(path, 'rb').read(), b'\x89PNG\r\n\x1a\n', 8
    while at < len(data):
        size = struct.unpack('>I', data[at:at + 4])[0] + 12
        if data[at + 4:at + 8] in (b'IHDR', b'PLTE', b'tRNS', b'sRGB', b'IDAT', b'IEND'):
            out += data[at:at + size]
        at += size
    open(path, 'wb').write(out)
PY
cp "$work"/docs/*.png docs/
