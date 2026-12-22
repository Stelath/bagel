#!/bin/sh
# Local-only additions to the summer bake. Re-run after installing a new atlas.
set -eu
root=${1:?usage: convert_reference.sh <assets folder>}
tool=$(cd "$(dirname "$0")" && pwd)/convert_tree.py
out="$root/converted/foliage"
mkdir -p "$out"
convert() {
    src=$1
    name=$2
    shift 2
    blender --background --factory-startup --python-exit-code 1 --python "$tool" -- \
        "$root/fab/$src" "$out/$name.glb" --leaf-texture-size 2048 --prune-twigs --leaf-triangles 4 "$@"
}
birch="$root/fab/silver_birch_bark"
if [ ! -d "$birch" ]; then birch="$root/dl3d/sources/fab/silver_birch_bark/files"; fi
if [ ! -d "$birch" ]; then birch="$root/fab/beech_bark_vmhkcdsg_4k"; fi
leaves="$root/fab/birch_leaves"
if [ ! -d "$leaves" ]; then leaves="$root/dl3d/sources/fab/birch_leaves/files"; fi
if [ ! -d "$leaves" ]; then leaves="$root/fab/hazel_leaves_qgum42_2k"; fi
convert tree_silver_birch_01_usd/Tree_Silver_Birch_01_A.usd birch \
    --bark "$birch" --leaf-atlas "$leaves" --leaf-mean '#527039' \
    --height 13 --triangles 580000 --wood-share 0.28 --spread 1.12
convert tree_english_oak_forest_01_usd/Tree_English_Oak_Forest_01_C.usd pasture_oak \
    --bark "$root/fab/oak_bark_thqpeg2s_4k" --leaf-atlas "$root/fab/oak_leaves_qkgnods2_2k" \
    --leaf-mean '#405c2d' --height 14 --spread 1.72 --triangles 535000 --wood-share 0.25 --forked-crown --leaf-scale 1.14

# The bushy tree of forest edges and fields: a big beech drawn small, for its flat sprays of fine leaves, and set deep
# so that they start near the grass.
convert tree_european_beech_01_usd/Tree_European_Beech_01_A.USD field_beech \
    --bark "$root/fab/beech_bark_vmhkcdsg_4k" --leaf-atlas "$root/fab/hazel_leaves_qgum42_2k" --bark-tint '#a89c88' \
    --leaf-mean '#4a5e2b' --height 16.5 --sink 3.4 --spread 1.62 --triangles 620000 --wood-share 0.2 --leaf-scale 1.55

# The meadow's flowers, foxtails and grass in seed, from no scan.
blender --background --factory-startup --python-exit-code 1 --python "$(dirname "$tool")/meadow_plants.py" -- "$root/converted"

# The full, round-headed tree of the closed woods: a many-stemmed alder drawn wide and set deep, so that its lobed crown
# meets the ground at a wood's edge. Without its scan the field beech stands in (build.zig).
if [ -f "$root/fab/tree_black_alder_01_usd/Tree_Black_Alder_01_A.usd" ]; then
    convert tree_black_alder_01_usd/Tree_Black_Alder_01_A.usd alder \
        --bark "$root/fab/beech_bark_vmhkcdsg_4k" --leaf-atlas "$root/fab/hazel_leaves_qgum42_2k" --bark-tint '#a89c88' \
        --leaf-mean '#3f5424' --height 17 --sink 2.6 --spread 1.38 --triangles 560000 --wood-share 0.1 --leaf-scale 1.15
fi

# Full-crowned trees of forest edges, which no scan is: grown, with the atlas's leaves laid out on sprigs.
for form in dome bush layered airy; do
    blender --background --factory-startup --python-exit-code 1 --python "$(dirname "$tool")/grow_tree.py" -- "$form" "$out/${form}_tree.glb" \
        --bark "$root/fab/beech_bark_vmhkcdsg_4k" --bark-tint '#a89c88' --leaf-atlas "$leaves" --leaf-mean '#3b5428'
done

# Rebuild the understory too when its original hazel scan is installed.
if [ -f "$root/fab/tree_common_hazel_01_usd/Tree_Common_Hazel_01_A.usd" ] && [ -d "$root/fab/hazel_leaves_qgum42_2k" ]; then
    convert tree_common_hazel_01_usd/Tree_Common_Hazel_01_A.usd shrub \
        --bark "$root/fab/beech_bark_vmhkcdsg_4k" --leaf-atlas "$root/fab/hazel_leaves_qgum42_2k" \
        --height 3 --triangles 570000 --wood-share 0.62 --leaf-triangles 12
fi

# The broad-leaved low plants come from no scan.
blender --background --factory-startup --python-exit-code 1 --python "$(dirname "$tool")/grow_undergrowth.py" -- "$root/converted/undergrowth"
