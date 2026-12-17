#!/bin/bash
# Builds NVFD as a Debian package.
#   usage: scripts/build-deb.sh <NVFD's source> <version> <output directory>
# Writes <output directory>/nvfd_<architecture>.deb, for the architecture it runs on. It builds inside the source directory.
# Needs build-essential, libjansson-dev and libncursesw5-dev.
set -euo pipefail
umask 022 # for the modes inside the package

[ "$#" -eq 3 ] || { echo "usage: scripts/build-deb.sh <NVFD's source> <version> <output directory>" >&2; exit 2; }
source=$(realpath "$1")
version=$2
mkdir -p "$3"
out=$(realpath "$3")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root=$work/nvfd

make -C "$source" check

# Linking needs a libnvidia-ml.so.1, but the binary only records that name and loads the driver's at run time. So NVFD's own
# stub of it will do here, as in NVFD's CI.
cc -shared -fPIC -Wl,-soname,libnvidia-ml.so.1 -I"$source/include" -o "$work/libnvidia-ml.so.1" "$source/tests/nvml_stub.c"
make -C "$source" NVML_LIBDIR="$work"

# NVFD's own `make install`, with the unit where packages put theirs. Its default curve stays out, because the configuration
# belongs to the machine.
make -C "$source" NVML_LIBDIR="$work" DESTDIR="$root" UNITDIR=/usr/lib/systemd/system install
rm "$root/etc/nvfd/curve.json"
install -D --mode 644 "$source/LICENSE" "$root/usr/share/doc/nvfd/copyright"

# The oldest glibc with everything the binary calls. An older system refuses the package instead of failing to start it.
glibc=$(objdump --dynamic-syms "$root/usr/local/bin/nvfd" | grep -oE 'GLIBC_[0-9.]+' | sort --unique --version-sort | tail -n 1)

mkdir "$root/DEBIAN"
cat >"$root/DEBIAN/control" <<CONTROL
Package: nvfd
Version: $version
Architecture: $(dpkg --print-architecture)
Maintainer: nvfd-deb <noreply@github.com>
Depends: libc6 (>= ${glibc#GLIBC_}), libjansson4, libncursesw6, libtinfo6
Section: admin
Priority: optional
Homepage: https://github.com/Infinirc/nvfd
Description: NVIDIA GPU fan control daemon
 Runs NVIDIA GPU fans on a temperature curve or at a fixed speed, through NVML, without X.
 .
 It needs an NVIDIA driver (R520 or newer), which this package doesn't depend on. It starts
 only when asked: configure it in /etc/nvfd, then enable nvfd.service.
CONTROL

cat >"$root/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e
if [ "$1" = configure ] && [ -d /run/systemd/system ]; then
    systemctl daemon-reload
    # $2 is the version this replaces. A failed restart doesn't fail the package, because a half-installed package blocks
    # apt: it shows in `systemctl status nvfd`.
    if [ -n "$2" ]; then
        systemctl try-restart nvfd.service || true
    fi
fi
POSTINST

cat >"$root/DEBIAN/prerm" <<'PRERM'
#!/bin/sh
set -e
# Stopping nvfd is what gives the fans back to the driver.
if [ "$1" = remove ] && [ -d /run/systemd/system ]; then
    systemctl disable --now nvfd.service
fi
PRERM

cat >"$root/DEBIAN/postrm" <<'POSTRM'
#!/bin/sh
set -e
if [ -d /run/systemd/system ]; then
    systemctl daemon-reload
fi
POSTRM
chmod 755 "$root/DEBIAN/postinst" "$root/DEBIAN/prerm" "$root/DEBIAN/postrm"

dpkg-deb --root-owner-group --build "$root" "$out/nvfd_$(dpkg --print-architecture).deb"
