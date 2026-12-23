# rtl8852au-build v1.19.0

**Kernel 7.3 and 7.4 support — and the in-kernel `rtw89_8852au`, new in 7.3,
no longer races this driver for the adapter.**

🌐 **Website & docs:** https://wimlee115.github.io/rtl8852au-build/

---

## Upgrade

```bash
cd rtl8852au-build
git pull
sudo ./dkms-install.sh
```

If a kernel upgrade already failed on this driver — DKMS reporting
`Bad return status for module build`, and `apt` leaving
`linux-image-7.3.*` / `linux-headers-7.3.*` unconfigured — finish it
afterwards with:

```bash
sudo dpkg --configure -a
```

That reruns the kernel's postinst: the DKMS autoinstall now builds this
release for the new kernel, and initramfs and GRUB follow.

`dkms-install.sh` builds for the running kernel only; for another installed
kernel, run `sudo dkms autoinstall -k <version>`.

Coming from `v1.18.0`? The `v1.18.1` security release was merged on
2026-11-12 but only tagged on 2026-12-23, so for most installs this is the
first update that carries its fixes. Read
[`RELEASE_NOTES_v1.18.1.md`](RELEASE_NOTES_v1.18.1.md) and run the checks in
[`SECURITY.md`](SECURITY.md#published-advisories).

## What's new

### Builds on kernel 7.3

7.3 moved cookie allocation for two `cfg80211` callbacks into `cfg80211`
itself. `remain_on_channel` and `mgmt_tx` now receive the cookie by value
(`u64 cookie`) instead of handing one back through `u64 *cookie`, and
nl80211 has already returned it to userspace by the time the driver runs.

The build failed on the two prototypes, but matching them was not enough.
A driver that keeps minting its own cookie reports ready-on-channel,
remain-on-channel expiry and mgmt TX status under values userspace never
saw. wpa_supplicant drops such events as "not for us", so P2P listen,
GAS/ANQP and DPP exchanges would stall. The driver now uses cfg80211's
cookie whenever the kernel supplies one.

Both changes are detected the way
[#58](https://github.com/WimLee115/rtl8852au-build/issues/58) settled on: a
`__builtin_types_compatible_p()` probe of the kernel's own
`struct cfg80211_ops`, one per member, so a distro that backports either
change into an older kernel is handled too.

### Builds on kernel 7.4

- **`ndo_do_ioctl` is gone** from `struct net_device_ops`. It went
  together with the two fallbacks that still reached it:
  `dev_siocdevprivate()`'s, for drivers without `.ndo_siocdevprivate`, and
  wext's "old driver API", for private commands without an `iw_handler`.
  The `Makefile` probes `netdevice.h` for the member. Where it is gone, the
  driver registers `.ndo_siocdevprivate`, so the private command table
  (`SIOCDEVPRIVATE`) and the Android command set (`SIOCDEVPRIVATE+1`)
  still reach `rtw_ioctl()` and its `CAP_NET_ADMIN` check.
- **The key callbacks take an `enum nl80211_key_type`.** `add_key`,
  `get_key` and `del_key` traded `bool pairwise` for the enum, to admit
  `NL80211_KEYTYPE_CIGTK`. Probed shims hand the driver what nl80211
  passed before 7.4, and refuse CIGTK with `-EOPNOTSUPP` rather than
  install it as a group key.

### The in-kernel `rtw89_8852au` is blacklisted

7.3 ships `rtw89_8852au` for the same USB IDs as this driver. On
`7.3.7+kali.3`, `modprobe -R` resolves the TX20U Plus's alias
(`2357:013f`) to `rtw89_8852au` first and `8852au` second. udev loads both
on plug-in, and whichever binds first keeps the adapter.

`dkms-install.sh` now writes `/etc/modprobe.d/blacklist-rtw89_8852au.conf`,
and unloads `rtw89_8852au` if it already holds an adapter.
`dkms-remove.sh` deletes the file again. To try the in-kernel driver
instead, delete that file (or run `dkms-remove.sh`) and replug.

### Also in this release

- **Dashboard dependencies brought current:** `click` 8.5.1 and `markupsafe`
  3.0.4, both pulled in by Flask. Neither had an advisory. Still
  hash-locked; restart the dashboard after `git pull` if you run it.
- **CONTRIBUTING describes the release process as it is run**, tagging
  included. Tagging was the step that `v1.18.1` missed.

## Known limitation on 7.4

7.4 also removed wext's fallback to the driver for private commands without
an `iw_handler`. So the legacy commands `RTL_IOCTL_WPA_SUPPLICANT` and
`RTL_IOCTL_HOSTAPD` answer `-EOPNOTSUPP` there, whatever the driver
registers. Only Realtek's own wext-era wpa_supplicant/hostapd drivers used
them. nl80211 userspace — every current wpa_supplicant, hostapd, `iw` and
NetworkManager — is unaffected.

## Verification

| Kernel | Result |
|---|---|
| Kali `7.3.7+kali.3` | Clean build, and a real DKMS autoinstall: `dpkg --configure -a` completed the very upgrade that had failed |
| kernel.org `7.4.0` | Clean build (`defconfig` + `modules_prepare`, as CI does it). CI's newest-stable job builds it too, for the first time since 7.4 landed |
| Kali `7.2.15+kali` | Clean build. Same functions selected and same warning count (1143) as a `v1.18.1` build |
| Kali `7.1.5+kali` | Clean build |
| CI | Longterm 6.18.70, Ubuntu 22.04 and 24.04, the DKMS dry-run with the new blacklist checks, CodeQL |

For each kernel, `nm` on the built `8852au.ko` shows which shim the ops
table ended up with:
- the `*_cookieval` shims on 7.3 and 7.4 only;
- the `*_keytype` shims and `rtw_siocdevprivate` on 7.4 only;
- on 7.2.15 and 7.1.5, the same functions as before.

Not yet run: `tests/run_tests.sh` with the adapter on a 7.3 or 7.4 kernel.

---

**Disclaimer.** Independent community fork — not affiliated with, endorsed by, or sponsored by Realtek Semiconductor Corp. or any hardware vendor named here. Released under the **GNU GPL-2.0**, provided "AS IS" without warranty of any kind.
