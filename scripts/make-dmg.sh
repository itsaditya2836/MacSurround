#!/bin/zsh
# Builds MacSurround for Apple silicon and Intel, and puts it in
# Installer/MacSurround.dmg. Needs Xcode, nothing else.
# The file has the same name in every version, so the download link in README.md always gets the newest release.
# The version is in the name of the opened disk, and in the app.
set -euo pipefail
cd "${0:A:h}/.."

# Outside the project: iCloud adds attributes to files on the Desktop, which break the signature.
work=$(mktemp -d "${TMPDIR:-/tmp}/MacSurround-dmg.XXXXXX")
trap 'rm -rf "$work"' EXIT

echo "Building…"
# Without INJECT_BASE_ENTITLEMENTS=NO, Xcode lets debuggers attach to the finished app.
xcodebuild -project MacSurround.xcodeproj -scheme MacSurround -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/build" -quiet \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build 2>&1 | { grep -E "error:|warning:" || true }

mkdir "$work/disk"
app="$work/disk/MacSurround.app"
ditto --noextattr --norsrc "$work/build/Build/Products/Release/MacSurround.app" "$app"
ln -s /Applications "$work/disk/Applications"
codesign --verify --deep --strict "$app"
lipo "$app/Contents/MacOS/MacSurround" -verify_arch arm64 x86_64
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")

# How the window looks: the app on the left, Applications on the right, no toolbar. Finder keeps this in
# .DS_Store. Written here directly, because asking Finder to do it needs a permission.
python3 - "$work/disk/.DS_Store" <<'PY'
import plistlib, struct, sys

def record(name, key, kind, data):
    return struct.pack('>I', len(name)) + name.encode('utf-16-be') + key + kind + data

def blob(data):
    return struct.pack('>I', len(data)) + data

def plist(**values):
    return blob(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))

def place(x, y):
    return blob(struct.pack('>IIIHH', x, y, 0xFFFFFFFF, 0xFFFF, 0))

records = [  # Sorted by name, then by key.
    record('.', b'bwsp', b'blob', plist(
        WindowBounds='{{300, 300}, {520, 340}}', ShowToolbar=False, ShowSidebar=False, ContainerShowSidebar=False,
        ShowStatusBar=False, ShowPathbar=False, ShowTabView=False)),
    record('.', b'icvp', b'blob', plist(
        viewOptionsVersion=1, arrangeBy='none', iconSize=112.0, textSize=13.0, gridSpacing=100.0, gridOffsetX=0.0,
        gridOffsetY=0.0, labelOnBottom=True, showIconPreview=True, showItemInfo=False, backgroundType=0,
        backgroundColorRed=1.0, backgroundColorGreen=1.0, backgroundColorBlue=1.0)),
    record('.', b'vSrn', b'long', struct.pack('>I', 1)),
    record('.', b'vstl', b'type', b'icnv'),
    record('Applications', b'Iloc', b'blob', place(380, 140)),
    record('MacSurround.app', b'Iloc', b'blob', place(140, 140)),
]

# The file is a small tree in numbered blocks: 0 the list of blocks, 1 the tree's header, 2 its only page.
page = struct.pack('>II', 0, len(records)) + b''.join(records)
assert len(page) <= 4096
tree = struct.pack('>IIIII', 2, 0, len(records), 1, 4096)
blocks = struct.pack('>II', 3, 0) + struct.pack('>256I', 2048 | 11, 32 | 5, 4096 | 12, *[0] * 253)
blocks += struct.pack('>I', 1) + b'\x04DSDB' + struct.pack('>I', 1)
for power in range(32):  # Free space, by size.
    free = [1 << power] if 6 <= power <= 10 or 13 <= power <= 30 else []
    blocks += struct.pack('>I', len(free)) + b''.join(struct.pack('>I', at) for at in free)
head = b'Bud1' + struct.pack('>III', 2048, 2048, 2048)
with open(sys.argv[1], 'wb') as file:
    file.write(b'\0\0\0\1' + (head.ljust(32, b'\0') + tree).ljust(2048, b'\0') + blocks.ljust(2048, b'\0') + page.ljust(4096, b'\0'))
PY

echo "Making the DMG…"
dmg="MacSurround.dmg"
hdiutil create -quiet -volname "MacSurround $version" -srcfolder "$work/disk" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$work/$dmg"
hdiutil verify -quiet "$work/$dmg"

mkdir -p Installer
cp "$work/$dmg" Installer/
echo "Installer/$dmg, version $version"
shasum -a 256 "Installer/$dmg"
