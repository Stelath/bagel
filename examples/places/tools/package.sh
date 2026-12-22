#!/bin/sh
# Makes places-<system>-<processor>.zip in zig-out: the built places with their models inside, to run without this
# repository. For the machine it runs on.
set -eu
root=${1:?usage: package.sh <assets folder>}
cd "$(dirname "$0")/.."
name="places-$(uname -s | tr 'A-Z' 'a-z')-$(uname -m)"
rm -rf "zig-out/$name" "zig-out/$name.zip"
# Built plainly, it would ask for this machine's own macOS or a newer one.
target=
[ "$(uname)" = Darwin ] && target="-Dtarget=$(uname -m | sed s/arm64/aarch64/)-macos.15.0 -Dmacos-sdk=$(xcrun --show-sdk-path)"
# In a folder of its own, so that nothing an earlier build left goes in.
zig build -Doptimize=ReleaseFast "-Dassets=$root" $target -p "zig-out/$name"
mv "zig-out/$name/bin" "zig-out/$name/places"
# The debug symbols name folders of this machine.
strip -S -x "zig-out/$name/places/places"
[ "$(uname)" = Darwin ] && codesign --force --sign - "zig-out/$name/places/places"
cat > "zig-out/$name/places/README.txt" <<'T'
Run "places" from this folder. Keys 1 to 3 go to the beach, the headland and the waterfall. W A S D walk, Shift runs,
the right mouse button looks around, M mutes the sound.

On a Mac: the program is not signed, so the system blocks a downloaded copy. In Terminal, once:
    xattr -dr com.apple.quarantine <this folder>
T
(cd "zig-out/$name" && zip -qr1 "../$name.zip" places)
rm -rf "zig-out/$name"
echo "examples/places/zig-out/$name.zip"
