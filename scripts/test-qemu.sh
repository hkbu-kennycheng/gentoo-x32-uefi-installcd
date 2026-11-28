#!/usr/bin/env bash
set -euo pipefail

VARIANT="${1:-minimal}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ESP_IMG="${ROOT_DIR}/out/${VARIANT}/gentoo-x32-${VARIANT}-esp.img"

if [ ! -f "$ESP_IMG" ]; then
    echo "ESP image not found: $ESP_IMG" >&2
    exit 1
fi

KVM_ARGS=""
DOCKER_KVM=""
if [ -e /dev/kvm ]; then
    KVM_ARGS="-enable-kvm -cpu host"
    DOCKER_KVM="--device /dev/kvm"
fi

if command -v qemu-system-x86_64 >/dev/null 2>&1 && [ -f /usr/share/edk2-ovmf/OVMF_CODE.fd ]; then
    exec qemu-system-x86_64 -machine q35 \
        ${KVM_ARGS} \
        -m ${QEMU_MEM:-6144} \
        -smp 4 \
        -bios /usr/share/edk2-ovmf/OVMF_CODE.fd \
        -drive "format=raw,file=${ESP_IMG}" \
        -nographic \
        -serial mon:stdio
else
    exec docker run --rm -it ${DOCKER_KVM} \
        -v "${ROOT_DIR}/out/${VARIANT}:/work:rw" \
        docker.io/library/alpine:3.20 sh -c "
            apk add --no-cache qemu-system-x86_64 ovmf >/dev/null
            exec qemu-system-x86_64 -machine q35 ${KVM_ARGS} -m ${QEMU_MEM:-6144} -smp 4 \
                -bios /usr/share/OVMF/OVMF.fd \
                -drive format=raw,file=/work/gentoo-x32-${VARIANT}-esp.img \
                -nographic -serial mon:stdio
        "
fi
