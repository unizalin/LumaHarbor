#!/bin/bash
#
# Opens a test copy of the Mac app that cannot reach the real photo library.
#
# The copy gets its own bundle identifier, and its home folder is written into
# its Info.plist. `open --env` is not enough: macOS can start the app a second
# time without it, which once opened the real library.
#
# Usage: Scripts/run-isolated-mac.sh <test folder> [app, default build/LumaHarbor.app]
#        CHECK_ONLY=1 prepares and checks the copy without opening it.
#
# The app data is in <test folder>/home. Photo sources have to be inside
# <test folder> too, otherwise the copy is not opened.
#
# macOS ties the access to a photo folder to the signing identifier. A tool that
# prepares a test library needs the one below, or the folder shows as offline.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
stop() { echo "error: $1" >&2; exit 1; }
# Prints the process of the test copy. pgrep would read the path as a pattern.
# awk reads to the end: a pipe that closes early counts as a failure here.
copy_pid() {
    ps -axo pid=,comm= | PREFIX="${COPY}/Contents/MacOS/" awk '
        { pid = $1; sub(/^ *[0-9]+ /, "") }
        !found && index($0, ENVIRON["PREFIX"]) == 1 { print pid; found = 1 }'
}

[[ -n "${1:-}" ]] || stop "name a test folder"
APP="${2:-${ROOT_DIR}/build/LumaHarbor.app}"
[[ -f "${APP}/Contents/Info.plist" ]] || stop "no app at ${APP}"
mkdir -p "$1"
TEST="$(cd "$1" && pwd -P)"
USER_HOME="$(cd ~ && pwd -P)"
case "${USER_HOME}/" in "${TEST}/"*) stop "the test folder contains the home folder" ;; esac
case "${TEST}/" in "${USER_HOME}/Library/"*) stop "the test folder is inside the Library folder" ;; esac

DATA="${TEST}/home/Library/Application Support/LumaHarbor"
mkdir -p "${DATA}"
[[ "$(cd "${DATA}" && pwd -P)" == "${DATA}" ]] || stop "the app data folder is a link to another place"
[[ -z "$(find "${DATA}" -type l -print -quit)" ]] || stop "the app data contains a link"
/usr/bin/env python3 "${ROOT_DIR}/Scripts/app-data.py" outside "${DATA}" "${TEST}" \
    || stop "a photo source of the test library is outside the test folder"

COPY="${TEST}/LumaHarborTest.app"
if [[ -n "$(copy_pid)" ]]; then stop "the test copy is already open"; fi
[[ ! -e "${COPY}" ]] || trash "${COPY}"
ditto "${APP}" "${COPY}"
PLIST="${COPY}/Contents/Info.plist"
IDENTIFIER="local.lumaharbor.isolated-test"
plutil -replace CFBundleIdentifier -string "${IDENTIFIER}" "${PLIST}"
plutil -replace CFBundleName -string LumaHarborTest "${PLIST}"
plutil -replace CFBundleDisplayName -string LumaHarborTest "${PLIST}"
plutil -replace LSEnvironment -json "$(python3 -c 'import json,sys; print(json.dumps({"CFFIXED_USER_HOME": sys.argv[1]}))' "${TEST}/home")" "${PLIST}"
codesign --force --deep --sign - "${COPY}" 2>/dev/null || stop "signing the copy failed"

# Read everything back before the copy may open.
[[ "$(plutil -extract CFBundleIdentifier raw "${PLIST}")" == "${IDENTIFIER}" ]] || stop "wrong bundle identifier"
[[ "$(plutil -extract LSEnvironment.CFFIXED_USER_HOME raw "${PLIST}")" == "${TEST}/home" ]] || stop "wrong home folder"
codesign --verify --deep --strict "${COPY}" || stop "the signature of the copy is not valid"
echo "isolated copy is ready: ${COPY}"
[[ -z "${CHECK_ONLY:-}" ]] || exit 0

open -g "${COPY}"
PID=""
OPENED=""
for _ in $(seq 60); do
    sleep 0.25
    PID="$(copy_pid)"
    [[ -n "${PID}" ]] || continue
    OPENED="$(lsof -p "${PID}" -Fn 2>/dev/null | sed -n 's/^n//p' | grep '/library\.sqlite$' | sort -u || true)"
    [[ -z "${OPENED}" ]] || break
done
[[ -n "${PID}" ]] || stop "the copy did not start"
if [[ "${OPENED}" != "${DATA}/library.sqlite" ]]; then
    kill "${PID}"
    stop "the copy did not open the test library, so it was closed"
fi
echo "open with the test library only, pid ${PID}"
