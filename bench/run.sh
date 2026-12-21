#!/bin/sh
# Runs bench/voxel_bench.hirsel against the voxel package in PACKAGE (default: this
# checkout) with the hirsel executable HIRSEL.
set -eu
HIRSEL=$1
BENCH=$(cd "$(dirname "$0")" && pwd)
PACKAGE=$(cd "${2:-$BENCH/..}" && pwd)
WS=$(mktemp -d "${TMPDIR:-/tmp}/voxel-bench.XXXXXX")
trap 'rm -rf "$WS"' EXIT
mkdir "$WS/voxel" "$WS/bench"
cp "$PACKAGE"/*.hirsel "$PACKAGE/hirsel.hdata" "$PACKAGE/hirsel.lock" "$WS/voxel/"
cp "$BENCH/voxel_bench.hirsel" "$BENCH/hirsel.hdata" "$WS/bench/"
sed -i 's#path: "\.\."#path: "../voxel"#' "$WS/bench/hirsel.hdata"
echo 'pkg_v1.Workspace(members: ["voxel", "bench"])' > "$WS/hirsel.hdata"
cd "$WS/bench"
"$HIRSEL" lock . >/dev/null
"$HIRSEL" run . --release --grant Clock --grant Stdout
