#!/bin/bash
# 数据层自测
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
swiftc -target "$(uname -m)-apple-macosx14.0" Sources/Core/*.swift Tests/core/main.swift -o "$out/test"
"$out/test"
