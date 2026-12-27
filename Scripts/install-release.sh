#!/bin/bash
#
# Builds the release app from a commit on origin/main and installs it on this
# Mac or on the connected iPad. The app data is backed up first and compared
# afterwards.
#
# Usage: Scripts/install-release.sh mac|ipad [--check]
#        --check stops before anything is built, backed up or installed.
#
# Needs LUMAHARBOR_SKY_MODEL_DIR, and for the iPad also DEVELOPMENT_TEAM.
# The backups go to LUMAHARBOR_BACKUP_DIR, default ~/LumaHarbor-backups.

set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"
stop() { echo "error: $1" >&2; exit 1; }
app_data() { /usr/bin/env python3 Scripts/app-data.py "$@"; }
hide_ids() { sed -E 's/[0-9A-Fa-f]{8}-[0-9A-Fa-f-]{16,}/<id>/g'; }
app_is_open() { pgrep -x LumaHarbor >/dev/null; }

TARGET="${1:-}"
[[ "${TARGET}" == mac || "${TARGET}" == ipad ]] || stop "say mac or ipad"
[[ -z "${2:-}" || "$2" == --check ]] || stop "unknown option $2"
[[ -z "$(git status --porcelain)" ]] || stop "there are uncommitted changes"
git fetch -q origin main
git merge-base --is-ancestor HEAD origin/main || stop "this commit is not on origin/main"
SHA="$(git rev-parse --short=8 HEAD)"
VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist) ($(plutil -extract CFBundleVersion raw Resources/Info.plist))"
[[ -n "$(find "${LUMAHARBOR_SKY_MODEL_DIR:-/nonexistent}" -maxdepth 2 -name coremldata.bin -print -quit 2>/dev/null)" ]] \
    || stop "LUMAHARBOR_SKY_MODEL_DIR has no sky model"
BACKUPS="${LUMAHARBOR_BACKUP_DIR:-${HOME}/LumaHarbor-backups}"
BACKUP="${BACKUPS}/${TARGET}-before-${SHA}"
[[ ! -e "${BACKUP}" ]] || stop "there is already a backup named ${TARGET}-before-${SHA}"
mkdir -p "${BACKUPS}"
[[ "$(df -g "${BACKUPS}" | awk 'NR == 2 { print $4 }')" -ge 10 ]] || stop "less than 10 GB free"

if [[ "${TARGET}" == mac ]]; then
    # Any open LumaHarbor counts, also one that was not started from Applications.
    if app_is_open; then stop "LumaHarbor is open. Close it yourself, this script never does"; fi
    INSTALLED="${LUMAHARBOR_APPLICATIONS_DIR:-/Applications}/LumaHarbor.app"
    DATA="${LUMAHARBOR_DATA_DIR:-${HOME}/Library/Application Support/LumaHarbor}"
else
    [[ -n "${DEVELOPMENT_TEAM:-}" ]] || stop "DEVELOPMENT_TEAM is not set"
    DEVICE="$(xcrun devicectl list devices 2>/dev/null | grep -w iPad | grep physical | grep -v unavailable \
        | grep -oE '[0-9A-F]{8}-[0-9A-F-]{16,}' || true)"
    [[ "$(grep -c . <<<"${DEVICE}")" == 1 ]] || stop "exactly one iPad has to be reachable"
fi
echo "ready to install ${VERSION} from ${SHA} on ${TARGET}"
[[ -z "${2:-}" ]] || exit 0

if [[ "${TARGET}" == mac ]]; then
    Scripts/build-app-bundle.sh release
    BUILT="build/LumaHarbor.app"
    PLIST="${BUILT}/Contents/Info.plist"
else
    PAD=.build/ipad-release
    mkdir -p "${PAD}"
    (cd Apps && xcodebuild -project LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release \
        -destination generic/platform=iOS -derivedDataPath "${ROOT_DIR}/${PAD}" -allowProvisioningUpdates \
        "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}" COMPILER_INDEX_STORE_ENABLE=NO build) >"${PAD}/build.log" 2>&1 \
        || stop "the iPad build failed, see ${PAD}/build.log"
    BUILT="${PAD}/Build/Products/Release-iphoneos/LumaHarborPad.app"
    PLIST="${BUILT}/Info.plist"
fi
[[ -z "$(git status --porcelain)" ]] || stop "the build changed files of the repository"
codesign --verify --deep --strict "${BUILT}" || stop "the signature is not valid"
[[ "$(plutil -extract CFBundleShortVersionString raw "${PLIST}") ($(plutil -extract CFBundleVersion raw "${PLIST}"))" == "${VERSION}" ]] \
    || stop "the build has another version"
[[ -n "$(find "${BUILT}" -maxdepth 4 -name '*.mlmodelc' -print -quit)" ]] || stop "the build has no sky model"
mkdir -p "${BACKUP}"

if [[ "${TARGET}" == mac ]]; then
    if app_is_open; then stop "LumaHarbor was opened during the build"; fi
    ditto "${DATA}" "${BACKUP}/data"
    app_data compare "${DATA}" "${BACKUP}/data" --strict || stop "the backup is not identical"
    app_data sources "${DATA}" >"${BACKUP}/sources.txt"
    if [[ -e "${INSTALLED}" ]]; then
        ditto "${INSTALLED}" "${BACKUP}/LumaHarbor.app"
        diff -r "${INSTALLED}" "${BACKUP}/LumaHarbor.app" || stop "the backup of the old app is not identical"
    fi
    if app_is_open; then stop "LumaHarbor was opened during the backup"; fi
    [[ ! -e "${INSTALLED}" ]] || trash "${INSTALLED}"
    ditto "${BUILT}" "${INSTALLED}"
    diff -r "${BUILT}" "${INSTALLED}" || stop "the installed app differs from the build"
    codesign --verify --deep --strict "${INSTALLED}" || stop "the signature of the installed app is not valid"
    open -g "${INSTALLED}"
    sleep "${LUMAHARBOR_LAUNCH_WAIT:-12}"
    app_is_open || stop "the new app is not running. The old one is in ${BACKUP}"
    app_data compare "${BACKUP}/data" "${DATA}" || stop "app data is missing. The backup is in ${BACKUP}"
    app_data sources "${DATA}" | diff "${BACKUP}/sources.txt" - || stop "photos or edits changed. The backup is in ${BACKUP}"
    cat "${BACKUP}/sources.txt"
else
    BUNDLE=org.lumaharbor.LumaHarborPad
    fetch() {
        mkdir -p "$(dirname "$2")"
        xcrun devicectl device copy from --device "${DEVICE}" --domain-type appDataContainer \
            --domain-identifier "${BUNDLE}" --source "$1" --destination "$2" --timeout 500 >"$2.log" 2>&1
    }
    SUPPORT="Library/Application Support"
    fetch Documents "${BACKUP}/data/Documents" || stop "the backup of the photos failed"
    fetch Library "${BACKUP}/data/Library" || stop "the backup of the app data failed"
    fetch "${SUPPORT}" "${BACKUP}/before" || stop "the second copy of the app data failed"
    app_data compare "${BACKUP}/data/${SUPPORT}/LumaHarbor" "${BACKUP}/before/LumaHarbor" --strict \
        || stop "the app data is changing. Close LumaHarbor on the iPad"
    xcrun devicectl device install app --device "${DEVICE}" "${BUILT}" >"${BACKUP}/install.log" 2>&1 \
        || { hide_ids <"${BACKUP}/install.log" | tail -4; stop "the installation failed"; }
    fetch "${SUPPORT}" "${BACKUP}/after-install" || stop "the app data could not be read after the installation"
    app_data compare "${BACKUP}/before/LumaHarbor" "${BACKUP}/after-install/LumaHarbor" --strict \
        || stop "the installation changed app data. The backup is in ${BACKUP}"
    xcrun devicectl device process launch --device "${DEVICE}" "${BUNDLE}" >"${BACKUP}/launch.log" 2>&1 \
        || stop "the new app does not start"
    sleep 12
    xcrun devicectl device info apps --device "${DEVICE}" --json-output "${BACKUP}/apps.json" >/dev/null 2>&1
    xcrun devicectl device info processes --device "${DEVICE}" --json-output "${BACKUP}/processes.json" >/dev/null 2>&1
    python3 - "${BACKUP}" "${BUNDLE}" "${VERSION}" <<'PYTHON' || stop "the iPad does not run the new version"
import json, sys
folder, bundle, version = sys.argv[1:]
apps = json.load(open(folder + "/apps.json"))["result"]["apps"]
running = [p.get("executable", "") for p in json.load(open(folder + "/processes.json"))["result"]["runningProcesses"]]
app = next(a for a in apps if a["bundleIdentifier"] == bundle)
container = app["url"].rstrip("/").split("/")[-2]
sys.exit(f"{app['version']} ({app['bundleVersion']})" != version or not any(container in p for p in running))
PYTHON
    fetch "${SUPPORT}" "${BACKUP}/after-launch" || stop "the app data could not be read after the launch"
    fetch Documents "${BACKUP}/after-launch-documents" || stop "the photos could not be read after the launch"
    app_data compare "${BACKUP}/before/LumaHarbor" "${BACKUP}/after-launch/LumaHarbor" \
        || stop "app data is missing. The backup is in ${BACKUP}"
    app_data compare "${BACKUP}/data/Documents" "${BACKUP}/after-launch-documents" --strict \
        || stop "photos changed. The backup is in ${BACKUP}"
    trash "${BACKUP}/after-launch-documents"
fi
echo "PASS: ${VERSION} from ${SHA} is installed on ${TARGET}. Backup: ${BACKUP}"
