#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
project="$work/project"
name=DETRResnet50SemanticSegmentationF16P8
mkdir -p "$project"/{Scripts,Resources,Vendor/Models} "$work/bin"
cp "${root}"/Scripts/{fetch,bundle}-sky-model.sh "$project/Scripts/"
cp "${root}/Resources/THIRD-PARTY-NOTICES.txt" "$project/Resources/"
real_xcrun="$(command -v xcrun)"
export real_xcrun
cat >"$work/bin/xcrun" <<'MOCK'
#!/bin/bash
set -euo pipefail
if [[ "$1" == coremlcompiler ]]; then
    name="$(basename "$3" .mlpackage).mlmodelc"
    mkdir -p "$4/$name"
    echo fresh >"$4/$name/fresh"
else
    exec "$real_xcrun" "$@"
fi
MOCK
cat >"$work/bin/shasum" <<'MOCK'
#!/bin/bash
cat >/dev/null
MOCK
chmod +x "$work/bin/xcrun" "$work/bin/shasum"
status=0
for resources in "$work/Mac.app/Contents/Resources" "$work/Pad.app"; do
    mkdir -p "$resources/$name.mlmodelc" "$(dirname "$resources")/retired-sky-model.old/$name.mlmodelc"
    env -u TARGET_TEMP_DIR LUMAHARBOR_SKY_MODEL_DIR="$work/absent" "$project/Scripts/bundle-sky-model.sh" "$resources"
    if [[ "$resources" == */Contents/Resources ]]; then
        app="$(dirname "$(dirname "$resources")")"
    else
        app="$resources"
    fi
    if [[ -n "$(find "$app" -name '*.mlmodelc' -print)" ]]; then
        echo "FAIL: retired model remains inside app"
        status=1
    fi
done
package="$work/$name.mlpackage"
mkdir -p "$package/Data/com.apple.CoreML"
env -u LUMAHARBOR_SKY_MODEL_DIR PATH="$work/bin:$PATH" "$project/Scripts/fetch-sky-model.sh" "$package"
test -f "$project/Vendor/Models/$name.mlmodelc/fresh"
echo stale >"$project/Vendor/Models/$name.mlmodelc/stale"
env -u LUMAHARBOR_SKY_MODEL_DIR PATH="$work/bin:$PATH" "$project/Scripts/fetch-sky-model.sh" "$package"
if [[ ! -f "$project/Vendor/Models/$name.mlmodelc/fresh" || -e "$project/Vendor/Models/$name.mlmodelc/stale" ]]; then
    echo "FAIL: compiled model did not replace stale destination"
    status=1
fi
if (( status == 0 )); then
    echo "PASS: optional bundle cleanup and compiled sky model replacement"
fi
exit "$status"
