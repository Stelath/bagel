#!/bin/sh
# Optional temperate summer canopy. Keep the original converted meshes for comparisons.
set -eu
root=${1:?usage: convert_summer.sh <assets folder> [--reference]}
tool=$(cd "$(dirname "$0")" && pwd)/convert_tree.py
out="$root/converted/summer"
spread=1
leaf_scale=1
resolution=1024
colour=--leaf-tint
if [ "${2:-}" = --reference ]; then
    out="$root/converted/foliage"
    spread=1.32
    leaf_scale=1.05
    resolution=2048
    colour=--leaf-mean
fi
mkdir -p "$out"
convert() {
    target=$5
    if [ "$colour" = --leaf-mean ]; then target=$8; fi
    budget=$6
    if [ "$colour" = --leaf-mean ]; then budget=$((budget * 3 / 2)); fi
    leaves="$root/fab/$4"
    if [ "$2" = beech ]; then
        if [ -d "$root/fab/beech_leaves" ]; then leaves="$root/fab/beech_leaves"
        elif [ -d "$root/dl3d/sources/fab/beech_leaves/files" ]; then leaves="$root/dl3d/sources/fab/beech_leaves/files"
        fi
    fi
    blender --background --factory-startup --python-exit-code 1 --python "$tool" -- \
        "$root/fab/$1" "$out/$2.glb" --bark "$root/fab/$3" --leaf-atlas "$leaves" \
        "$colour" "$target" --triangles "$budget" --height "$7" --prune-twigs --wood-share 0.25 --leaf-triangles 4 --leaf-texture-size "$resolution" --spread "$spread" --leaf-scale "$leaf_scale"
}
# Beech uses the smooth bark scan and the hazel sheet until a beech atlas is available.
convert tree_european_beech_01_usd/Tree_European_Beech_01_B.USD beech beech_bark_vmhkcdsg_4k hazel_leaves_qgum42_2k '#bbefec' 310000 16 '#466435'
convert tree_english_oak_forest_01_usd/Tree_English_Oak_Forest_01_B.usd oak oak_bark_thqpeg2s_4k oak_leaves_qkgnods2_2k '#a2e4ff' 360000 15 '#3b5830'
