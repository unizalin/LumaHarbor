#!/bin/bash
#
# Draws the app icons and the brand artwork of the app again, from the approved
# vector files in Resources/Brand. Run it after one of those files changed, and
# commit what it writes. Scripts/build-app-bundle.sh and Xcode compile the icons.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
xcrun swift "${ROOT_DIR}/Scripts/generate-brand-assets.swift" "${ROOT_DIR}"
