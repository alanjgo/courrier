#!/bin/sh
set -eu
cd "$(dirname "$0")"
swift build --build-system native --product Courrier
exec "$(swift build --build-system native --show-bin-path)/Courrier" --demo
