#!/usr/bin/env bash
#
# DKMS removal script for the rtl8852au driver.
#
# Unloads the module, removes the DKMS registration, deletes the /usr/src
# tree, and lifts the rtw89_8852au blacklist dkms-install.sh wrote. Safe to
# re-run.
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

# PACKAGE_VERSION is deliberately not read here: this script removes every
# registered version of the package, so the one dkms.conf happens to name is
# not the right thing to key off — after a version bump it is precisely the
# version that is *not* installed.
PKG_NAME="$(awk -F'"' '/^PACKAGE_NAME=/{print $2}' dkms.conf)"
MOD_NAME="$(awk -F'"' '/^BUILT_MODULE_NAME\[0\]=/{print $2}' dkms.conf)"

# See the note in dkms-install.sh: accept either separator, and stop at the
# first comma or colon so an "added"-only entry parses too.
# Trailing `|| true`: this script has no dkms sanity check, and removal is
# best-effort — a missing dkms should not abort the module unload and the
# /usr/src cleanup that follow.
dkms_versions() {
    dkms status -m "$1" 2>/dev/null \
        | sed -n "s|^$1[/,] *\([^,:]*\).*|\1|p" \
        | sort -u || true
}

echo "==> Removing ${PKG_NAME}"

# A loaded module always has a /sys/module/<name> directory; check that
# instead of `lsmod | grep -qw`, which has the same SIGPIPE-under-pipefail
# race as the dkms-status check below.
if [[ -n "$MOD_NAME" && -d "/sys/module/${MOD_NAME}" ]]; then
    echo "==> Unloading ${MOD_NAME}"
    modprobe -r "$MOD_NAME" || rmmod "$MOD_NAME" || true
fi

# Ask DKMS for the list rather than piping `dkms status` into `grep -q`; see
# the note in dkms-install.sh for why that pipeline was unreliable (grep
# closing the pipe trips `set -o pipefail`, and the version was an unescaped
# regex).
#
# Remove every version, not just the one dkms.conf currently names: after a
# version bump the checked-out dkms.conf no longer matches the entry that is
# actually installed, so a name+version match would leave it behind with no
# way to remove it from this script at all.
for ver in $(dkms_versions "${PKG_NAME}"); do
    echo "==> dkms remove ${PKG_NAME}/${ver}"
    dkms remove -m "${PKG_NAME}" -v "${ver}" --all || true
done

for src in "/usr/src/${PKG_NAME}"-*; do
    if [[ -d "$src" ]]; then
        echo "==> Removing ${src}"
        rm -rf "$src"
    fi
done

# Hand the adapter back to the in-kernel rtw89_8852au (Linux 7.3+): delete the
# blacklist dkms-install.sh wrote - but only while it still carries the
# install script's header, so a file of the same name that someone wrote by
# hand stays put.
RTW89_BLACKLIST="/etc/modprobe.d/blacklist-rtw89_8852au.conf"
if [[ -f "$RTW89_BLACKLIST" ]] && grep -q "rtl8852au-build's dkms-install.sh" "$RTW89_BLACKLIST"; then
    echo "==> Removing ${RTW89_BLACKLIST}"
    rm -f "$RTW89_BLACKLIST"
fi

depmod -a

echo "Done."
