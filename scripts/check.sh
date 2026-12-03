#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
BUILD_DIR="${MINI_JARVIS_BUILD_DIR:-${TMPDIR:-/tmp}/mini-jarvis-build-$(id -u)}"
swift run --scratch-path "$BUILD_DIR" MiniJarvisChecks "$@"
