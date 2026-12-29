#!/bin/bash
# Tests with a pretend keyboard and pretend text boxes (about 80 seconds).
# Nothing is shown and no real key is sent. Needs Apple Intelligence turned on.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cp ignore.default.txt "$tmp/ignore.txt"
swiftc -O -target arm64-apple-macos26.0 -D TESTING -o build/test main.swift sentence.swift feedback.swift tests/pretend.swift
CHATFIX_DIR="$tmp" ./build/test --pretend
