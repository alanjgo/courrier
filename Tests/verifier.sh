#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
swift build --build-system native --product Courrier
bin_path="$(swift build --build-system native --show-bin-path)"
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macosx14.0" -o "$bin_path/verifier" \
    -F "$bin_path" -framework Sparkle -Xlinker -rpath -Xlinker @loader_path \
    -I "$bin_path/Modules" -Xlinker -filelist -Xlinker "$bin_path/Courrier.product/Objects.LinkFileList" \
    Tests/PrototypeChecks.swift Tests/CacheDisplayChecks.swift Tests/HTMLReaderChecks.swift
"$bin_path/verifier"
