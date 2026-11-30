#!/usr/bin/env bash
# Linux verification for the Luma Retail candidate.
#
# Requirements:
#   - swift 6.4.x on PATH (see TOOLCHAIN.md)
#   - libsqlite3 runtime at /usr/lib/x86_64-linux-gnu/libsqlite3.so.0, or
#     libsqlite3-dev installed (then the symlink fallback is unnecessary)
#
# Runs one heavy job at a time: parse, LumaStore tests, LumaDomain tests.

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
link_dir="${TMPDIR:-/tmp}/luma-sqlite-link"
mkdir -p "$link_dir"
if [[ ! -e "$link_dir/libsqlite3.so" ]]; then
    runtime="$(ldconfig -p | awk '/libsqlite3\.so\.0 /{print $NF; exit}')"
    if [[ -n "$runtime" ]]; then
        ln -sf "$runtime" "$link_dir/libsqlite3.so"
    fi
fi

echo "== swift --version"
swift --version

echo "== swiftc -parse LumaRetailApp"
while IFS= read -r file; do
    swiftc -parse "$file"
    echo "parse ok: $file"
done < <(find "$root/LumaRetailApp" -name '*.swift' | sort)

echo "== LumaStore clean build and test"
cd "$root/Packages/LumaStore"
rm -rf .build .swiftpm
swift build -Xlinker -L"$link_dir"
swift test -Xlinker -L"$link_dir"

echo "== LumaDomain clean build and test"
cd "$root/Packages/LumaDomain"
rm -rf .build .swiftpm
swift build
swift test

echo "all Linux checks passed"
