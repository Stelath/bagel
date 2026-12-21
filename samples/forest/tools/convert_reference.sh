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
        "$root/fab/$src" "$out/$name.glb" --leaf-texture-size 2048 --prune-twigs "$@"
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

# Rebuild the understory too when its original hazel scan is installed.
if [ -f "$root/fab/tree_common_hazel_01_usd/Tree_Common_Hazel_01_A.usd" ] && [ -d "$root/fab/hazel_leaves_qgum42_2k" ]; then
    convert tree_common_hazel_01_usd/Tree_Common_Hazel_01_A.usd shrub \
        --bark "$root/fab/beech_bark_vmhkcdsg_4k" --leaf-atlas "$root/fab/hazel_leaves_qgum42_2k" \
        --height 3 --triangles 570000 --wood-share 0.62 --leaf-triangles 12
fi
