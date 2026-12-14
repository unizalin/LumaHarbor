#!/bin/bash
# Copy the optional model and its attribution into a Mac or iPad app bundle.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
resources="${1:?Pass the app resource directory}"
name="DETRResnet50SemanticSegmentationF16P8.mlmodelc"
model="${LUMAHARBOR_SKY_MODEL_DIR:-${root}/Vendor/Models}"
model="${model%/}"
[[ "${model}" == *.mlmodelc ]] || model="${model}/${name}"

mkdir -p "${resources}"
cp "${root}/Resources/THIRD-PARTY-NOTICES.txt" "${resources}/"
# Clear generated artifacts from earlier incremental builds before packaging.
# Old standalone invocations could also park a retired model beside Resources.
for directory in "${resources}" "$(dirname "${resources}")"; do
    for retired in "${directory}"/retired-sky-model.*; do
        if [[ -d "${retired}/${name}" ]]; then
            rm -rf -- "${retired}/${name}"
            rmdir "${retired}" 2>/dev/null || true
        fi
    done
done
if [[ "${model}" -ef "${resources}/${name}" ]]; then
    exit 0
fi
if [[ -e "${resources}/${name}" || -L "${resources}/${name}" ]]; then
    rm -rf -- "${resources}/${name}"
fi
if [[ -d "${model}" ]]; then
    ditto "${model}" "${resources}/${name}"
else
    echo "Sky model unavailable at build time; embedded mattes remain available."
fi
