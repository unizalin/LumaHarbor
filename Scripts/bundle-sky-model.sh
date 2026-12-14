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
if [[ -d "${model}" ]]; then
    ditto "${model}" "${resources}/${name}"
else
    if [[ -d "${resources}/${name}" ]]; then
        # An incremental Xcode build may still have the previous model.
        retired="$(mktemp -d "${TARGET_TEMP_DIR:-$(dirname "${resources}")}/retired-sky-model.XXXXXX")"
        mv "${resources}/${name}" "${retired}/"
    fi
    echo "Sky model unavailable at build time; embedded mattes remain available."
fi
