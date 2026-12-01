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

echo "== SwiftUI imports in LumaRetailApp"
# swiftc -parse does not resolve imports, so a file that uses SwiftUI without
# importing it parses cleanly here and only fails in Xcode (run 3 attempt 2:
# DiscountSheet.swift). Fail locally instead of on the runner.
swiftui_markers=(
    ': View'
    'some View'
    '@ObservedObject'
    '@StateObject'
    '@Environment('
    '@FocusState'
    '@State '
    'ViewModifier'
    'NavigationStack'
    'VStack'
    'HStack'
    'Button('
)
missing_swiftui_import=0
while IFS= read -r file; do
    if grep -qE '^[[:space:]]*import SwiftUI[[:space:]]*$' "$file"; then
        continue
    fi
    for marker in "${swiftui_markers[@]}"; do
        if grep -qF -- "$marker" "$file"; then
            echo "missing import SwiftUI: $file uses '$marker'" >&2
            missing_swiftui_import=1
            break
        fi
    done
done < <(find "$root/LumaRetailApp" -name '*.swift' | sort)
if [[ "$missing_swiftui_import" -ne 0 ]]; then
    echo "SwiftUI import guard failed: add 'import SwiftUI' to each file listed above" >&2
    exit 1
fi
echo "SwiftUI imports ok"

echo "== swiftc -parse app and UI test sources"
# The UI test target only compiles on the runner (its scheme entry is
# buildForTesting), and XCTest types cannot be resolved on Linux, so a syntax
# error there would cost a full run. Parse both trees here.
while IFS= read -r file; do
    swiftc -parse "$file"
    echo "parse ok: $file"
done < <(find "$root/LumaRetailApp" "$root/LumaRetailUITests" -name '*.swift' | sort)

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
