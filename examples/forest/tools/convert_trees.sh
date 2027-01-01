#!/bin/sh
# Needs Blender and usdcat.
set -eu
root=${1:?usage: convert_trees.sh <assets folder>}
tool=$(cd "$(dirname "$0")" && pwd)/convert_tree.py
mkdir -p "$root/converted"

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
