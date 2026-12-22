#!/bin/sh
# Grows every plant of the falls into <assets folder>/converted/places. Needs Blender, and from the folder the
# scans that README.md lists and the beech bark of the forest's trees (examples/forest/README.md).
set -eu
root=${1:?usage: grow_falls.sh <assets folder>}
tools=$(cd "$(dirname "$0")" && pwd)
out="$root/converted/places"
run() { blender --background --factory-startup --python-exit-code 1 --python "$@"; }
run "$tools/grow_falls.py" -- "$root"
# Maples from the forest's tree forms, with the leaves grow_falls.py drew: the edge's trees, thin young ones and one that turns.
for tree in dome:maple_dome:#4b6128 thin:maple_thin:#5f7236 layered:maple_layered:#5c6e32 bush:maple_bush:#50662b layered:maple_yellow:#858c3a; do
    IFS=: read -r form name mean <<EOF
$tree
EOF
    run "$tools/../../forest/tools/grow_tree.py" -- "$form" "$out/$name.glb" --bark "$root/fab/beech_bark_vmhkcdsg_4k" --bark-tint '#a89c88' \
        --leaf-atlas "$out/maple_atlas" --leaf-mean "$mean" --texture-size 1024
done
