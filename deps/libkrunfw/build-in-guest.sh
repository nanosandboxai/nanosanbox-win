# Build libkrunfw.dll (`make OS=Windows`: production -windows kernel config +
# MinGW DLL) inside an x86_64 Linux guest. Used on the Windows test VM, where
# the guest is a libkrun microVM (WHP) booted by spike/boot (see
# spike/vm/build-krunfw.cmd): no separate Linux build host is needed.
#
# Expects: /dev/vdb = empty scratch disk (>= 10 GB), virtio-fs tag `out`
# (results; optional libkrunfw patches in out/patches/*.patch). Network (gvproxy
# or TSI) for apk and the kernel tarball.
set -eux
LIBKRUNFW_TAG=v6.0.0
KERNEL_COMMIT=546a7ae2603ff0771c3f0f1cfc88d2c0beebf4fb   # libkrun/linux branch libkrunfw-linux-7.3.x
ALPINE=v3.25
grep -q nameserver /etc/resolv.conf || echo nameserver 1.1.1.1 > /etc/resolv.conf
apk add -q e2fsprogs
mkfs.ext4 -q -F /dev/vdb
mkdir -p /b && mount /dev/vdb /b
apk -q -U --allow-untrusted --root /b --initdb \
  -X https://dl-cdn.alpinelinux.org/alpine/$ALPINE/main -X https://dl-cdn.alpinelinux.org/alpine/$ALPINE/community \
  add alpine-base build-base bash bc flex bison elfutils-dev openssl-dev perl python3 py3-elftools \
  linux-headers git curl xz tar diffutils findutils coreutils mingw-w64-gcc
cp /etc/resolv.conf /b/etc/
mount -t proc proc /b/proc; mount -t sysfs sys /b/sys; mount --bind /dev /b/dev
mkdir -p /b/out && mount -t virtiofs out /b/out
cat > /b/build.sh <<'IN'
set -eux
cd /root
git clone -q https://github.com/containers/libkrunfw src
cd src
git -c advice.detachedHead=false checkout -q "$1"
for p in /out/patches/*.patch; do [ -e "$p" ] && git apply "$p"; done
# The Makefile fetches the branch tarball from codeload.github.com, which
# rate-limits (HTTP 429). Build the same tarball from a shallow git clone of
# the pinned kernel commit instead.
KBRANCH=libkrunfw-linux-7.3.x
KCOMMIT=$2
git clone -q --depth 1 --branch "$KBRANCH" https://github.com/libkrun/linux /root/linux
[ "$(git -C /root/linux rev-parse HEAD)" = "$KCOMMIT" ] || { echo "kernel branch moved: $(git -C /root/linux rev-parse HEAD) != $KCOMMIT"; exit 1; }
# objtool allocates its alternate signal stack with SIGSTKSZ. musl defines it
# as a fixed 8 KiB; on CPUs with large xsave state (AVX-512/AMX) the kernel's
# minimum is larger and sigaltstack fails with ENOMEM ("init_signal_handler:
# sigaltstack failed: Out of memory"). glibc sizes it at run time. Build-host
# tool only; the kernel image is unaffected.
grep -q SIGSTKSZ /root/linux/tools/objtool/signal.c
sed -i 's/SIGSTKSZ/(1 << 20)/g' /root/linux/tools/objtool/signal.c
mkdir -p tarballs
grep -n 'malloc((1 << 20))' /root/linux/tools/objtool/signal.c
echo "$KCOMMIT" > /out/kernel.commit
# Tar the patched working tree (git archive would pack the committed tree).
rm -rf /root/linux/.git
mv /root/linux "/root/linux-$KBRANCH"
tar -C /root -czf "$PWD/tarballs/$KBRANCH.tar.gz" "linux-$KBRANCH"
rm -rf "/root/linux-$KBRANCH"
sha256sum tarballs/*.tar.gz > /out/kernel-tarball.sha256
start=$(date +%s)
make OS=Windows -j"$(nproc)" > /out/make.log 2>&1 || { tail -40 /out/make.log; exit 1; }
echo "KERNEL_BUILD_SECONDS=$(( $(date +%s) - start ))"
git rev-parse HEAD > /out/libkrunfw.commit
cp libkrunfw.dll /out/libkrunfw.dll
cp linux-libkrunfw-linux-7.3.x/.config /out/kernel.config
cd /out && sha256sum libkrunfw.dll kernel.config | tee SHA256SUMS
grep -E 'CONFIG_HYPERV(_TIMER)?=|CONFIG_TSI=|CONFIG_VIRTIO_FS=' kernel.config
IN
chroot /b /bin/bash /build.sh "$LIBKRUNFW_TAG" "$KERNEL_COMMIT"
echo SPIKE_OK
