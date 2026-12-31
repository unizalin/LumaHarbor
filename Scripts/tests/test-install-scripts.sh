#!/bin/bash
# Runs the install and the isolation script against a made-up app, library and
# repository in a temporary folder. Never touches the real app or its data.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'trash "${TMP}"' EXIT
FAILURES=0
SEEN=""

# check <description> <expected exit code> <expected text> <command...>
check() {
    local name="$1" code="$2" text="$3" output result
    shift 3
    output="$("$@" 2>&1)"
    result=$?
    if [[ "${result}" == "${code}" && "${output}" == *"${text}"* ]]; then
        echo "PASS ${name}"
    else
        echo "FAIL ${name}: exit ${result}, ${output}"
        FAILURES=$((FAILURES + 1))
    fi
}
is() { check "$1" 0 "" test "$2" == "$3"; }

library() { # <app data folder> <photo folder>
    mkdir -p "$1/bookmarks" "$2/.lumaharbor/edits"
    echo raw >"$2/A.ARW"
    echo '{"exposure":1}' >"$2/.lumaharbor/edits/a.json"
    python3 - "$1" "$2" <<'PYTHON'
import json, sqlite3, sys
data, photos = sys.argv[1:]
json.dump({"lastKnownPath": photos}, open(data + "/bookmarks/one.json", "w"))
c = sqlite3.connect(data + "/library.sqlite")
c.execute("create table library (id text, root_path text)")
c.execute("insert into library values ('L', ?)", (photos,))
c.execute("create table photo (photo_id text, rating integer, last_seen_at integer)")
c.executemany("insert into photo values (?, ?, 1)", [("a", 1), ("b", 2)])
c.commit()
PYTHON
}
app() { # <bundle> <content>
    mkdir -p "$1/Contents/MacOS" "$1/Contents/Resources/Sky.mlmodelc"
    cp /usr/bin/true "$1/Contents/MacOS/LumaHarbor"
    cp "${ROOT_DIR}/Resources/Info.plist" "$1/Contents/Info.plist"
    echo "$2" >"$1/Contents/Resources/content.txt"
    codesign --force --deep --sign - "$1" 2>/dev/null
}

# --- run-isolated-mac.sh
ISOLATED="${ROOT_DIR}/Scripts/run-isolated-mac.sh"
export CHECK_ONLY=1
app "${TMP}/Built.app" new
T="${TMP}/isolated"
library "${T}/home/Library/Application Support/LumaHarbor" "${T}/photos"
check "isolated: a good test folder is accepted" 0 "isolated copy is ready" "${ISOLATED}" "${T}" "${TMP}/Built.app"
is "isolated: the copy has its own identifier" \
    "$(plutil -extract CFBundleIdentifier raw "${T}/RinascuraTest.app/Contents/Info.plist")" local.lumaharbor.isolated-test
is "isolated: the copy has the test home folder" \
    "$(plutil -extract LSEnvironment.CFFIXED_USER_HOME raw "${T}/RinascuraTest.app/Contents/Info.plist")" "${T}/home"
check "isolated: the home folder is refused" 1 "contains the home folder" "${ISOLATED}" "${HOME}" "${TMP}/Built.app"
check "isolated: the Library folder is refused" 1 "inside the Library folder" "${ISOLATED}" "${HOME}/Library/Caches" "${TMP}/Built.app"
T="${TMP}/outside"
library "${T}/home/Library/Application Support/LumaHarbor" "${TMP}/real-photos"
check "isolated: photos outside the test folder are refused" 1 "outside the test folder" "${ISOLATED}" "${T}" "${TMP}/Built.app"
check "isolated: nothing was prepared for them" 1 "" test -e "${T}/RinascuraTest.app"
T="${TMP}/linked"
library "${TMP}/real-data" "${T}/photos"
mkdir -p "${T}/home/Library/Application Support"
ln -s "${TMP}/real-data" "${T}/home/Library/Application Support/LumaHarbor"
check "isolated: linked app data is refused" 1 "link" "${ISOLATED}" "${T}" "${TMP}/Built.app"
unset CHECK_ONLY

# --- install-release.sh, with stand-ins for the programs that touch the system
STUBS="${TMP}/stubs"
mkdir -p "${STUBS}" "${TMP}/model/Sky.mlmodelc"
touch "${TMP}/model/Sky.mlmodelc/coremldata.bin"
stub() { { echo '#!/bin/bash'; cat; } >"${STUBS}/$1"; chmod +x "${STUBS}/$1"; }
stub pgrep <<<'test -e "$STATE/running"'
# A Mac runs hundreds of processes. Those after the match show whether the
# reader of the pipe stays until the end.
stub ps <<<'[[ ! -e "$STATE/running" ]] || cat "$STATE/running"; seq -f "%.0f /usr/libexec/other" 30000'
stub lsof <<<'echo "n$(cat "$STATE/opened")"'
stub open <<<'echo "$2/Contents/MacOS/LumaHarbor" >"$STATE/running"; [[ ! -e "$STATE/on-open" ]] || bash "$STATE/on-open"'
stub xcodebuild <<<'[[ ! -e "$STATE/on-build" ]] || bash "$STATE/on-build"; mkdir -p "$BUILT_PAD"; ditto "$STATE/repo/prebuilt/LumaHarborPad.app" "$BUILT_PAD"'
cat >"${STUBS}/xcrun" <<'PYTHON'
#!/usr/bin/env python3
# A made-up iPad: its files are in $STATE/ipad.
import json, os, plistlib, shutil, subprocess, sys
state, a = os.environ["STATE"], sys.argv[2:]
option = lambda name: a[a.index(name) + 1]
running = os.path.exists(state + "/ipad-running")
def hook(name):
    if os.path.exists(f"{state}/{name}"): subprocess.run(["bash", f"{state}/{name}"], check=True)
if a[:2] == ["list", "devices"]:
    kinds = [("iPad", "simulated", "connected"), ("iPad", "physical", "unavailable")] + [("iPad", "physical", "connected")] * int(os.environ.get("IPADS", "1"))
    result = {"devices": [{"identifier": f"DEVICE-{n}", "hardwareProperties": {"deviceType": k, "reality": r},
                           "connectionProperties": {"tunnelState": t}} for n, (k, r, t) in enumerate(kinds)]}
elif a[:3] == ["device", "info", "apps"]:
    assert option("--device") == "DEVICE-2"
    info = plistlib.load(open(state + "/ipad/App.app/Info.plist", "rb"))
    result = {"apps": [{"bundleIdentifier": "org.lumaharbor.LumaHarborPad", "url": "file:///containers/ABC/LumaHarborPad.app/",
                        "version": info["CFBundleShortVersionString"], "bundleVersion": info["CFBundleVersion"]}]}
elif a[:3] == ["device", "info", "processes"]:
    result = {"runningProcesses": [{"executable": "file:///other"}] + [{"executable": "file:///containers/ABC/LumaHarborPad.app/LumaHarborPad"}] * running}
elif a[:3] == ["device", "copy", "from"]:
    shutil.copytree(f"{state}/ipad/" + option("--source"), option("--destination")); hook("on-copy"); sys.exit()
elif a[:3] == ["device", "install", "app"]:
    shutil.rmtree(state + "/ipad/App.app"); shutil.copytree(a[-1], state + "/ipad/App.app"); hook("on-install"); sys.exit()
elif a[:3] == ["device", "process", "launch"]:
    open(state + "/ipad-running", "w"); hook("on-open"); sys.exit()
json.dump({"result": result}, open(option("--json-output"), "w"))
PYTHON
chmod +x "${STUBS}/xcrun"

# The test copy, opened with stand-ins for ps, open and lsof
T="${TMP}/isolated"
COPY_PROCESS="${T}/RinascuraTest.app/Contents/MacOS/LumaHarbor"
S="${TMP}/open-copy"
mkdir -p "${S}"
isolated() { env PATH="${STUBS}:${PATH}" STATE="${S}" "${ISOLATED}" "${T}" "${TMP}/Built.app"; }
sleep 300 & SLEEPER=$!
echo "echo '${SLEEPER} ${COPY_PROCESS}' >\"\$STATE/running\"" >"${S}/on-open"
echo "${T}/home/Library/Application Support/LumaHarbor/library.sqlite" >"${S}/opened"
check "isolated: opening it works" 0 "open with the test library only, pid ${SLEEPER}" isolated
check "isolated: an open copy is not replaced" 1 "already open" isolated
rm "${S}/running"
echo "/elsewhere/library.sqlite" >"${S}/opened"
check "isolated: a copy with another library is closed" 1 "so it was closed" isolated
sleep 0.2
check "isolated: that copy is gone" 1 "" kill -0 "${SLEEPER}"
kill "${SLEEPER}" 2>/dev/null || true

fresh() { # a new repository, installed app and library
    S="${TMP}/case$((++CASE))"
    mkdir -p "${S}/Applications" "${S}/repo/Scripts" "${S}/repo/Resources"
    git init -q --bare "${S}/origin.git"
    mkdir -p "${S}/repo/Apps"; touch "${S}/repo/Apps/project"
    cp "${ROOT_DIR}"/Scripts/{install-release.sh,app-data.py,ipad-app.py} "${S}/repo/Scripts/"
    cp "${ROOT_DIR}/Resources/Info.plist" "${S}/repo/Resources/"
    app "${S}/repo/prebuilt/Rinascura.app" new
    printf '#!/bin/bash\nmkdir -p build\nditto prebuilt/Rinascura.app build/Rinascura.app\n' >"${S}/repo/Scripts/build-app-bundle.sh"
    chmod +x "${S}/repo/Scripts/build-app-bundle.sh"
    printf 'build\n.build\n' >"${S}/repo/.gitignore"
    app "${S}/repo/prebuilt/LumaHarborPad.app" new
    # An iPad app has no Contents folder.
    mv "${S}/repo/prebuilt/LumaHarborPad.app/Contents" "${S}/pad"; rmdir "${S}/repo/prebuilt/LumaHarborPad.app"
    mkdir -p "${S}/repo/prebuilt/LumaHarborPad.app/Sky.mlmodelc"
    cp "${S}/pad/MacOS/LumaHarbor" "${S}/pad/Info.plist" "${S}/repo/prebuilt/LumaHarborPad.app/"
    codesign --force --sign - "${S}/repo/prebuilt/LumaHarborPad.app" 2>/dev/null
    git -C "${S}/repo" init -q -b main
    git -C "${S}/repo" add -A
    git -C "${S}/repo" -c user.name=t -c user.email=t@example.com commit -q -m one
    git -C "${S}/repo" remote add origin "${S}/origin.git"
    git -C "${S}/repo" push -q origin main
    app "${S}/Applications/LumaHarbor.app" old
    library "${S}/data" "${S}/photos"
    ditto "${S}/repo/prebuilt/LumaHarborPad.app" "${S}/ipad/App.app"
    plutil -replace CFBundleVersion -string 1 "${S}/ipad/App.app/Info.plist"
    ditto "${S}/data" "${S}/ipad/Library/Application Support/LumaHarbor"
    ditto "${S}/photos" "${S}/ipad/Documents"
}
install_ipad() {
    env PATH="${STUBS}:${PATH}" STATE="${S}" LUMAHARBOR_LAUNCH_WAIT=0 DEVELOPMENT_TEAM=TESTTEAM \
        BUILT_PAD="${S}/repo/.build/ipad-release/Build/Products/Release-iphoneos/LumaHarborPad.app" \
        LUMAHARBOR_BACKUP_DIR="${S}/backups" LUMAHARBOR_SKY_MODEL_DIR="${TMP}/model" \
        "${S}/repo/Scripts/install-release.sh" ipad "$@"
}
install_mac() {
    env PATH="${STUBS}:${PATH}" STATE="${S}" LUMAHARBOR_LAUNCH_WAIT=0 LUMAHARBOR_APPLICATIONS_DIR="${S}/Applications" \
        LUMAHARBOR_DATA_DIR="${S}/data" LUMAHARBOR_BACKUP_DIR="${S}/backups" LUMAHARBOR_SKY_MODEL_DIR="${TMP}/model" \
        "${S}/repo/Scripts/install-release.sh" mac "$@"
}
content() { cat "${S}/Applications/$1.app/Contents/Resources/content.txt"; }
installed() { cat "${S}/Applications/LumaHarbor.app/Contents/Resources/content.txt"; }
CASE=0

fresh
check "install: --check changes nothing" 0 "ready to install" install_mac --check
is "install: the old app is still there after --check" "$(installed)" old
check "install: the whole way works" 0 "PASS" install_mac
is "install: the new app is installed" "$(content Rinascura)" new
is "install: only the new name is left" "$(ls "${S}/Applications")" Rinascura.app
is "install: the old app is in the backup" "$(cat "${S}"/backups/mac-before-*/LumaHarbor.app/Contents/Resources/content.txt)" old
check "install: the library is unchanged" 0 "IDENTICAL" python3 "${ROOT_DIR}/Scripts/app-data.py" compare "${S}"/backups/mac-before-*/data "${S}/data" --strict

fresh; app "${S}/Applications/Rinascura.app" newer; mv "${S}/Applications/LumaHarbor.app" "${S}/elsewhere.app"
check "install: a renamed app is updated" 0 "PASS" install_mac
is "install: the update is installed" "$(content Rinascura)" new
is "install: the replaced one is in the backup" "$(cat "${S}"/backups/mac-before-*/Rinascura.app/Contents/Resources/content.txt)" newer
fresh; app "${S}/Applications/Rinascura.app" newer
check "install: both names at once become one app" 0 "PASS" install_mac
is "install: only one app is left then" "$(ls "${S}/Applications")" Rinascura.app
is "install: both are in the backup" "$(cat "${S}"/backups/mac-before-*/*.app/Contents/Resources/content.txt | tr '\n' ' ')" "old newer "
fresh; app "${S}/Applications/Rinascura.app" foreign
plutil -replace CFBundleIdentifier -string com.example.other "${S}/Applications/Rinascura.app/Contents/Info.plist"
check "install: another app with the new name is not touched" 1 "Rinascura.app is a different app" install_mac
is "install: it is still there" "$(content Rinascura) $(installed)" "foreign old"
fresh; ln -s "${S}/repo/prebuilt/Rinascura.app" "${S}/Applications/Rinascura.app"
check "install: a link with the new name is not touched" 1 "Rinascura.app is a link" install_mac
fresh; chmod a-w "${S}/Applications"
check "install: a failed copy is reported" 1 "The old one is still installed" install_mac
is "install: it leaves the old app in place" "$(ls -A "${S}/Applications") $(installed)" "LumaHarbor.app old"
chmod u+w "${S}/Applications"
fresh; mkdir "${S}/bin"; printf '#!/bin/bash\n[[ "${*: -1}" != *.Rinascura-new.app ]]\n' >"${S}/bin/codesign"; chmod +x "${S}/bin/codesign"
PATH="${S}/bin:${PATH}" check "install: a damaged copy is reported" 1 "signature of the copy is not valid" install_mac
is "install: it leaves only the old app" "$(ls -A "${S}/Applications") $(installed)" "LumaHarbor.app old"
fresh; app "${S}/Applications/.Rinascura-new.app" interrupted; touch "${S}/Applications/.Rinascura-new.app/extra"
check "install: the rest of an interrupted copy does no harm" 0 "PASS" install_mac
is "install: only the new app is there then" "$(ls -A "${S}/Applications") $(content Rinascura)" "Rinascura.app new"

fresh; touch "${S}/running"
check "install: an open app stops it" 1 "LumaHarbor is open" install_mac
is "install: the old app is still there" "$(installed)" old
fresh; echo 'touch "$STATE/running"' >>"${S}/repo/Scripts/build-app-bundle.sh"
git -C "${S}/repo" -c user.name=t -c user.email=t@example.com commit -q -a -m two; git -C "${S}/repo" push -q origin main
check "install: an app opened during the build stops it" 1 "opened during the build" install_mac
is "install: the old app is still there then" "$(installed)" old
fresh; echo change >>"${S}/repo/Resources/Info.plist"
check "install: uncommitted changes stop it" 1 "uncommitted changes" install_mac
fresh; git -C "${S}/repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m local
check "install: a commit that was not pushed stops it" 1 "not on origin/main" install_mac
fresh; echo "sqlite3 '${S}/data/library.sqlite' \"delete from photo where photo_id = 'a'\"" >"${S}/on-open"
check "install: a lost photo record is reported" 1 "app data changed" install_mac
fresh; echo "sqlite3 '${S}/data/library.sqlite' \"update photo set rating = 0 where photo_id = 'a'\"" >"${S}/on-open"
check "install: a changed rating is reported" 1 "app data changed" install_mac
fresh; echo "sqlite3 '${S}/data/library.sqlite' 'delete from library'" >"${S}/on-open"
check "install: a lost photo source is reported" 1 "app data changed" install_mac
fresh; echo ": > '${S}/data/bookmarks/one.json'" >"${S}/on-open"
check "install: an emptied bookmark is reported" 1 "app data changed" install_mac
fresh; echo "sqlite3 '${S}/data/library.sqlite' \"update photo set last_seen_at = 2; insert into photo values ('c', 0, 2)\"; mkdir -p '${S}/data/cache'; echo x > '${S}/data/cache/c'" >"${S}/on-open"
check "install: a scan after the launch is fine" 0 "PASS" install_mac
fresh; echo 'echo "/Users/Shared/Other.app/Contents/MacOS/LumaHarbor" >"$STATE/running"' >"${S}/on-open"
check "install: another open copy does not count as the new app" 1 "new app is not running" install_mac
fresh; mv "${S}/data" "${S}/elsewhere"
check "install: missing app data stops it" 1 "no app data" install_mac
fresh; echo "echo x > '${S}/photos/.lumaharbor/edits/a.json'" >"${S}/on-open"
check "install: a changed edit is reported" 1 "photos or edits changed" install_mac
fresh; echo "echo x > '${S}/photos/A.ARW'" >"${S}/on-open"
check "install: a changed photo is reported" 1 "photos or edits changed" install_mac

fresh
check "ipad: --check changes nothing" 0 "ready to install" install_ipad --check
check "ipad: the whole way works" 0 "PASS" install_ipad
check "ipad: the new version is on the iPad" 0 "open $(plutil -extract CFBundleShortVersionString raw "${ROOT_DIR}/Resources/Info.plist")" \
    env PATH="${STUBS}:${PATH}" STATE="${S}" "${ROOT_DIR}/Scripts/ipad-app.py" state DEVICE-2
check "ipad: the photos are in the backup" 0 "IDENTICAL" python3 "${ROOT_DIR}/Scripts/app-data.py" compare "${S}/ipad/Documents" "${S}"/backups/ipad-before-*/data/Documents --strict
fresh; touch "${S}/ipad-running"
check "ipad: an open app stops it" 1 "Rinascura is open on the iPad" install_ipad --check
fresh; echo 'touch "$STATE/ipad-running"' >"${S}/on-copy"
check "ipad: an app opened during the backup stops it" 1 "Rinascura is open on the iPad" install_ipad
check "ipad: nothing was installed then" 0 "(1)" \
    env PATH="${STUBS}:${PATH}" STATE="${S}" "${ROOT_DIR}/Scripts/ipad-app.py" state DEVICE-2
fresh
IPADS=2 check "ipad: two iPads stop it" 1 "exactly one iPad" install_ipad --check
IPADS=0 check "ipad: no iPad stops it" 1 "exactly one iPad" install_ipad --check
fresh; echo 'touch "$STATE/ipad-running"' >"${S}/on-build"
check "ipad: an app opened during the build stops it before the backup" 1 "Rinascura is open on the iPad" install_ipad
is "ipad: no photos were copied then" "$(find "${S}/backups" -name Documents)" ""
fresh; mv "${S}/ipad/Documents" "${S}/moved"; mkdir "${S}/ipad/Documents"
check "ipad: an iPad without photos of its own is fine" 0 "PASS" install_ipad
fresh; mv "${S}/ipad/Documents" "${S}/moved"; mkdir "${S}/ipad/Documents"; echo "echo x >'${S}/ipad/Documents/B.ARW'" >"${S}/on-open"
check "ipad: a photo that appears there is reported" 1 "photos changed" install_ipad
fresh; echo "sqlite3 '${S}/ipad/Library/Application Support/LumaHarbor/library.sqlite' 'delete from photo'" >"${S}/on-install"
check "ipad: data lost by the installation is reported" 1 "installation changed app data" install_ipad
fresh; echo "echo x >'${S}/ipad/Documents/A.ARW'" >"${S}/on-open"
check "ipad: a changed photo is reported" 1 "photos changed" install_ipad
mkdir -p "${TMP}/empty-a" "${TMP}/empty-b"
check "compare: empty folders are not the same" 1 "nothing to compare" python3 "${ROOT_DIR}/Scripts/app-data.py" compare "${TMP}/empty-a" "${TMP}/empty-b"
check "compare: missing folders are not the same" 1 "does not exist" python3 "${ROOT_DIR}/Scripts/app-data.py" compare "${TMP}/no" "${TMP}/no"

[[ "${FAILURES}" == 0 ]] && echo "all passed" || { echo "${FAILURES} failed"; exit 1; }
