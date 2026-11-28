#!/usr/bin/env bash
set -euo pipefail

VARIANT="${1:-all}"
KVER="${KVER:-6.12.20}"
SPROUT_VERSION="${SPROUT_VERSION:-v0.0.31}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

build_variant() {
    local variant="$1"
    local base_image=""
    case "$variant" in
        minimal)
            base_image="docker.io/kennycheng/gentoo-stage3:x32-systemd"
            ;;
        desktop)
            base_image="docker.io/kennycheng/gentoo-stage4:x32-systemd"
            ;;
        *)
            echo "Unknown variant: $variant (expected minimal or desktop)" >&2
            exit 1
            ;;
    esac

    local out_dir="${ROOT_DIR}/out/${variant}"
    mkdir -p "$out_dir"

    echo "=== Building Gentoo x32 standalone UEFI (${variant}) from ${base_image} ==="
    docker build \
        --build-arg "BASE_IMAGE=${base_image}" \
        --build-arg "VARIANT=${variant}" \
        --build-arg "KVER=${KVER}" \
        --build-arg "SPROUT_VERSION=${SPROUT_VERSION}" \
        --target export \
        --output "type=local,dest=${out_dir}" \
        "${ROOT_DIR}"

    ls -lh "${out_dir}"
}

if [ "$VARIANT" = "all" ]; then
    build_variant minimal
    build_variant desktop
else
    build_variant "$VARIANT"
fi
