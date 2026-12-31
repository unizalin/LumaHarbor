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
    # Any open copy counts, also one that was not started from Applications. The
    # program inside has the same name in LumaHarbor.app and in Rinascura.app.
    if app_is_open; then stop "Rinascura or LumaHarbor is open. Close it yourself, this script never does"; fi
    APPLICATIONS="${LUMAHARBOR_APPLICATIONS_DIR:-/Applications}"
    INSTALLED="${APPLICATIONS}/Rinascura.app"
    # LumaHarbor.app is the same app under its first name. Two of them would share one library.
    for name in LumaHarbor Rinascura; do
        [[ ! -L "${APPLICATIONS}/${name}.app" ]] || stop "${name}.app is a link, so it will not be replaced"
        [[ -e "${APPLICATIONS}/${name}.app" ]] || continue
        [[ "$(plutil -extract CFBundleIdentifier raw "${APPLICATIONS}/${name}.app/Contents/Info.plist" 2>/dev/null)" == org.lumaharbor.LumaHarbor ]] \
            || stop "${name}.app is a different app, so it will not be replaced"
    done
    DATA="${LUMAHARBOR_DATA_DIR:-${HOME}/Library/Application Support/LumaHarbor}"
else
    [[ -n "${DEVELOPMENT_TEAM:-}" ]] || stop "DEVELOPMENT_TEAM is not set"
    DEVICE="$(Scripts/ipad-app.py device)" || stop "exactly one iPad has to be reachable"
    ipad_has_to_be_closed() {
        local state
        state="$(Scripts/ipad-app.py state "${DEVICE}")" || stop "the state of the iPad app is not known"
        [[ "${state}" == closed* ]] || stop "Rinascura is open on the iPad. Close it in the app switcher"
    }
    ipad_has_to_be_closed
fi
echo "ready to install ${VERSION} from ${SHA} on ${TARGET}"
[[ -z "${2:-}" ]] || exit 0

if [[ "${TARGET}" == mac ]]; then
    Scripts/build-app-bundle.sh release
    BUILT="build/Rinascura.app"
    PLIST="${BUILT}/Contents/Info.plist"
else
    PAD=.build/ipad-release
    BUILT="${PAD}/Build/Products/Release-iphoneos/LumaHarborPad.app"
    PLIST="${BUILT}/Info.plist"
    mkdir -p "${PAD}"
    [[ ! -e "${BUILT}" ]] || trash "${BUILT}"
    (cd Apps && xcodebuild -project LumaHarborPad.xcodeproj -scheme LumaHarborPad -configuration Release \
        -destination generic/platform=iOS -derivedDataPath "${ROOT_DIR}/${PAD}" -allowProvisioningUpdates \
        "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}" COMPILER_INDEX_STORE_ENABLE=NO build) >"${PAD}/build.log" 2>&1 \
        || stop "the iPad build failed, see ${PAD}/build.log"
fi
[[ -z "$(git status --porcelain)" ]] || stop "the build changed files of the repository"
codesign --verify --deep --strict "${BUILT}" || stop "the signature is not valid"
[[ "$(plutil -extract CFBundleShortVersionString raw "${PLIST}") ($(plutil -extract CFBundleVersion raw "${PLIST}"))" == "${VERSION}" ]] \
    || stop "the build has another version"
[[ -n "$(find "${BUILT}" -maxdepth 4 -name '*.mlmodelc' -print -quit)" ]] || stop "the build has no sky model"
mkdir -p "${BACKUP}"

if [[ "${TARGET}" == mac ]]; then
    if app_is_open; then stop "the app was opened during the build"; fi
    [[ -f "${DATA}/library.sqlite" ]] || stop "there is no app data to protect at the expected place"
    ditto "${DATA}" "${BACKUP}/data"
    app_data compare "${DATA}" "${BACKUP}/data" --strict || stop "the backup is not identical"
    app_data sources "${DATA}" >"${BACKUP}/sources.txt"
    for name in LumaHarbor Rinascura; do
        [[ -e "${APPLICATIONS}/${name}.app" ]] || continue
        ditto "${APPLICATIONS}/${name}.app" "${BACKUP}/${name}.app"
        diff -r "${APPLICATIONS}/${name}.app" "${BACKUP}/${name}.app" || stop "the backup of the old app is not identical"
    done
    # The new app is complete before the old one goes, so a failed copy leaves the old one in place.
    STAGED="${APPLICATIONS}/.Rinascura-new.app"
    clear_staged() { [[ ! -e "${STAGED}" && ! -L "${STAGED}" ]] || trash "${STAGED}"; }
    clear_staged
    trap clear_staged EXIT
    ditto "${BUILT}" "${STAGED}" || stop "the new app could not be copied. The old one is still installed"
    diff -r "${BUILT}" "${STAGED}" || stop "the copy differs from the build. The old app is still installed"
    codesign --verify --deep --strict "${STAGED}" || stop "the signature of the copy is not valid. The old app is still installed"
    if app_is_open; then stop "the app was opened during the backup"; fi
    for name in LumaHarbor Rinascura; do
        [[ ! -e "${APPLICATIONS}/${name}.app" ]] || trash "${APPLICATIONS}/${name}.app" \
            || stop "${name}.app could not be moved to the Trash. The backup is in ${BACKUP}"
    done
    mv "${STAGED}" "${INSTALLED}" || stop "the new app could not be put in place. The old one is in ${BACKUP}"
    open -g "${INSTALLED}"
    sleep "${LUMAHARBOR_LAUNCH_WAIT:-12}"
    # Not grep -q: it closes the pipe early, which counts as a failure here.
    ps -axo comm= | grep -Fx "${INSTALLED}/Contents/MacOS/LumaHarbor" >/dev/null \
        || stop "the new app is not running. The old one is in ${BACKUP}"
    app_data compare "${BACKUP}/data" "${DATA}" || stop "app data changed. The backup is in ${BACKUP}"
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
    ipad_has_to_be_closed
    fetch Documents "${BACKUP}/data/Documents" || stop "the backup of the photos failed"
    fetch Library "${BACKUP}/data/Library" || stop "the backup of the app data failed"
    fetch "${SUPPORT}" "${BACKUP}/before" || stop "the second copy of the app data failed"
    [[ -f "${BACKUP}/before/LumaHarbor/library.sqlite" ]] || stop "the backup has no photo library"
    app_data compare "${BACKUP}/data/${SUPPORT}/LumaHarbor" "${BACKUP}/before/LumaHarbor" --strict \
        || stop "the app data is changing"
    ipad_has_to_be_closed
    xcrun devicectl device install app --device "${DEVICE}" "${BUILT}" >"${BACKUP}/install.log" 2>&1 \
        || stop "the installation failed, see ${BACKUP}/install.log"
    fetch "${SUPPORT}" "${BACKUP}/after-install" || stop "the app data could not be read after the installation"
    app_data compare "${BACKUP}/before/LumaHarbor" "${BACKUP}/after-install/LumaHarbor" --strict \
        || stop "the installation changed app data. The backup is in ${BACKUP}"
    xcrun devicectl device process launch --device "${DEVICE}" "${BUNDLE}" >"${BACKUP}/launch.log" 2>&1 \
        || stop "the new app does not start"
    sleep "${LUMAHARBOR_LAUNCH_WAIT:-12}"
    [[ "$(Scripts/ipad-app.py state "${DEVICE}")" == "open ${VERSION}" ]] || stop "the iPad does not run the new version"
    fetch "${SUPPORT}" "${BACKUP}/after-launch" || stop "the app data could not be read after the launch"
    fetch Documents "${BACKUP}/after-launch-documents" || stop "the photos could not be read after the launch"
    app_data compare "${BACKUP}/before/LumaHarbor" "${BACKUP}/after-launch/LumaHarbor" \
        || stop "app data changed. The backup is in ${BACKUP}"
    # An iPad without photos of its own has nothing to compare.
    [[ -z "$(find "${BACKUP}/data/Documents" "${BACKUP}/after-launch-documents" -type f -print -quit)" ]] \
        || app_data compare "${BACKUP}/data/Documents" "${BACKUP}/after-launch-documents" --strict \
        || stop "photos changed. The backup is in ${BACKUP}"
    trash "${BACKUP}/after-launch-documents"
fi
echo "PASS: ${VERSION} from ${SHA} is installed on ${TARGET}. Backup: ${BACKUP}"
