# syntax=docker/dockerfile:1
ARG BASE_IMAGE=docker.io/kennycheng/gentoo-stage3:x32-systemd
ARG VARIANT=minimal
ARG KVER=6.12.20
ARG SPROUT_VERSION=v0.0.31

# ==============================================================================
# Stage 1: Prepare Gentoo x32 live rootfs from container image
# ==============================================================================
FROM ${BASE_IMAGE} AS rootfs
ARG VARIANT=minimal

# Pre-configure gentoo-x32-overlay in Portage
RUN mkdir -p /etc/portage/repos.conf /var/db/repos && \
    printf '[gentoo-x32-overlay]\nlocation = /var/db/repos/gentoo-x32-overlay\nsync-type = git\nsync-uri = https://github.com/hkbu-kennycheng/gentoo-x32-overlay.git\nauto-sync = yes\n' \
      > /etc/portage/repos.conf/gentoo-x32-overlay.conf && \
    if [ ! -e /etc/portage/patches ]; then \
      ln -s /var/db/repos/gentoo-x32-overlay/profiles/x32/patches /etc/portage/patches; \
    fi

# Configure live system (hostname, root password, autologin on tty1 & ttyS0, DHCP)
RUN echo "gentoo-x32-${VARIANT}" > /etc/hostname && \
    echo "root:gentoo" | chpasswd && \
    mkdir -p /etc/systemd/system/getty@tty1.service.d \
             /etc/systemd/system/serial-getty@ttyS0.service.d \
             /etc/systemd/network && \
    printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin root --noclear %%I $TERM\n' \
      > /etc/systemd/system/getty@tty1.service.d/autologin.conf && \
    printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin root --keep-baud 115200,57600,38400,9600 %%I $TERM\n' \
      > /etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf && \
    mkdir -p /etc/systemd/system/getty.target.wants && \
    ln -sf /usr/lib/systemd/system/serial-getty@.service /etc/systemd/system/getty.target.wants/serial-getty@ttyS0.service && \
    printf '[Match]\nName=en* eth*\n\n[Network]\nDHCP=yes\n' \
      > /etc/systemd/network/20-wired.network && \
    mkdir -p /etc/systemd/system/multi-user.target.wants && \
    ln -sf /usr/lib/systemd/system/systemd-networkd.service /etc/systemd/system/multi-user.target.wants/systemd-networkd.service && \
    ln -sf /usr/lib/systemd/system/systemd-resolved.service /etc/systemd/system/multi-user.target.wants/systemd-resolved.service && \
    rm -rf /var/cache/distfiles/* /var/cache/binpkgs/* /tmp/* /var/tmp/*

# ==============================================================================
# Stage 2: Build kernel, squashfs, integrated initramfs, Sprout & ESP image
# ==============================================================================
FROM docker.io/library/debian:trixie-slim AS builder
ARG VARIANT=minimal
ARG KVER=6.12.20
ARG SPROUT_VERSION=v0.0.31

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential bc bison flex libelf-dev libssl-dev \
    squashfs-tools busybox-static cpio xz-utils zstd \
    dosfstools mtools curl ca-certificates git kmod systemd-boot-efi systemd-ukify \
    && rm -rf /var/lib/apt/lists/*

# Fetch edera-dev/sprout UEFI bootloader
RUN mkdir -p /out && \
    curl -fSL "https://github.com/edera-dev/sprout/releases/download/${SPROUT_VERSION}/sprout-x86_64.efi" \
      -o /out/sprout.efi

# Copy Gentoo x32 rootfs and populate gentoo-x32-overlay + sprout binary
COPY --from=rootfs / /rootfs
RUN rm -rf /rootfs/var/db/repos/gentoo-x32-overlay && \
    git clone --depth 1 https://github.com/hkbu-kennycheng/gentoo-x32-overlay.git \
      /rootfs/var/db/repos/gentoo-x32-overlay && \
    mkdir -p /rootfs/usr/lib/sprout && \
    cp /out/sprout.efi /rootfs/usr/lib/sprout/sprout.efi && \
    echo "gentoo-x32-${VARIANT}" > /rootfs/etc/hostname

# Create initramfs with busybox /init + image.squashfs
RUN mkdir -p /initramfs/bin /initramfs/dev /initramfs/proc /initramfs/sys /initramfs/mnt /initramfs/newroot && \
    cp /bin/busybox /initramfs/bin/busybox && \
    cat << 'INITSCRIPT' > /initramfs/init
#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mkdir -p /mnt/ro /mnt/rw /newroot
if ! mount -o loop,ro -t squashfs /image.squashfs /mnt/ro; then
    echo "ERROR: Failed to mount /image.squashfs"
    exec sh
fi
mount -t tmpfs -o mode=0755 tmpfs /mnt/rw
mkdir -p /mnt/rw/upper /mnt/rw/work
if ! mount -t overlay overlay -o lowerdir=/mnt/ro,upperdir=/mnt/rw/upper,workdir=/mnt/rw/work /newroot; then
    echo "ERROR: Failed to mount overlayfs"
    exec sh
fi
mkdir -p /newroot/dev /newroot/proc /newroot/sys
mount --move /dev /newroot/dev
mount --move /proc /newroot/proc
mount --move /sys /newroot/sys
exec switch_root /newroot /sbin/init
INITSCRIPT
RUN chmod 0755 /initramfs/init

# Pack rootfs into image.squashfs (exclude huge unused firmware blobs for desktop to fit in UEFI bzImage)
RUN if [ "${VARIANT}" = "desktop" ]; then \
      mksquashfs /rootfs /initramfs/image.squashfs -comp xz -b 1M -noappend \
        -wildcards -e 'usr/lib/firmware/*' 'var/db/repos/gentoo/*'; \
    else \
      mksquashfs /rootfs /initramfs/image.squashfs -comp xz -b 1M -noappend; \
    fi && \
    ls -lh /initramfs/image.squashfs

# Download and compile x86_64 Linux kernel with x32 ABI + EFI stub + integrated initramfs
RUN curl -fSL "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-${KVER}.tar.xz" -o /tmp/linux.tar.xz && \
    mkdir -p /usr/src/linux && \
    tar -xf /tmp/linux.tar.xz -C /usr/src/linux --strip-components=1 && \
    rm -f /tmp/linux.tar.xz

WORKDIR /usr/src/linux
RUN make ARCH=x86_64 defconfig && \
    ./scripts/config \
      --enable CONFIG_64BIT \
      --enable CONFIG_X86_X32_ABI \
      --enable CONFIG_EFI \
      --enable CONFIG_EFI_STUB \
      --enable CONFIG_EFI_MIXED \
      --enable CONFIG_CMDLINE_BOOL \
      --set-str CONFIG_CMDLINE "console=tty0 console=ttyS0,115200n8" \
            --enable CONFIG_RD_XZ \
      --enable CONFIG_RD_GZIP \
      --enable CONFIG_SQUASHFS \
      --enable CONFIG_SQUASHFS_XZ \
      --enable CONFIG_SQUASHFS_ZSTD \
      --enable CONFIG_OVERLAY_FS \
      --enable CONFIG_BLK_DEV_LOOP \
      --enable CONFIG_TMPFS \
      --enable CONFIG_TMPFS_POSIX_ACL \
      --enable CONFIG_TMPFS_XATTR \
      --enable CONFIG_DEVTMPFS \
      --enable CONFIG_DEVTMPFS_MOUNT \
      --enable CONFIG_CGROUPS \
      --enable CONFIG_NAMESPACES \
      --enable CONFIG_FHANDLE \
      --enable CONFIG_DMIID \
      --enable CONFIG_AUTOFS_FS \
      --enable CONFIG_FB \
      --enable CONFIG_FB_EFI \
      --enable CONFIG_DRM \
      --enable CONFIG_DRM_SIMPLEDRM \
      --enable CONFIG_FRAMEBUFFER_CONSOLE \
      --enable CONFIG_SERIAL_8250 \
      --enable CONFIG_SERIAL_8250_CONSOLE \
      --enable CONFIG_VIRTIO_PCI \
      --enable CONFIG_VIRTIO_BLK \
      --enable CONFIG_VIRTIO_NET \
      --enable CONFIG_E1000 \
      --enable CONFIG_E1000E \
    && make ARCH=x86_64 olddefconfig \
    && make -j"$(nproc)" ARCH=x86_64 bzImage \
    && (cd /initramfs && find . -print0 | cpio --null -o -H newc > /tmp/initrd.cpio) \
    && ukify build --linux=arch/x86/boot/bzImage --initrd=/tmp/initrd.cpio --cmdline="console=tty0 console=ttyS0,115200n8" --uname="${KVER}" --os-release=@/rootfs/etc/os-release --output="/out/gentoo-x32-${VARIANT}.efi" \
    && rm -f /tmp/initrd.cpio \
    && ls -lh "/out/gentoo-x32-${VARIANT}.efi"

# Generate Sprout configuration and bootable FAT32 ESP disk image
RUN printf 'version = 1\n\n[options]\nmenu-style = "simple"\nmenu-timeout = 3\ndefault = "gentoo-x32"\n\n[actions.boot-gentoo-x32]\nchainload.path = "\\\\EFI\\\\Linux\\\\gentoo-x32-%s.efi"\nchainload.options = ["console=tty0", "console=ttyS0,115200n8"]\n\n[entries.gentoo-x32]\ntitle = "Gentoo Linux x32 (%s, systemd)"\nactions = ["boot-gentoo-x32"]\n' \
      "${VARIANT}" "${VARIANT}" > /out/sprout.toml && \
    EFI_BYTES=$(stat -c %s "/out/gentoo-x32-${VARIANT}.efi") && \
    IMG_MB=$(( (EFI_BYTES / 1048576) + 64 )) && \
    truncate -s "${IMG_MB}M" "/out/gentoo-x32-${VARIANT}-esp.img" && \
    mkfs.vfat -F 32 -n "GENTOO_X32" "/out/gentoo-x32-${VARIANT}-esp.img" && \
    mmd -i "/out/gentoo-x32-${VARIANT}-esp.img" ::/EFI ::/EFI/BOOT ::/EFI/Linux && \
    mcopy -i "/out/gentoo-x32-${VARIANT}-esp.img" /out/sprout.efi ::/EFI/BOOT/BOOTX64.EFI && \
    mcopy -i "/out/gentoo-x32-${VARIANT}-esp.img" /out/sprout.toml ::/sprout.toml && \
    mcopy -i "/out/gentoo-x32-${VARIANT}-esp.img" "/out/gentoo-x32-${VARIANT}.efi" "::/EFI/Linux/gentoo-x32-${VARIANT}.efi" && \
    ls -lh /out/

# ==============================================================================
# Stage 3: Export standalone UEFI executable, Sprout bootloader, and ESP image
# ==============================================================================
FROM scratch AS export
COPY --from=builder /out/ /
