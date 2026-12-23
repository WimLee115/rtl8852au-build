#!/usr/bin/env bash
#
# DKMS install script for the rtl8852au out-of-tree driver.
#
# Reads PACKAGE_NAME and PACKAGE_VERSION from dkms.conf and:
#   1. Copies the source tree to /usr/src/<name>-<version>, owned by root
#      and writable by root alone
#   2. Registers, builds, and installs the module via DKMS
#   3. Blacklists the in-kernel rtw89_8852au, which claims the same devices
#      from Linux 7.3 on
#   4. Loads the module with modprobe
#
# Re-running is safe: an existing DKMS entry for the same name+version is
# removed first so the install picks up the current source tree.
#
# SPDX-License-Identifier: GPL-2.0

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "error: this script must be run as root (try: sudo $0)" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

if [[ ! -f dkms.conf ]]; then
    echo "error: dkms.conf not found in $SCRIPT_DIR" >&2
    exit 1
fi

# Extract package metadata from dkms.conf
PKG_NAME="$(awk -F'"' '/^PACKAGE_NAME=/{print $2}' dkms.conf)"
PKG_VER="$(awk -F'"' '/^PACKAGE_VERSION=/{print $2}' dkms.conf)"
MOD_NAME="$(awk -F'"' '/^BUILT_MODULE_NAME\[0\]=/{print $2}' dkms.conf)"

if [[ -z "$PKG_NAME" || -z "$PKG_VER" ]]; then
    echo "error: could not parse PACKAGE_NAME / PACKAGE_VERSION from dkms.conf" >&2
    exit 1
fi

SRC_DIR="/usr/src/${PKG_NAME}-${PKG_VER}"
RTW89_BLACKLIST="/etc/modprobe.d/blacklist-rtw89_8852au.conf"

# Every version of $1 that DKMS currently knows about, one per line.
#
# `dkms status` prints "name/version, kernel, arch: state" on DKMS 3.x and
# "name, version, kernel, arch: state" on 2.x, and drops the kernel/arch part
# entirely for an entry that is only "added" — so accept either separator and
# stop at the first comma or colon.
dkms_versions() {
    dkms status -m "$1" 2>/dev/null \
        | sed -n "s|^$1[/,] *\([^,:]*\).*|\1|p" \
        | sort -u
}

# Sanity checks for build dependencies
for cmd in dkms make gcc; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "error: '$cmd' not found — install build-essential, dkms, and linux-headers-$(uname -r)" >&2
        exit 1
    fi
done

if [[ ! -d "/lib/modules/$(uname -r)/build" ]]; then
    echo "error: kernel headers for $(uname -r) are missing." >&2
    echo "       on Debian/Ubuntu/Kali: sudo apt install linux-headers-$(uname -r)" >&2
    exit 1
fi

echo "==> Installing ${PKG_NAME} ${PKG_VER} via DKMS"

# Remove every existing registration for this package, at any version.
#
# Ask DKMS for the list instead of piping `dkms status` into `grep -q`. That
# pipeline had two bugs: (1) `grep -q` closes the pipe on its first match,
# sending SIGPIPE to `dkms status`, which under `set -o pipefail` makes the
# whole condition fail — so the stale entry silently survived and the later
# `dkms add` collided with "module/version already in the tree"; (2)
# PACKAGE_VERSION was used unescaped in a regex, so the dots in 1.15.0.1
# matched any character.
#
# Matching on name+version alone was still not enough: on a version bump the
# *previous* version stayed registered, and both entries then install the same
# 8852au.ko into /updates/dkms on every kernel upgrade. Clearing all versions
# makes an upgrade leave exactly one entry behind.
for stale_ver in $(dkms_versions "${PKG_NAME}"); do
    echo "==> Removing existing DKMS entry ${PKG_NAME}/${stale_ver}"
    dkms remove -m "${PKG_NAME}" -v "${stale_ver}" --all || true
    stale_src="/usr/src/${PKG_NAME}-${stale_ver}"
    if [[ -d "$stale_src" && "$stale_src" != "$SRC_DIR" ]]; then
        echo "==> Removing ${stale_src}"
        rm -rf "$stale_src"
    fi
done

echo "==> Copying source to ${SRC_DIR}"
rm -rf "${SRC_DIR}"
mkdir -p "${SRC_DIR}"
# Copy everything except VCS / build artefacts.
#
# The copy must end up owned by root and writable by root alone. DKMS rebuilds
# it unattended, as root, on every kernel upgrade — it sources dkms.conf as a
# shell script and runs make in the tree — and signs the module it builds with
# the DKMS MOK key where one is set up. A tar extract run as root restores the
# owner recorded in the archive by default, though, so through 1.18.0 the copy
# kept the uid of whoever owned the checkout: that user, or anything running
# as them, could edit dkms.conf or the source and have root execute it on the
# next kernel upgrade without ever touching sudo — and, with Secure Boot, get
# the result signed and loaded too.
#
# --no-same-owner / --no-same-permissions make the extract create root-owned
# files under root's umask; the chown/chmod pass then pins the result down
# whatever that umask is, and strips any set-id bit the checkout carried.
tar --exclude='./.git' \
    --exclude='./.github' \
    --exclude='./*.ko' \
    --exclude='./*.o' \
    --exclude='./Module.symvers' \
    --exclude='./modules.order' \
    -cf - . | tar -xf - -C "${SRC_DIR}" --no-same-owner --no-same-permissions
chown -R root:root "${SRC_DIR}"
chmod -R u-s,g-s,go-w "${SRC_DIR}"

# The tree ships no symlinks, and the copy must not gain one: a link pointing
# back into a user-writable directory would reopen the hole the pass above
# closes. Checked on the copy rather than the checkout, so a link slipped into
# the checkout after a check but before tar read it is still caught.
if [[ -n "$(find "${SRC_DIR}" -type l -print -quit)" ]]; then
    echo "error: refusing to install: the source tree contains symlinks:" >&2
    find "${SRC_DIR}" -type l -printf '  %P -> %l\n' >&2
    rm -rf "${SRC_DIR}"
    exit 1
fi

echo "==> dkms add"
dkms add -m "${PKG_NAME}" -v "${PKG_VER}"

echo "==> dkms build"
dkms build -m "${PKG_NAME}" -v "${PKG_VER}"

echo "==> dkms install"
dkms install -m "${PKG_NAME}" -v "${PKG_VER}"

# From Linux 7.3 the in-kernel rtw89_8852au driver claims the same USB IDs as
# this one. udev loads every module whose alias matches a new device, so on
# plug-in both come up and whichever binds first keeps the adapter. The
# blacklist only stops that alias-driven load: `modprobe rtw89_8852au` by name
# still works, for anyone who wants to compare. Harmless on older kernels,
# which have no such module. dkms-remove.sh deletes the file again.
echo "==> Blacklisting the in-kernel rtw89_8852au (${RTW89_BLACKLIST})"
cat > "${RTW89_BLACKLIST}" <<'EOF'
# Written by rtl8852au-build's dkms-install.sh; dkms-remove.sh deletes it.
# From Linux 7.3 the in-kernel rtw89_8852au claims the same USB IDs as the
# out-of-tree 8852au driver; without this line, which of the two gets the
# adapter depends on load order. Delete this file to use rtw89 instead.
blacklist rtw89_8852au
EOF
chmod 0644 "${RTW89_BLACKLIST}"

# The in-kernel driver may already hold the adapter - plugged in before this
# blacklist existed - and an adapter that is bound stays bound. Release it so
# the modprobe below can bind 8852au.
if [[ -d /sys/module/rtw89_8852au ]]; then
    echo "==> Unloading the in-kernel rtw89_8852au"
    modprobe -r rtw89_8852au || echo "warning: could not unload rtw89_8852au — unplug/replug the adapter"
fi

echo "==> depmod"
depmod -a

if [[ -n "$MOD_NAME" ]]; then
    echo "==> modprobe ${MOD_NAME}"
    modprobe "${MOD_NAME}" || echo "warning: modprobe ${MOD_NAME} failed — unplug/replug the adapter and try again"
fi

echo
echo "Done. Check status with:  dkms status | grep ${PKG_NAME}"
