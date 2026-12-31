#!/bin/bash
#
# Wraps the SwiftPM executable in a real .app bundle.
#
# SwiftPM produces a bare Mach-O binary. SwiftUI runs from one, but without an
# Info.plist there is no bundle identifier, no proper activation policy and no
# Retina backing store — so anything you check by eye is checking the wrong
# thing. This script exists so `swift run` stays the fast path while manual QA
# gets a real app.
#
# Usage: Scripts/build-app-bundle.sh [debug|release]

set -euo pipefail

CONFIGURATION="${1:-release}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Rinascura"
# The program inside keeps its first name, see D-082.
EXECUTABLE_NAME="LumaHarbor"
BUILD_DIR="${ROOT_DIR}/build"
APP_DIR="${BUILD_DIR}/${APP_NAME}.app"
SCRATCH_PATH="${LUMAHARBOR_SCRATCH_PATH:-}"

SWIFT_BUILD_ARGS=(
    --configuration "${CONFIGURATION}"
    -Xswiftc -DLUMAHARBOR_APP_BUNDLE
)
if [[ -n "${SCRATCH_PATH}" ]]; then
    SWIFT_BUILD_ARGS+=(--scratch-path "${SCRATCH_PATH}")
fi

cd "${ROOT_DIR}"

echo "==> Building ${APP_NAME} (${CONFIGURATION})"
swift build "${SWIFT_BUILD_ARGS[@]}" --product "${EXECUTABLE_NAME}"

BINARY_DIR="$(swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path)"
BINARY_PATH="${BINARY_DIR}/${EXECUTABLE_NAME}"
if [[ ! -x "${BINARY_PATH}" ]]; then
    echo "error: built binary not found at ${BINARY_PATH}" >&2
    exit 1
fi

echo "==> Assembling ${APP_DIR}"
rm -rf "${APP_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS"
mkdir -p "${APP_DIR}/Contents/Resources"

cp "${BINARY_PATH}" "${APP_DIR}/Contents/MacOS/${EXECUTABLE_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${APP_DIR}/Contents/Info.plist"
# Writes Assets.car for macOS 26 and AppIcon.icns for older systems.
xcrun actool "${ROOT_DIR}/Resources/AppIcon.icon" --compile "${APP_DIR}/Contents/Resources" \
    --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist "${BINARY_DIR}/AppIcon-partial.plist" >/dev/null
for icon_file in AppIcon.icns Assets.car; do
    [[ -f "${APP_DIR}/Contents/Resources/${icon_file}" ]] || { echo "error: ${icon_file} was not built" >&2; exit 1; }
done
printf 'APPL????' > "${APP_DIR}/Contents/PkgInfo"
"${ROOT_DIR}/Scripts/bundle-sky-model.sh" "${APP_DIR}/Contents/Resources"

# App-bundle builds use Bundle.main.resourceURL instead of SwiftPM's generated
# absolute fallback path. All of them are required: Localization is used while
# the app menu is created, RawProcessingCore contains the compiled Metal
# kernels used for rendering, and AdjustmentUI contains the brand artwork.
REQUIRED_RESOURCE_BUNDLES=(
    "LumaHarbor_AdjustmentUI.bundle"
    "LumaHarbor_Localization.bundle"
    "LumaHarbor_RawProcessingCore.bundle"
)
for bundle_name in "${REQUIRED_RESOURCE_BUNDLES[@]}"; do
    source_bundle="${BINARY_DIR}/${bundle_name}"
    if [[ ! -d "${source_bundle}" ]]; then
        echo "error: required resource bundle not found: ${bundle_name}" >&2
        exit 1
    fi
    cp -R "${source_bundle}" "${APP_DIR}/Contents/Resources/"
done

if [[ "${CONFIGURATION}" == "release" ]]; then
    echo "==> Stripping release debug symbols"
    /usr/bin/strip -S "${APP_DIR}/Contents/MacOS/${EXECUTABLE_NAME}"
fi

# Ad-hoc signature. Enough for local runs; a distribution build needs a real
# identity and, if the app is ever sandboxed, the user-selected-files
# entitlement that security-scoped bookmarks require.
echo "==> Signing (ad-hoc)"
codesign --force --sign - --timestamp=none "${APP_DIR}" >/dev/null 2>&1 || {
    echo "warning: ad-hoc signing failed; the app may still run" >&2
}

echo "==> Done: ${APP_DIR}"
echo "    open \"${APP_DIR}\""
