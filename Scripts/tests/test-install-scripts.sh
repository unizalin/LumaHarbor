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
c.execute("create table photo (photo_id text, rating integer)")
c.executemany("insert into photo values (?, ?)", [("a", 1), ("b", 2)])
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
    "$(plutil -extract CFBundleIdentifier raw "${T}/LumaHarborTest.app/Contents/Info.plist")" local.lumaharbor.isolated-test
is "isolated: the copy has the test home folder" \
    "$(plutil -extract LSEnvironment.CFFIXED_USER_HOME raw "${T}/LumaHarborTest.app/Contents/Info.plist")" "${T}/home"
check "isolated: the home folder is refused" 1 "contains the home folder" "${ISOLATED}" "${HOME}" "${TMP}/Built.app"
check "isolated: the Library folder is refused" 1 "inside the Library folder" "${ISOLATED}" "${HOME}/Library/Caches" "${TMP}/Built.app"
T="${TMP}/outside"
library "${T}/home/Library/Application Support/LumaHarbor" "${TMP}/real-photos"
check "isolated: photos outside the test folder are refused" 1 "outside the test folder" "${ISOLATED}" "${T}" "${TMP}/Built.app"
check "isolated: nothing was prepared for them" 1 "" test -e "${T}/LumaHarborTest.app"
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
echo 'test -e "$STATE/running"' >"${STUBS}/pgrep"
echo 'touch "$STATE/running"; [[ ! -e "$STATE/on-open" ]] || bash "$STATE/on-open"' >"${STUBS}/open"
for stub in pgrep open; do sed -i '' '1i\
#!/bin/bash
' "${STUBS}/${stub}"; chmod +x "${STUBS}/${stub}"; done

fresh() { # a new repository, installed app and library
    S="${TMP}/case$((++CASE))"
    mkdir -p "${S}/Applications" "${S}/repo/Scripts" "${S}/repo/Resources"
    git init -q --bare "${S}/origin.git"
    cp "${ROOT_DIR}/Scripts/install-release.sh" "${ROOT_DIR}/Scripts/app-data.py" "${S}/repo/Scripts/"
    cp "${ROOT_DIR}/Resources/Info.plist" "${S}/repo/Resources/"
    app "${S}/repo/prebuilt/LumaHarbor.app" new
    printf '#!/bin/bash\nmkdir -p build\nditto prebuilt/LumaHarbor.app build/LumaHarbor.app\n' >"${S}/repo/Scripts/build-app-bundle.sh"
    chmod +x "${S}/repo/Scripts/build-app-bundle.sh"
    echo build >"${S}/repo/.gitignore"
    git -C "${S}/repo" init -q -b main
    git -C "${S}/repo" add -A
    git -C "${S}/repo" -c user.name=t -c user.email=t@example.com commit -q -m one
    git -C "${S}/repo" remote add origin "${S}/origin.git"
    git -C "${S}/repo" push -q origin main
    app "${S}/Applications/LumaHarbor.app" old
    library "${S}/data" "${S}/photos"
}
install_mac() {
    env PATH="${STUBS}:${PATH}" STATE="${S}" LUMAHARBOR_LAUNCH_WAIT=0 LUMAHARBOR_APPLICATIONS_DIR="${S}/Applications" \
        LUMAHARBOR_DATA_DIR="${S}/data" LUMAHARBOR_BACKUP_DIR="${S}/backups" LUMAHARBOR_SKY_MODEL_DIR="${TMP}/model" \
        "${S}/repo/Scripts/install-release.sh" mac "$@"
}
installed() { cat "${S}/Applications/LumaHarbor.app/Contents/Resources/content.txt"; }
CASE=0

fresh
check "install: --check changes nothing" 0 "ready to install" install_mac --check
is "install: the old app is still there after --check" "$(installed)" old
check "install: the whole way works" 0 "PASS" install_mac
is "install: the new app is installed" "$(installed)" new
is "install: the old app is in the backup" "$(cat "${S}"/backups/mac-before-*/LumaHarbor.app/Contents/Resources/content.txt)" old
check "install: the library is unchanged" 0 "IDENTICAL" python3 "${ROOT_DIR}/Scripts/app-data.py" compare "${S}"/backups/mac-before-*/data "${S}/data" --strict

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
check "install: a lost photo record is reported" 1 "app data is missing" install_mac
fresh; echo "echo x > '${S}/photos/.lumaharbor/edits/a.json'" >"${S}/on-open"
check "install: a changed edit is reported" 1 "photos or edits changed" install_mac
fresh; echo "echo x > '${S}/photos/A.ARW'" >"${S}/on-open"
check "install: a changed photo is reported" 1 "photos or edits changed" install_mac

[[ "${FAILURES}" == 0 ]] && echo "all passed" || { echo "${FAILURES} failed"; exit 1; }
