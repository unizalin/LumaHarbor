#!/bin/bash
# Fetch the pinned Apple DETR package and compile it for local app builds.
# Pass an existing .mlpackage as the sole argument to verify and compile offline.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
name="DETRResnet50SemanticSegmentationF16P8"
revision="7c771f8867a479d1441ac5fb0a8de31feea76bb6"
vendor="${root}/Vendor/Models"

if [[ -n "${LUMAHARBOR_SKY_MODEL_DIR:-}" ]]; then
    model="${LUMAHARBOR_SKY_MODEL_DIR%/}"
    [[ "${model}" == *.mlmodelc ]] || model="${model}/${name}.mlmodelc"
    if [[ ! -d "${model}" ]]; then
        echo "error: LUMAHARBOR_SKY_MODEL_DIR does not contain a compiled sky model." >&2
        exit 1
    fi
    echo "Using the compiled sky model from LUMAHARBOR_SKY_MODEL_DIR."
    exit 0
fi

if [[ $# -gt 1 ]]; then
    echo "Usage: Scripts/fetch-sky-model.sh [existing.mlpackage]" >&2
    exit 2
fi

mkdir -p "${vendor}"
work="$(mktemp -d "${vendor}/.sky-model.XXXXXX")"
trap 'rm -rf -- "${work}"' EXIT

if [[ $# -eq 1 ]]; then
    package="$(cd "$1" && pwd)"
else
    package="${work}/${name}.mlpackage"
    base="https://huggingface.co/apple/coreml-detr-semantic-segmentation/resolve/${revision}/${name}.mlpackage"
    mkdir -p "${package}/Data/com.apple.CoreML/weights"
    for file in Manifest.json Data/com.apple.CoreML/model.mlmodel Data/com.apple.CoreML/weights/weight.bin; do
        curl --fail --location --silent --show-error --retry 3 --output "${package}/${file}" "${base}/${file}"
    done
fi

(
    cd "${package}/Data/com.apple.CoreML"
    shasum -a 256 -c <<'CHECKSUMS'
3d3666837fe990d3948308e417949864b5c2ab0dd9f21091c755c8effa005c40  model.mlmodel
8e0a22ecc1921f81611864434714ae1989f3e992ec04994ed22a8ead6deccce7  weights/weight.bin
CHECKSUMS
)

mkdir -p "${work}/compiled"
# Give the compiler the expected package name even for a locally renamed input.
if [[ "$(basename "${package}")" != "${name}.mlpackage" ]]; then
    ln -s "${package}" "${work}/${name}.mlpackage"
    package="${work}/${name}.mlpackage"
fi
xcrun coremlcompiler compile "${package}" "${work}/compiled"
# Staging and destination share a volume. Swap directories in one operation
# so a concurrent build can see either complete model. The trap cleans up the
# replaced model at the staging path.
compiled="${work}/compiled/${name}.mlmodelc"
destination="${vendor}/${name}.mlmodelc"
[[ -d "${compiled}" ]]
xcrun swift -module-cache-path "${work}/module-cache" - "${compiled}" "${destination}" <<'SWIFT'
import Darwin

let compiled = CommandLine.arguments[1]
let destination = CommandLine.arguments[2]
if renamex_np(compiled, destination, UInt32(RENAME_SWAP)) != 0 {
    if errno != ENOENT || rename(compiled, destination) != 0 {
        perror("Could not install the compiled sky model")
        exit(1)
    }
}
SWIFT
echo "Compiled sky model available in Vendor/Models."
