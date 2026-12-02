#!/bin/sh
set -eu

# Build both versions and print their answers if they match.
day_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
input=${1:-"$day_dir/input.txt"}
build_dir=$(mktemp -d)
trap 'rm -rf -- "$build_dir"' EXIT

clang -nostdlib -no-pie "$day_dir/fulminating_farmland.s" -o "$build_dir/asm"
clang -O3 -Wno-override-module "$day_dir/fulminating_farmland.ll" -o "$build_dir/ir"

"$build_dir/asm" < "$input" > "$build_dir/asm.out"
"$build_dir/ir" < "$input" > "$build_dir/ir.out"
cmp -- "$build_dir/asm.out" "$build_dir/ir.out"
cat -- "$build_dir/asm.out"
