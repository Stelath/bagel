#!/bin/sh
# Needs Blender.
set -eu
root=${1:?usage: grow_falls.sh <assets folder>}
tools=$(cd "$(dirname "$0")" && pwd)
out="$root/converted/places"
run() { blender --background --factory-startup --python-exit-code 1 --python "$@"; }
run "$tools/grow_falls.py" -- "$root"
for tree in dome:maple_dome:#344820 thin:maple_thin:#46592b layered:maple_layered:#46572a bush:maple_bush:#394e23 layered:maple_yellow:#7c7d30; do
    IFS=: read -r form name mean <<EOF
$tree
EOF
    run "$tools/../../forest/tools/grow_tree.py" -- "$form" "$out/$name.glb" --bark "$root/fab/beech_bark_vmhkcdsg_4k" --bark-tint '#a89c88' \
        --leaf-atlas "$out/maple_atlas" --leaf-mean "$mean" --texture-size 1024
done
