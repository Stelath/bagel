#!/bin/sh
# Converts the scanned trees of an -Dassets folder with convert_tree.py, which needs Blender and usdcat:
#   tools/convert_trees.sh <assets folder>
# writes converted/broadleaf.glb and converted/shrub.glb there (and the leaf textures beside them), which
# `zig build -Dassets=<assets folder>` then bakes in place of Poly Haven's. Run it again after adding texture sets.
#
# Each tree takes the first texture set found, in this order:
#   broadleaf, English Oak variant B, 15 m: bark fab/*oak_bark*, else Poly Haven bark_brown_02;
#     leaves fab/*oak_leaves*, else Poly Haven tree_small_02's leaves, else a generated palette;
#   shrub, Common Hazel variant A at 3 m: bark fab/*beech_bark* (smooth and grey like hazel's), else bark_brown_02
#     greyed; leaves fab/*hazel_leaves*, else tree_small_02's, else the palette.
# Several sets can match (oak leaves come green, dried and as twigs): name the folder to use in OAK_LEAVES,
# OAK_BARK, HAZEL_LEAVES or HAZEL_BARK to choose by look.
set -eu
root=${1:?usage: convert_trees.sh <assets folder>}
tool=$(cd "$(dirname "$0")" && pwd)/convert_tree.py
mkdir -p "$root/converted"

# The first folder under fab/ matching the pattern, else the fallback if it exists, else nothing.
pick() {
    for d in "$root"/fab/$1; do
        if [ -d "$d" ]; then echo "$d"; return; fi
    done
    if [ -n "${2:-}" ] && [ -d "$2" ]; then echo "$2"; fi
}

convert() {
    usd=$1 out=$2 bark=$3 leaves=$4
    shift 4
    echo "$out: bark ${bark:-none}, leaves ${leaves:-palette}"
    blender --background --factory-startup --python "$tool" -- "$root/fab/$usd" "$root/converted/$out" \
        ${bark:+--bark "$bark"} ${leaves:+--leaf-atlas "$leaves"} "$@"
}

poly_leaves="$root/polyhaven/models/tree_small_02/textures"
convert tree_english_oak_forest_01_usd/Tree_English_Oak_Forest_01_B.usd broadleaf.glb \
    "${OAK_BARK:-$(pick '*oak_bark*' "$root/polyhaven/textures/bark_brown_02")}" "${OAK_LEAVES:-$(pick '*oak_leaves*' "$poly_leaves")}" \
    --triangles 600000
beech=${HAZEL_BARK:-$(pick '*beech_bark*')}
tint=
[ -n "$beech" ] || tint="--bark-tint #b8b0a8"
convert tree_common_hazel_01_usd/Tree_Common_Hazel_01_A.usd shrub.glb \
    "${beech:-$root/polyhaven/textures/bark_brown_02}" "${HAZEL_LEAVES:-$(pick '*hazel_leaves*' "$poly_leaves")}" \
    --height 3 --triangles 250000 $tint
