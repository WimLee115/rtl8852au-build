# Changelog

All notable changes to this fork are documented here. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); the project uses
the Realtek vendor version `1.15.0.1` as its baseline and tracks fork-local
changes in this file.

## [Unreleased]

## [1.19.0] — 2026-12-23

Kernel 7.3 and 7.4 support. On Kali's `7.3.7+kali.3` the DKMS rebuild
failed, which left `apt upgrade` with an unconfigured `linux-image` and
`linux-headers`; kernel.org `7.4.0` — CI's newest-stable probe — broke in
two more places. Re-run `sudo ./dkms-install.sh` after upgrading, then
`sudo dpkg --configure -a` if a kernel upgrade had already failed on it.

### Fixed
- **Kernel 7.3: `remain_on_channel` and `mgmt_tx` take cfg80211's cookie
  by value.** 7.3 moved cookie allocation for both callbacks into
  cfg80211: `u64 *cookie`, through which the driver handed back a cookie
  it minted, became `u64 cookie`, which nl80211 has already returned to
  userspace by the time the driver runs. The build failed with two
  `-Wincompatible-pointer-types` errors in `ioctl_cfg80211.c`; DKMS turned
  that into a failed autoinstall and dpkg into a half-configured kernel.
  Matching the prototype alone would not have been enough: a driver that
  keeps minting its own cookies reports ready-on-channel, expiry and TX
  status under values userspace never saw, and wpa_supplicant drops them
  as "not for us" — P2P listen, GAS/ANQP and DPP exchanges stall. Each
  member now gets the same `__builtin_types_compatible_p()` probe as 7.2's
  `rx_addr` (`RTW_CFG80211_ROC_COOKIE_BY_VAL`,
  `RTW_CFG80211_MGMT_TX_COOKIE_BY_VAL`), probed separately because a
  distro can backport one without the other; a by-value shim passes
  cfg80211's cookie in, and the implementations only mint one when the
  probe is false. Nothing changes on older kernels — checked in the built
  modules: on 7.3.7 the ops table points at the new `*_cookieval` shims,
  on 7.2.15 still at `remain_on_channel_rxaddr` and the original
  `mgmt_tx`.
- **Kernel 7.4: `ndo_do_ioctl` is gone.** 7.4 removed the member from
  `struct net_device_ops`, together with both fallbacks that still
  reached it: `dev_siocdevprivate()`'s, for drivers without
  `.ndo_siocdevprivate`, and wext's "old driver API" one, for private
  commands without an `iw_handler`. The `Makefile` now probes
  `netdevice.h` for the member's declaration (`RTW_HAS_NDO_DO_IOCTL`;
  the kerneldoc line spelling the same prototype cannot match). Where it
  is gone, both netdev ops tables register `.ndo_siocdevprivate` instead,
  so the private command table (`SIOCDEVPRIVATE`) and the Android
  command set (`SIOCDEVPRIVATE+1`) still reach `rtw_ioctl()` and its
  `CAP_NET_ADMIN` check. `is_rtw_ndev()` recognises the driver's netdevs
  by `ndo_start_xmit == rtw_xmit_entry` instead, which is set in exactly
  the same two ops tables, so its answer is unchanged on every kernel.
  The legacy wext commands `RTL_IOCTL_WPA_SUPPLICANT` and
  `RTL_IOCTL_HOSTAPD` have no path left on 7.4 whatever the driver does;
  only Realtek's own wext-era wpa_supplicant/hostapd drivers used them,
  and nl80211 userspace is unaffected.
- **Kernel 7.4: the key callbacks take an `enum nl80211_key_type`.**
  `add_key`, `get_key` and `del_key` traded `bool pairwise` for
  `enum nl80211_key_type type`, to admit a new `NL80211_KEYTYPE_CIGTK`.
  Probed per member like the rest; the shims hand the implementations
  `type == NL80211_KEYTYPE_PAIRWISE` — exactly what nl80211 passed before
  7.4, after refusing every other type itself — and refuse CIGTK, which
  7.4's nl80211 now lets through, with `-EOPNOTSUPP` rather than install
  it as a group key.

Verified with clean builds against kernel.org `7.4.0` (`defconfig` plus
`modules_prepare`, as CI does it) and Kali's `7.3.7+kali.3`,
`7.2.15+kali` and `7.1.5+kali` headers, and with a real DKMS autoinstall
on `7.3.7+kali.3`: re-running `dkms-install.sh` and then
`dpkg --configure -a` completed the very kernel upgrade that had failed.

### Changed
- **`dkms-install.sh` blacklists the in-kernel `rtw89_8852au`.** From
  Linux 7.3 the kernel ships `rtw89_8852au` for the same USB IDs as this
  driver, the TX20U Plus's `2357:013f` among them. udev loads every
  module whose alias matches a new device, so both came up on plug-in
  and whichever bound first kept the adapter — on `7.3.7+kali.3`,
  `modprobe -R` resolves the TX20U Plus's alias to `rtw89_8852au` first
  and `8852au` second. The script now writes
  `/etc/modprobe.d/blacklist-rtw89_8852au.conf`, and unloads
  `rtw89_8852au` if it already holds an adapter so the final `modprobe`
  can bind this driver; `dkms-remove.sh` deletes the file again, but only
  while it still carries the install script's header. CI checks both
  directions.
- **Dashboard dependencies brought current:** `click` 8.3.3 → 8.5.1 and
  `markupsafe` 3.0.3 → 3.0.4, both pulled in by Flask. Neither had an
  advisory; Dependabot's monthly pip run simply had not reached them yet.
  `requirements.txt` stays hash-locked, with every published file of each
  version.

## [1.18.1] — 2026-11-12

Security release on top of `1.18.0`: three vulnerabilities, all shipped
since `v1.15.0.1+8`, found in a review of the whole tree. Upgrade, re-run
`sudo ./dkms-install.sh`, and restart the dashboard if you use it. Each one
has an "am I affected?" check in
[`SECURITY.md`](SECURITY.md#published-advisories).

### Security
- **Dashboard: broadcast SSIDs rendered as HTML, and a module parameter
  written unvalidated into `/etc/modprobe.d` — together, root command
  execution from radio range** (CVSS 3.1 8.8,
  `AV:A/AC:L/PR:N/UI:R/S:C/C:H/I:H/A:H`; CWE-79, CWE-93). `app.js` put
  server data into `innerHTML` unescaped — SSIDs from scans and from
  monitor-mode frames, which any nearby transmitter chooses, the connected
  SSID, and the USB product string, which the device itself reports. And
  `/api/advanced` took `rtw_country_code` as free text, so a value with a
  newline appended its own line to `/etc/modprobe.d/8852au.conf`: an
  `install 8852au <command>` line there runs `<command>` as root on the next
  module load, which `/api/advanced/reload` performs. Script smuggled in
  through an SSID runs with the dashboard's credentials and can do both.
  Every server value is now escaped (`esc()` in `app.js`), the
  quick-connect button carries its SSID in a data attribute instead of an
  inline `onclick`, `rtw_country_code` must be two letters or digits,
  numbers are written in canonical form, and `write_modprobe_conf()` drops
  any value that is not a single safe token.
- **Dashboard: no CSRF defence.** The browser sends HTTP Basic credentials
  by itself, so a page on any site could make it POST here — disconnect
  Wi-Fi, toggle monitor mode, reload the module, run the tests.
  State-changing requests whose `Origin` or `Sec-Fetch-Site` names another
  origin are now refused, and every response carries
  `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`,
  `Referrer-Policy: no-referrer` and a CSP that rules out framing,
  `<base>`, `<object>` and foreign form targets.
- **Driver: private ioctls had no capability check** (CVSS 3.1 6.6,
  `AV:L/AC:L/PR:L/UI:N/S:U/C:L/I:L/A:H`; CWE-862). The kernel leaves
  `SIOCDEVPRIVATE` for the driver to guard, and `rtw_ioctl()` did not, so any
  local user could reach the vendor private-command table — MAC and RF
  register writes (`write`, `rfw`, `phl_set_io`), the channel plan — and
  the Android command set, `COUNTRY` and `STOP` included. `rtw_ioctl()` now
  requires `CAP_NET_ADMIN`.
- **`dkms-install.sh` left the DKMS source tree writable by the user who
  owned the checkout** — a local privilege escalation to root (CVSS 3.1
  7.3, `AV:L/AC:L/PR:L/UI:R/S:U/C:H/I:H/A:H`; CWE-732). The script copied
  the tree to `/usr/src/<name>-<version>` with `tar -c | tar -x` running as
  root, and a root-run `tar -x` restores the owner recorded in the archive,
  so the copy kept the checkout's uid and its `664`/`775` modes. DKMS
  rebuilds that tree as root on every kernel upgrade and sources its
  `dkms.conf` as a shell script, so that user — or anything running as
  them — could edit `dkms.conf` or the source and have root execute it on
  the next kernel upgrade without sudo; where the DKMS MOK key is enrolled
  for Secure Boot, DKMS also signed the resulting module. Present since the
  DKMS scripts were added (`v1.15.0.1+8` through `v1.18.0`). The extract
  now runs with `--no-same-owner --no-same-permissions`, followed by
  `chown -R root:root` and `chmod -R u-s,g-s,go-w`, and the install refuses
  a tree that contains symlinks. A new CI step fails the build if anything
  in the installed tree is not owned by `root:root`, is writable by group
  or other, or is a symlink.
- **Hardening.** `CONFIG_PROC_DEBUG` proc entries are created `0600`
  instead of the vendor's `0666`: in a debug build, `write_reg` would let
  any local user write registers and `sec_cam` would show them the live
  Wi-Fi keys. Default builds create no proc entries and debug builds do not
  currently compile, so no released module exposed them. `MOK.priv` and
  `MOK.der`, which `make sign` writes into the tree, are now git-ignored.

### Fixed
- `suspend_rtw8852au` compared with `==`, which `dash` — `/bin/sh` on
  Debian and Ubuntu — rejects as an unexpected operator, so the sleep hook
  never unloaded or reloaded the module there. It now uses `=`.

### Added
- `tests/test_dashboard.py`: offline regression tests for the dashboard
  fixes through Flask's test client — no root, no hardware — run by CI.
  9 of its 13 tests fail against 1.18.0.

## [1.18.0] — 2026-11-09

Extends kernel compatibility on top of `1.17.0`: kernel 7.2 support —
the first release that builds on it — with the two `cfg80211` pieces of
that port converted from version gates to compile-time probes of the
kernel's own headers, plus two new USB IDs and two `phl_role` crash
fixes.

### Added
- **USB ID `3625:010d` for the TP-Link Archer TX30U Plus.** The adapter
  first enumerates as a Realtek mass-storage "DISK" (`0bda:1a2b`) and then
  re-enumerates as `3625:010d` with a single vendor-specific interface
  (`ff/ff/ff`, 1 bulk-IN + 7 bulk-OUT endpoints). Without an entry in
  `rtw_usb_id_tbl[]` the module loaded but never bound, so no `wlan`
  interface appeared. Verified on Linux 6.12.113 (Debian 13): the driver
  binds, associates to a WPA2 5 GHz AP, and passes traffic (about
  205 Mbit/s over USB 3 with `rtw_switch_usb_mode=1`). Marked **Tested**
  (reported); the chipset is inferred from the working driver, not from an
  FCC lookup.
- **USB ID `2357:012e` for the TP-Link Archer TX20U**, reported in
  [#53](https://github.com/WimLee115/rtl8852au-build/issues/53) as
  "Interface not created" — the device's `lsusb -v` shows a plain
  vendor-specific interface (class/subclass/protocol `ff/ff/ff`) typical
  of this chipset family, but `2357:012e` had no entry in
  `rtw_usb_id_tbl[]`, so the kernel never matched the device to this
  driver and no `wlan` interface appeared. The pre-fork vendor README
  once listed this exact ID (under the name "TX20U Nano") as supported,
  but it never actually made it into `os_dep/linux/usb_intf.c` at any
  point in this fork's history — confirmed with `git log -p -S012e`
  against the whole file history, back to the `1.15.0.1` baseline. Added
  next to the other TP-Link entries in `usb_intf.c` and to both device
  tables; marked **Recognised** rather than Tested since the reporter
  flagged this as untested hardware requesting support, not a confirmed
  working device — pending their confirmation that the interface now
  binds and associates.

### Fixed
- **Kernel 7.2 builds — and the two `cfg80211` pieces of that port no
  longer key off a version number.** 7.2 broke the build three ways:
  `strncpy()` is gone from `include/linux/string.h` (only `strscpy`,
  `strscpy_pad` and the `strtomem` family remain),
  `WIPHY_FLAG_SUPPORTS_5_10_MHZ` was dropped from `enum wiphy_flags`
  (its `BIT(22)` is now a hole between `HAS_REMAIN_ON_CHANNEL` and
  `HAS_CHANNEL_SWITCH`), and `struct cfg80211_ops.remain_on_channel`
  gained a trailing `const u8 *rx_addr`. The initial port
  ([#55](https://github.com/WimLee115/rtl8852au-build/pull/55),
  contributor: pablobascunana) gated all three on
  `LINUX_VERSION_CODE >= 7.2.0` and also fixed the include paths —
  kbuild 6.13+ leaves `$(src)` relative for out-of-tree modules, so
  `-I$(src)/include` resolved against the kernel tree and missed
  `drv_types.h`; `$(M)` is the absolute module directory during the
  kbuild pass.
  Two of those three version gates have now been replaced, because
  [#58](https://github.com/WimLee115/rtl8852au-build/issues/58)
  established in this same file that `LINUX_VERSION_CODE` is not a
  usable signal for a `cfg80211` change: distros backport individual
  `cfg80211_ops` signature changes into kernels whose version macro
  never moves (Ubuntu noble shipped the `.set_monitor_channel` change in
  a `6.8.0-147` point release), and no numeric threshold separates
  kernels needing opposite prototypes — jammy's `linux-azure`
  `6.8.0-1064` reports the *identical* `LINUX_VERSION_CODE` as noble's
  `6.8.0-147` yet wants the older arity. `remain_on_channel` is exactly
  that kind of change, so it now uses the same compile-time type probe
  #58 settled on: `__typeof__` on a NULL-cast member access gets the
  kernel's own declared type for the member, and
  `__builtin_types_compatible_p()` picks which of two thin shims
  `__builtin_choose_expr` references. `rx_addr` is accepted and
  dropped — the driver hands the request to
  `rtw_phl_remain_on_ch_cmd()`, which has no per-request RX address, so
  behaviour is unchanged from a pre-7.2 kernel.
  `WIPHY_FLAG_SUPPORTS_5_10_MHZ` can't use that trick: it is an
  enumerator, invisible to the preprocessor, so `#ifdef` cannot see it
  and there is no type to compare. The top-level `Makefile` greps the
  kernel's real `include/net/cfg80211.h` instead, matching only the
  enumerator's *definition* (`NAME =`) so the kerneldoc line above the
  enum (`@NAME: ...`) cannot produce a false positive, and passes
  `-DRTW_HAS_WIPHY_FLAG_SUPPORTS_5_10_MHZ` when it is still there. If
  the header can't be located the flag stays undefined: losing a
  monitor-mode debugging nicety is recoverable, naming a removed
  enumerator is not. `strncpy()` keeps its version gate — it is a
  tree-wide API removal, not the kind of isolated signature change a
  stable series backports (`os_dep/linux/ioctl_cfg80211.c`, `Makefile`,
  `include/osdep_service_linux.h`, `phl/pltfm_ops_linux.h`).
  Verified against both real kernels, in both directions: built the
  module against the installed `linux-headers-7.2.15+kali-amd64` and
  `linux-headers-7.1.5+kali-amd64` packages — each produces a clean
  `8852au.ko`, with the `Makefile` probe reporting the enumerator
  present on 7.1.5 and absent on 7.2.15. Also confirmed the type probe
  is load-bearing rather than passing by accident: inverting it
  reproduces the reported 7.2 error exactly
  (`initialization of 'int (*)(..., u64 *, const u8 *)' from
  incompatible pointer type 's32 (*)(..., u64 *)'`).
- **`rtw_dev_remove()` crashed on a surprise USB removal while
  associated.** It still called `rtw_disassoc_cmd()` on teardown, but
  with the adapter already gone the firmware is unreachable and
  `rtw_disconnect_cmd()` dereferenced a NULL `phl_role` — an oops at
  `RIP: rtw_disconnect_cmd` with interrupts off. The disassoc path is
  now skipped on surprise-remove, the same way `netdev_close()` already
  did it, and bails out if the role is NULL
  ([#59](https://github.com/WimLee115/rtl8852au-build/pull/59),
  `os_dep/linux/os_intfs.c`, `core/rtw_mlme.c`).
- **A `cfg80211` signature change some distros backport without any
  version-number tell broke the DKMS build — and took three attempts to
  stop guessing at.** Upstream commit `9c4f83092775` ("wifi: cfg80211:
  pass net_device to .set_monitor_channel") added a `struct net_device
  *dev` parameter in v6.13, backported into the 6.12 stable series
  starting at 6.12.101. This driver only switched to the new
  3-argument prototype at `LINUX_VERSION_CODE >= 6.17`, already too
  high for plain upstream/stable kernels, and useless for distros that
  backport it earlier into kernels whose version macro doesn't move:
  Ubuntu noble's `6.8.0-147-generic` has it (its own changelog:
  "Upstream stable to v6.6.148, **v6.12.101**", versus "v6.12.94" and no
  cfg80211 mention one upload earlier in `6.8.0-146.146`).
  Attempt 1 added an `UTS_UBUNTU_RELEASE_ABI >= 147` escape hatch gated
  on `LINUX_VERSION_CODE == KERNEL_VERSION(6, 8, 0)`, assuming Ubuntu
  pins that macro at exactly `6.8.0` for noble's whole lifetime — wrong:
  the real `linux-headers-6.8.0-147-generic` package (downloaded from
  archive.ubuntu.com to check) reports `LINUX_VERSION_CODE 395276`, i.e.
  `KERNEL_VERSION(6, 8, 12)` — Canonical drifts that number upward
  rebasing onto newer stable baselines, independently of the fixed
  `6.8.0-<abi>-generic` string `uname -r` reports — so the `==` check
  went false and the branch never fired. Attempt 2 widened it to a
  range (`>= 6.8.0` and `< 6.12.101`), verified against that same real
  package; CI's `ubuntu-22.04` job promptly broke a *different* build
  (jammy's `linux-azure` `6.8.0-1064-azure`) with the opposite error —
  downloading that kernel's actual headers package showed why: it
  reports the identical `LINUX_VERSION_CODE` (`KERNEL_VERSION(6, 8,
  12)`, same as noble's) and a *higher* `UTS_UBUNTU_RELEASE_ABI` (`1064`
  vs `147`) despite still having the old 2-argument prototype — the ABI
  counter isn't comparable across different kernel source packages, so
  no threshold on it is both wide enough for every future noble update
  and narrow enough to exclude every other flavour.
  Attempt 3 (this one) stops inferring the prototype from version
  numbers entirely and asks the compiler what the kernel's own `struct
  cfg80211_ops.set_monitor_channel` actually is: `__typeof__` on a
  NULL-cast member access (the `container_of()` trick) gets its
  declared type without needing an instance, and
  `__builtin_types_compatible_p()` compares that against the 3-arg
  prototype — the same kind of GCC/Clang builtin the kernel's own
  `__same_type()`/`min()`/`max()` already lean on, so every compiler
  that can build the kernel already supports it. `__builtin_choose_expr`
  then picks, per-build, which of two tiny wrapper functions actually
  gets referenced, so the compiled `.set_monitor_channel` always matches
  whatever this kernel's headers declare — no version number involved
  (`os_dep/linux/ioctl_cfg80211.c`). Reported in
  [#58](https://github.com/WimLee115/rtl8852au-build/issues/58) against
  a TP-Link `2357:0141` (RTL8852AU) on Ubuntu 24.04.5 LTS.
  Verified against both real kernels this time, not just their headers:
  downloaded the full `linux-headers-6.8.0-147-generic` + common package
  pair (noble) and `linux-headers-6.8.0-1064-azure` + its
  `linux-azure-6.8-headers-*` common package (jammy), extracted them
  into one shared tree the way a real install lays them out so their
  cross-package symlinks (`scripts/`, `Kconfig`, `Documentation`)
  actually resolve, and ran this project's own real build
  (`make KVER=... KSRC=...`, matching `dkms.conf`'s invocation) against
  each — both produce a clean `8852au.ko` with zero errors. First
  confirmed the type-probe mechanism in isolation too: a standalone
  harness with hand-written 2-arg and 3-arg `cfg80211_ops` compiled
  clean under `-Werror=incompatible-pointer-types` either way, and
  printed the right probe value (`0`/`1`) for each.
- **`_connect_cmd_done()` had the same unguarded `phl_role` read that 1.17.0
  fixed one level up.** 1.17.0 closed the NULL-`phl_role` race in
  `_connect_msg_hdlr()`'s top-level dispatch, but `_connect_cmd_done()` —
  called from three cases in that same switch (`MSG_EVT_CONNECT_END`,
  `MSG_EVT_DISCONNECT`, and the `send_disconnect` fallback) — re-reads
  `a->phl_role` on its own and dereferences `role->hw_band` with no check
  of its own:
  ```
  BUG: kernel NULL pointer dereference, address: 000000000000001e
  RIP: _connect_cmd_done+0x47/0x90 [8852au]
  ```
  Same hazard as before: `rtw_hw_iface_deinit()` frees the role and clears
  `phl_role` from `netdev_close()` with no lock shared with the connect
  dispatcher thread, so a queued connect-module message can still be
  in flight against a role that was just freed. Matches the trigger and
  hardware from [#52](https://github.com/WimLee115/rtl8852au-build/issues/52):
  TP-Link Archer TX35U Plus (`3625:010f`), two failed WPA attempts against a
  phone hotspot on 2.4GHz, WiFi switched off from the network panel
  afterward, kernel `6.8.0-138-generic` — hit again after upgrading to
  1.17.0 expecting the earlier fix to cover it. Now guarded the same way as
  the rest of the switch: skip `rtw_phl_free_cmd_token()` and log instead of
  dereferencing a NULL role, still clearing `connect_token`/`connect_state`
  so the adapter doesn't get stuck (`core/rtw_mlme.c`). Build-verified clean
  against Linux `7.1.5+kali-amd64` headers, and now field-verified on the
  reporter's own `3625:010f` hardware: a `wpa_supplicant -dd` capture against
  the same phone hotspot shows six consecutive `CTRL-EVENT-ASSOC-REJECT
  status_code=1` attempts against the same BSSID — three times what used to
  crash the kernel — with no `BUG` in dmesg, confirming the guard holds under
  the exact failure pattern that found the bug. The station-mode
  authentication failure itself is unchanged and remains the open question in
  #52: every attempt is rejected at association, before the 4-way handshake,
  so this is the hotspot declining the STA rather than a PSK/key problem.
  Reading the request-building path (`_issue_assocreq()` in
  `core/rtw_mlme_ext.c`, fed by the HT/VHT/HE/RSN restructuring in
  `rtw_joinbss_cmd()`, `core/rtw_cmd.c`) found no malformed-IE cause — both
  build the STA's own capability elements from local hardware state rather
  than echoing the AP's, so the next step is an over-the-air capture of the
  actual association exchange, which `wpa_supplicant`'s log can't show on its
  own.

  Update from [#52](https://github.com/WimLee115/rtl8852au-build/issues/52):
  the station-mode rejects cleared up on their own once the reporter had a
  real AP — their ISP resolved an outage that had them relying on a phone
  hotspot — and reset the NetworkManager connection profile (`Forget`, then
  reconnect). No over-the-air capture ended up being needed, and nothing in
  the driver's association path changed; the most likely explanation is a
  stale NetworkManager/wpa_supplicant profile rather than anything in
  `_issue_assocreq()` or `rtw_joinbss_cmd()`.

## [1.17.0] — 2026-08-29

Extends kernel compatibility on top of `1.16.1`: kernel 7.1 support, two
more MLME/HAL crash fixes, and CI hardened against silent failures.

### Added
- **Every CI job now carries an explicit `timeout-minutes`** — 20 for the
  distro build matrix, 25 for `build-mainline`, 20 for the DKMS dry-run,
  and 10 for the Python job and both Pages jobs. GitHub's default is six
  hours, and a run on `main` showed what that costs: `Install build
  dependencies` sat for 22 minutes on an `apt-get update` retrying an
  unreachable `azure.archive.ubuntu.com` mirror, against a normal job time
  of under two minutes. Weekly scheduled runs make that worse — nobody is
  watching a Monday-morning build, so a hung job would hold a runner slot
  most of the day before the default fired. Each limit is roughly ten times
  the observed runtime, so ordinary mirror slowness still passes.
- **CI runs weekly on a schedule** (Mondays, 05:17 UTC) in addition to push
  and pull-request triggers. The `build-mainline` job resolves the newest
  kernel.org stable and longterm releases at run time, so what it tests moves
  on its own — on a push-only trigger a quiet week produced no signal at all,
  and a new LTS that broke the build would sit undetected until the next
  commit. Monday because Linus cuts releases on Sunday; off the hour because
  scheduled runs cluster and get delayed at `:00`.

### Changed
- **Both READMEs and the project site now say kernel 7.1 builds.** The
  kernel badge, compatibility table and CI notes moved from "verified up to
  7.0.12, 7.1 does not build" to "verified up to 7.1.5" now that the
  cfg80211/pppoe fix above closes the two blockers that actually hit that
  kernel. The remaining two blockers (`strncpy`, the dropped wiphy flag)
  are reattributed to "somewhere between 7.1.0 and 7.2" instead of being
  listed as reasons 7.1 fails, since neither reproduced on 7.1.5.
- **`0bda:8832` (Realtek RTL8832AU reference board) moves from
  Recognised to Tested (reported)** in the supported-devices table.
  The reporter in
  [#43](https://github.com/WimLee115/rtl8852au-build/issues/43) ran the
  full suite on a DKMS install under kernel `7.0.12+kali-amd64` — 30
  tests, 27 passed, 0 failed — and confirmed association and monitor
  mode on the device. The status carries a *(reported)* suffix, and the
  legend in both READMEs and on the landing page now says what that
  means: the verification comes from the person who filed the hardware
  request, with the evidence in their issue, rather than from the
  maintainer on hardware in hand. Without that distinction *Tested*
  would quietly claim more than the project can vouch for.
- **`build-mainline` now records the kernel it resolved** in the job summary,
  on success as well as failure. A bare green tick did not say which version
  was actually tested, which is precisely the question a scheduled run raises.
- **Both READMEs now say what actually blocks kernel 7.x.** They named the
  cfg80211 callback refactor as the sole reason 7.1 does not build, and pinned
  the expected newest-stable failure to 7.1. A probe against 7.2 found four
  independent blockers rather than one — the cfg80211 refactor, the removal of
  `strncpy`, the reworked pppoe structs behind `CONFIG_RTW_BR_EXT`, and a
  dropped wiphy flag — and the newest stable has since moved on to 7.2, so the
  version-pinned wording was going stale on its own. The build claim now reads
  "7.1 and newer", and the CI note is phrased against the outstanding port
  rather than one release.
- **The DKMS dry-run no longer waits on the build matrix.** It shares no
  artefact with those jobs — `dkms-install.sh` strips `*.ko` and `*.o` out of
  the tree it copies, and `dkms build` compiles from source — so `needs: build`
  only ever ordered them. The cost was real: a job skipped because its `needs`
  went unmet reports *success*, and `DKMS scripts dry-run` is a required check,
  so a single stalled Ubuntu mirror in one build leg turned a required check
  green without running it. It also gated the repository's only `shellcheck`
  run behind an apt step on a different runner.

### Fixed
- **Kernel 7.1.0 broke the cfg80211 station/key callbacks and the pppoe
  bridge-extension code.** Nine `cfg80211_ops` callbacks (`add_key`,
  `get_key`, `del_key`, `set_default_mgmt_key`, `get_station`,
  `add_station`, `del_station`, `change_station`, `dump_station`) and the
  three call sites of `cfg80211_new_sta`/`cfg80211_del_sta` switched from a
  `net_device *` to a `struct wireless_dev *` parameter; each is now
  version-gated on `LINUX_VERSION_CODE >= KERNEL_VERSION(7, 1, 0)`, deriving
  `net_device` from `wdev->netdev` so the function bodies stay unchanged
  (`os_dep/linux/ioctl_cfg80211.c`). The same kernel dropped
  `pppoe_hdr.tag`/`pppoe_tag.tag_data` from kernel-visible headers; the two
  direct field accesses in `core/rtw_br_ext.c` are replaced with pointer
  arithmetic on `sizeof(struct pppoe_hdr)` / the existing `TAG_HDR_LEN`
  macro, which is correct on every kernel version because those were always
  flexible array members and never counted toward `sizeof`. Verified with a
  clean build and a real DKMS autoinstall against Linux
  `7.1.5+kali-amd64` headers, and confirmed functionally on that kernel
  against a real RTL8852AU adapter: `tests/run_tests.sh --scan`
  (`TestWiFiScan`, 3/3 — scan trigger, scan results, supported bands), a
  manual monitor-mode cycle (`iw` reports `type monitor`; a `tcpdump`
  capture on the interface showed beacon/RTS/CTS/ACK/BA frames with correct
  radiotap headers and zero kernel-side drops), and the full non-destructive
  suite via the dashboard's *Run tests* control (26/30 passed, 0 failed, 0
  errors; the 4 skips are the expected ones — the two destructive classes
  opting out by default, `TestProcFS` with `CONFIG_PROC_DEBUG=n`, and one
  scan pass that returned no BSS). Of the four blockers a 2026-08-18 probe found
  against 7.2, this closes two; the `strncpy` removal and a dropped wiphy
  flag did not reproduce on 7.1.5, so they sit somewhere between 7.1.0 and
  7.2 — exact boundary still unconfirmed.
- **A stale connect message could crash on a freed `phl_role`.**
  `_connect_msg_hdlr()` read `padapter->phl_role` and immediately
  dereferenced it (`role->hw_band`) before the switch on the message event,
  with no NULL check — a later case in the same switch
  (`MSG_EVT_SWCH_START`) already guarded against a NULL role, so the race
  was known but not closed at this earlier point. Reported in
  [#52](https://github.com/WimLee115/rtl8852au-build/issues/52): TP-Link
  Archer TX35U Plus, two failed WPA attempts followed by turning WiFi off
  from the network panel, kernel `6.8.0-138-generic`. The handler now falls
  through to the existing `send_disconnect` cleanup path, same as every
  other unrecoverable failure it handles (`core/rtw_mlme.c`).
- **The dashboard install instructions failed outright on Debian/Kali.**
  `pip install --require-hashes -r dashboard/requirements.txt` hit
  `error: externally-managed-environment` (PEP 668) on any current
  Debian/Kali Python, which refuses a system-wide `pip install` by
  default. Both READMEs and `docs/dashboard(.nl).md` now create a venv
  first (`python3 -m venv .venv`) and install/run through it; `.venv/` is
  already covered by the blanket `.*` rule in `.gitignore`, so no rule
  needed adding there. Found while live-testing the dashboard after the
  kernel 7.1 fix above.
- **CI no longer hangs on a stalled Ubuntu mirror.** The runners resolve
  archives through a mirrorlist; when the Azure mirror is unreachable, apt
  falls back to `archive.ubuntu.com`, where a connection can stall with the
  response headers received and the body never arriving. apt applies no
  transfer timeout by default, and retries do not help because a stall is not
  an error — so it waits forever. On 2026-08-18 that cost four jobs 20-25
  idle minutes each, in three separate runs, always on the same
  `<suite>-security InRelease` fetch; jobs that reached the Azure mirror in
  those same runs finished in about two minutes. Package installation now
  goes through `.github/scripts/apt-install.sh`, which sets
  `Acquire::http/https::Timeout` (turning a stall into a retryable failure),
  `Acquire::Retries`, and `DPkg::Lock::Timeout` for a runner where
  unattended-upgrades still holds the dpkg lock, with `timeout(1)` plus a
  shared 600-second budget as the backstop. That budget matters beyond speed:
  a job killed by `timeout-minutes` reports `cancelled`, for which GitHub
  sends no failure notification, so a stall on the weekly schedule would have
  passed silently — a failing *step* is a real red X that names apt.
- **The two `curl` downloads in `build-mainline` carry the same protection.**
  `kernel.org/releases.json` and the ~150 MB kernel tarball ran without a
  connect timeout, retry or stall detection, which is the same failure class
  in the job with the largest transfers. Both now use `--retry` with
  `--speed-limit`/`--speed-time`, which aborts a transfer that has gone quiet
  rather than one that is merely slow, and `--retry-max-time` to bound the
  retry sequence. That last part was the catch: `--max-time` applies to a
  single attempt, so `--retry 3 --max-time 900` on the ~150 MB tarball was
  really a 3615-second ceiling — over an hour, against a job limited to 25
  minutes. The stall protection was real; the total was bounded by nothing
  except the job timeout it was written to stay inside.
- **A failed `make` no longer passes the build step.** `make | tee build.log`
  reports tee's exit status, not make's, so the distro matrix relied entirely
  on the `test -f 8852au.ko` that follows — and that only catches failures
  which leave no module behind. `all:` builds `firmware` and `modules` as
  independent goals with no ordering between them, so under `-j` make can fail
  on the firmware step and still link `8852au.ko`, exiting non-zero into a
  green tick. The step now sets `pipefail`, as the mainline job always has.
  `Module metadata` had the same defect from the other direction: `modinfo` on
  a missing or unreadable module exits 0 once piped into `head`, so that step
  could never fail either. It reads through `sed` now, which does not close the
  pipe early and therefore reports modinfo's real status.
- **`hal_bcn_deinit()` freed beacon-pool memory while holding the pool's
  spinlock.** Freeing goes through `_os_mem_free()`, which bottoms out in
  `vfree()` on Linux — not safe to call from atomic context, and holding
  `bcn_pool->bcn_lock` across the loop put every call there. `_os_mem_free()`
  has its own `in_atomic()` guard for exactly this and dumps a stack trace
  when it fires, but the explanatory `RTW_ERR()` line ahead of it compiles
  out in a non-debug build (`CONFIG_RTW_DEBUG=0` is the Makefile default),
  so only the bare trace reached dmesg. It only surfaces when a beacon
  entry is still in the pool at teardown — what a surprise USB removal
  during AP mode leaves behind, since a graceful AP-stop frees the entry
  first via `rtw_free_bcn_entry()`. Reported in
  [#52](https://github.com/WimLee115/rtl8852au-build/issues/52), same
  thread as the connect-crash fix above: TP-Link Archer TX35U Plus, dongle
  hard-unplugged while running as a hotspot, kernel `6.8.0-138-generic`.
  Trace anchored at `hal_bcn_deinit+0xbe/0xc0`, called from
  `rtw_hal_deinit` → `rtw_phl_deinit` → `rtw_hw_deinit` →
  `rtw_dev_remove`. Harmless on that kernel — Ubuntu's generic config
  doesn't enable `CONFIG_DEBUG_ATOMIC_SLEEP` — but freeing vmalloc memory
  under a spinlock is broken regardless of whether a given config catches
  it. Pool entries are now detached from the list under the lock and freed
  after `_os_spinunlock` (`phl/hal_g6/hal_init.c`).

## [1.16.1] — 2026-08-18

A maintenance release on top of `1.16.0`: one monitor-mode kernel panic, three
DKMS packaging faults, and a test suite that reported failures against
perfectly healthy installs.

### Fixed

- **Kernel panic when leaving monitor mode under RX load.**
  `rtw_fill_radiotap_hdr()` runs in softirq from the USB RX tasklet and
  dereferences `padapter->phl_role` for the band, channel and bandwidth
  fields. `netdev_close()` clears that pointer through
  `rtw_hw_iface_deinit()` while the tasklet can still be inside
  `recv_frame_monitor()` — the `netif_running()` guard there is evaluated
  before `skb_copy_expand()`, so it does not cover the radiotap fill that
  follows. The result was a fatal in-interrupt NULL deref (fault address
  `0x4e8` = `chandef.band` in the freed `rtw_wifi_role_t`) after long
  `airodump-ng` captures. The radiotap path now bails out and drops the frame
  when any of `padapter`/`dvobj`/`phl_com`/`phl_role` is NULL, and
  `netdev_close()` skips the disassoc path for a monitor interface, which
  holds no MLME role to disconnect and whose ~700 ms `WAIT_ACK` only widened
  the teardown race. Regression test included.
- **DKMS status checks were racy and matched too loosely.** Both install and
  remove scripts piped `dkms status` into `grep -q`, which closes the pipe on
  its first match; `dkms status` then takes SIGPIPE and exits non-zero, so
  under `set -o pipefail` the whole condition evaluated false. When it lost
  that race the install skipped its cleanup and `dkms add` aborted with
  "DKMS tree already contains". `PACKAGE_VERSION` was also interpolated into
  the regex unescaped, so the dots in a version matched any character. Both
  scripts now let DKMS filter directly (`dkms status -m NAME -v VER`), and the
  module-loaded check tests `/sys/module/<name>` instead of piping `lsmod`.
  Reproduced under `pipefail` with a multi-line status stub: the old form
  matched 0/20 runs, the new form 20/20.
- **DKMS registered under the vendor version.** `dkms.conf` still declared
  `PACKAGE_VERSION` `1.15.0.1` — the Realtek baseline — while the project had
  released `1.16.0` on its own SemVer line, so a fresh install registered
  under the old number. That stale entry was a factor in the install collision
  above.
- **A version bump orphaned the previous DKMS entry.** Both scripts acted only
  on the version `dkms.conf` currently names, so upgrading left the old entry
  registered — and two entries then install the same `8852au.ko` into
  `/updates/dkms` on every kernel upgrade. Worse, `dkms-remove.sh` could no
  longer remove the orphan at all, since the checked-out `dkms.conf` no longer
  matched it. Both scripts now enumerate every registered version of the
  package and clear them, and `dkms-remove.sh` also sweeps the matching
  `/usr/src/<name>-*` trees. The version parser accepts DKMS 2.x and 3.x
  output as well as an "added"-only entry that carries no kernel/arch fields.
- **Kernel-range claims corrected.** Both READMEs advertised "kernel
  6.1 → 7.0+" and claimed CI catches post-6.18 breakage before you hit it.
  Neither held: the newest-stable CI job is non-blocking, and kernel 7.1 does
  not build. The "+" is gone and the 7.1 limitation is named, with "verified
  up to Linux 7.0.12".
- **The test suite no longer fails on a working DKMS install.**
  `tests/test_driver.py` hard-coded the module path to `<repo>/8852au.ko`, so
  anyone who installed with `./dkms-install.sh` — the method the README
  recommends — failed `test_01_module_file_exists`, `test_02_module_info` and
  `test_04_module_srcversion_matches` purely because the module was in
  `/lib/modules/<release>/updates/dkms/` instead, and xz-compressed. The path
  is now resolved at run time: an in-tree build first (so a stale build still
  reports a real srcversion mismatch), then `modinfo -n`, then the DKMS
  directory. `TestModuleReload` picks `insmod` or `modprobe` accordingly,
  since `insmod` cannot load a compressed module.
- **Adapters behind a USB hub are recognised as bound.** `test_01_device_bound`
  matched sysfs entries against `\d+-\d+:\d+\.\d+`, which only covers a device
  on a root port. Behind a hub the port path is dot-separated (`1-8.4:1.0`,
  and `2-1.4.3:1.0` behind chained hubs), so a correctly bound adapter was
  reported as "No USB devices bound to driver". The failure message now also
  lists what the directory actually contained.
- **An empty scan result no longer reports as a failure.**
  `test_02_iw_scan_results` failed whenever no AP was in range. Zero BSSes is
  not evidence of a driver fault — an rfkill block or a shielded room produce
  the same result — so the test now hard-fails only when the scan mechanism
  itself errors, and skips with the reason otherwise.
- Reported in [#43](https://github.com/WimLee115/rtl8852au-build/issues/43),
  where all five failures against a working `0bda:8832` adapter turned out to
  be test-suite artefacts rather than driver faults.

### Added
- `TestSysfsParsing`, a hardware-free test class covering the sysfs and
  module-path parsing above, and a CI step that runs it. Every other class in
  the suite needs a physical adapter, so this logic previously had no
  automated coverage at all.
- `./tests/run_tests.sh --offline` selects that class from the runner — the
  one selection that is meaningful without an adapter or root.

### Removed
- `tools/tapo_rtsp_brute.py` and the whole `tools/` directory. The RTSP
  credential brute-forcer was unrelated to the WiFi driver and out of scope
  for this repository; its CI compile-check, its ruff per-file ignore and its
  entry in the architecture docs are removed along with it.

## [1.16.0] — 2026-08-01

First release under the fork's **own SemVer line**.

> **Versioning note.** Earlier fork tags used the vendor-derived
> `1.15.0.1+N` scheme; the immediate predecessor of this release is
> `1.15.0.1+8` (2026-05-11). Starting here the fork adopts plain
> SemVer, beginning at `1.16.0` — one step above the Realtek
> `1.15.0.1` baseline, so the version keeps climbing from the previous
> tag instead of appearing to roll back. The upstream Realtek baseline
> remains `v1.15.0.1-2`, and every fork change is still tracked in this
> file and exported under [`patches/`](patches/).

### Highlights

- **Builds on kernel 6.1 → 7.0+** — twelve version-gated compatibility
  patches, now continuously built against distro kernels *and* the
  newest kernel.org stable and longterm releases in CI.
- **Stable monitor mode** — four RX-path crash fixes (UBSAN OOB,
  NULL-deref, SKB use-after-free, race/double-free) plus a
  hardware-validated fix for the `rmmod`-while-associated panic.
- **Batteries included** — idempotent DKMS install, a loopback-only
  Flask dashboard with per-host auth, a live-adapter `unittest` suite,
  hash-locked Python deps, firmware-blob checksums, and EN/NL docs.

The entries below are the changes since `1.15.0.1+8`.

### Changed

- **Documented kernel 7.0 support.** The compatibility badge and table now
  advertise the 6.1 → 7.0 range. No driver source changed — the existing
  6.17/6.18 `LINUX_VERSION_CODE` gates already carry the build across the
  7.0 boundary.
- **CI now builds against current mainline kernels.** A new `build-mainline`
  job compiles the module against the latest kernel.org stable and longterm
  releases, resolved at run time (so it tracks 6.19 / 7.0 and beyond without
  edits). Previously CI only exercised the GitHub runner's distro kernel
  (~6.8-6.11), so post-6.18 breakage could reach users unnoticed. The
  `stable` channel is currently informational (non-blocking): kernel 7.1
  refactored a large set of `cfg80211_ops` callbacks from `net_device` to
  `wireless_dev`, which needs a dedicated version-gated port; `longterm`
  (LTS) stays a hard signal.

### Fixed

- **`-Werror=empty-body` on strict (CONFIG_WERROR) kernel trees.** With
  `CONFIG_DBG_COUNTER` off, the `DBG_COUNTER()` macro expanded to nothing,
  leaving empty `if`/`else` bodies (80+ call sites). It now expands to
  `do {} while (0)`. Surfaced by the new mainline CI build; harmless on
  distro headers, which do not build the module with `-Werror`.

### Known limitations

- **Kernel 7.1 is not yet supported.** The `cfg80211_ops` net_device →
  wireless_dev refactor in 7.1 breaks the station/key callbacks. Kernels up
  to and including 7.0 build cleanly. A version-gated port is tracked as
  follow-up work.

### Verified

- **Clean build against Linux 7.0.12+kali-amd64** (Kali `7.0.12-2kali1`,
  2026-06-18, GCC 15.3.0): `make` exits 0 and `8852au.ko` links with BTF
  (vermagic `7.0.12+kali-amd64 SMP preempt mod_unload`). Only the vendor
  tree's usual `-Wmissing-prototypes` warnings, **zero errors, no new
  patches required.** Compile-verified only — not hardware-tested on this
  kernel (no adapter attached to the build host).

- **Patch 0007 (`netdev_close` mutex + skip-on-remove) is now
  hardware-validated** on a TP-Link Archer TX20U Plus (`2357:013f`)
  running on Linux 6.19.14+kali. Concretely:
    - 10× `ip link up/down` cycle @ 200 ms spacing (the exact pattern
      that previously panicked the kernel without the patch): no
      panic, full 5.3 s, system stable.
    - 30× `ip link up/down` cycle @ 50 ms spacing (4× faster than the
      original trigger): no panic, full 6.9 s, module remained loaded.
    - `rmmod 8852au` while the interface was UP: returned in **198 ms**
      with exit 0; previously the disassoc cmd path would block up to
      2 s and panic under load.
    - `insmod ./8852au.ko` reload: 478 ms, `wlan1` re-created with a
      fresh MAC, NetworkManager auto-reconnected to the WPA2 AP at
      780 Mbit/s, -43 dBm. No kernel taint beyond the expected
      out-of-tree / unsigned-module messages.

## [1.15.0.1+8] — 2026-05-11

First tagged release of this fork. Carries the twelve baseline kernel
6.17+ compatibility patches plus eight post-baseline fixes for runtime
bugs, hardware additions, and the security hardening pass below.

### Security
- **Branch protection on `main`.** Required status checks (all four CI
  jobs), force-push and deletion blocked. Maintainer can still merge
  without explicit review because the project is solo-maintained, but
  every push must pass CI.
- **Dashboard now requires HTTP Basic Auth on every endpoint.** Token
  is generated on first run and persisted to
  `~/.config/rtl8852au/dashboard.token` (mode `0600`). Username is
  ignored, password = token. Bind default changed from `0.0.0.0` to
  `127.0.0.1`; `--host 0.0.0.0` is now an explicit opt-in with a
  printed warning.
- **wpa_supplicant.conf injection fix.** `/api/connect` previously
  interpolated `ssid`/`password` raw into the conf file; a crafted SSID
  could inject extra `network={...}` blocks (rogue-AP redirect) or
  override `ctrl_interface`. SSID and passphrase are now validated
  (1–32 bytes / 8–63 chars) and escaped for the quoted-string parser
  before being written.
- **Host-header whitelist on the dashboard.** Defends against
  DNS-rebinding attacks that target the loopback bind from a remote
  tab.
- **wpa_supplicant error stripped from the JSON response.** The
  passphrase could appear in stderr on failure paths; the dashboard now
  returns a generic `"wpa_supplicant failed to start"` and discards
  stderr.
- **Third-party GitHub Actions SHA-pinned.** `actions/checkout@v5.0.0`,
  `actions/setup-python@v6.0.0` and `actions/upload-artifact@v5.0.0`
  are pinned to their commit SHA with a version comment, so a
  supply-chain compromise of the Actions org cannot inject malicious
  code into our CI. This also moves the CI off Node.js 20 (deprecated).
- **Python dependencies hash-locked.** `dashboard/requirements.txt`
  is generated by `pip-compile --generate-hashes` from a new
  `dashboard/requirements.in`. CI installs runtime deps with
  `pip install --require-hashes`, so transitive dependency tampering
  is detected at install time.
- **Firmware blob checksums.** `CHECKSUMS.sha256` lists the SHA256 of
  every firmware `.xz` shipped in the tree; CI verifies it before each
  build (`sha256sum -c CHECKSUMS.sha256`).

### Added
- `LICENSE` file (GNU GPL-2.0 full text).
- `dashboard/requirements.in` (source) plus `dashboard/requirements.txt`
  (`pip-compile --generate-hashes` output, hash-locked).
- `CHECKSUMS.sha256` — SHA256 of firmware blobs, verified in CI.
- Per-user dashboard auth token at `~/.config/rtl8852au/dashboard.token`
  (generated on first run, mode `0600`, survives restarts).
- `dkms-install.sh` and `dkms-remove.sh` helper scripts (idempotent).
- `tests/run_tests.sh` wrapper around the Python test suite, with category flags.
- `tests/__init__.py` so the test module can be imported by `unittest -m`.
- `patches/` directory containing post-baseline fixes as standalone
  `git format-patch` files, plus `patches/README.md`.
- `.github/workflows/ci.yml` — build matrix (Ubuntu 22.04 + 24.04), DKMS dry-run,
  Python lint + offline tests.
- `.github/ISSUE_TEMPLATE/` — structured forms for bug reports and hardware
  support requests.
- `.github/dependabot.yml` — monthly updates for GitHub Actions and pip.
- `ruff.toml` — conservative Python lint config.
- `CHANGELOG.md`, `CONTRIBUTING.md`, `SECURITY.md`.
- `tools/README.md` — explicit authorised-testing-only disclaimer for the
  RTSP brute-force tool.

### Changed
- **README rewritten** — removed marketing decoration (capsule renders,
  typing-SVG, animated dividers, decorative badges) in favour of a
  sober factual layout. Compatibility table now distinguishes
  maintainer-verified hardware from CI-build-only matrix entries; no
  more "Working" claims for distros the maintainer has not personally
  exercised. Length: 652 → 374 lines.
- README "Supported Devices" table regenerated from
  `os_dep/linux/usb_intf.c` (the previous list contained USB IDs that were
  not in the driver).
- README "Test Suite" section rewritten to reflect the actual
  `tests/test_driver.py` classes and `tests/run_tests.sh` flags.
- README "Patches Applied" section clarifies that the 12 baseline patches
  are integrated; the `patches/` directory holds post-baseline fixes.
- `.gitignore` no longer ignores `patches/` (was matching quilt's pattern).
- Dashboard `--host` default changed from `0.0.0.0` to `127.0.0.1`.
- CI install steps now use `pip install --require-hashes` against the
  locked `dashboard/requirements.txt`; dev tools (ruff, pyflakes) are
  pinned by major version.

### Fixed
- **Build: kernel 6.17 incompatible-pointer-types (`patches/0008`).**
  The cfg80211 MLO refactor (`radio_idx` on `set_wiphy_params`,
  `set_tx_power`, `get_tx_power`; `struct net_device *` on
  `set_monitor_channel`) landed in 6.17, not 6.18. The four
  `LINUX_VERSION_CODE` guards in `os_dep/linux/ioctl_cfg80211.c` were
  lowered from `>= 6.18` to `>= 6.17` so CI builds on the Ubuntu 24.04
  runner (kernel 6.17.0-1010-azure) no longer fail with
  `incompatible pointer type` for `.set_wiphy_params`, `.set_tx_power`,
  `.get_tx_power` and `.set_monitor_channel` in `rtw_cfg80211_ops`.
- **Build: `tests/test_driver.py` and `dashboard/app.py` ruff lint.**
  Six F541 (`f`-prefixed strings without placeholders) and two B007
  (unused loop variable `i`) findings cleared so the `Ruff (lint)` job
  in CI passes.
- **Driver: kernel panic on rapid `ifup`/`ifdown` and `rmmod`-while-associated
  (`patches/0007`).** `netdev_open()` took `hw_init_mutex` but
  `netdev_close()` did not, so a rapid `ip link up/down` cycle could race
  `rtw_hw_iface_init` against an in-flight `rtw_hw_iface_deinit` on the
  same adapter — a use-after-free of HAL state. In addition,
  `rtw_disassoc_cmd(WAIT_ACK)` blocked the close path for up to 2 s ×
  N cmds while `rtw_dev_remove()` was in progress, leaving the cmd path
  alive while NetworkManager raced against partially-torn-down state.
  Fix: `netdev_close()` now takes `hw_init_mutex` symmetrically, returns
  early if the interface is already down, and skips the disassoc / scan
  cmd path (jumps straight to `rtw_hw_iface_deinit`) when
  `dev_is_surprise_removed()` or `processing_dev_remove` is set.
- **Test suite no longer panics the kernel.** `TestModuleReload` and
  `TestStability` previously issued `rmmod` and 10× rapid ifup/ifdown
  (200 ms cycle) against an actively-associated interface. The 200 ms
  cycle is shorter than the time `netdev_close()` needs to drain
  (`rtw_disassoc_cmd(WAIT_ACK)` ≈ 500 ms + `wait_scan_req_empty(200 ms)`),
  causing stacked close-paths to race against incoming open() calls and a
  concurrent NetworkManager reassociation — a hard kernel panic with no
  written traceback was observed on kernel 6.19.14. Fix:
  - Both destructive classes are now opt-in (`--destructive` /
    `RTW_TEST_DESTRUCTIVE=1`) and refuse to start unless wlan is
    disconnected and NetworkManager / wpa_supplicant are stopped.
  - `TestModuleReload` brings the interface down and waits 2 s before
    `rmmod`, letting `netdev_close()` finish cleanly.
  - `TestStability` toggle cadence raised from 200 ms to 1.5 s per
    half-cycle; scan triggers spaced 2 s apart.
  - `tests/run_tests.sh` adds a shell-level pre-flight that exits 2 with
    instructions if the system is unsafe; new `--reload`, `--stability`,
    `--all` flags make the destructive selection explicit.

## [1.15.0.1] — Baseline

Fork inception. Realtek vendor driver `1.15.0.1-2` with the 12 compile-time
patches required to build on Linux kernel 6.18+:

- `cfg80211-wext-removal` — drop deprecated `wireless_ext` references.
- `netif-rx-timestamp` — `netif_rx` → `netif_rx_any_context`.
- `proc-ops-compat` — `file_operations` → `proc_ops` for /proc entries.
- `ndo-get-stats-removal` — switch to `ndo_get_stats64`.
- `timer-setup-macro` — `init_timer` → `timer_setup`.
- `skb-header-api` — update `skb_*_header()` calls for new API.
- `pci-alloc-consistent` — `pci_alloc_consistent` → DMA API.
- `usb-pipe-macros` — stricter type-checked USB pipe macros for 6.18.
- `access-ok-args` — 2-arg `access_ok()` signature.
- `implicit-fallthrough` — add `fallthrough;` annotations.
- `class-create-api` — drop `owner` arg from `class_create()`.
- `cfg80211-ch-switch` — updated `cfg80211_ch_switch_notify` signature.

### Post-baseline fixes (carried in the `patches/` directory and the tree)
- UBSAN array-out-of-bounds + NULL deref in monitor mode.
- `ethtool` reporting `Speed: unknown` — added `get_link_ksettings`.
- Monitor mode hard freeze: SKB use-after-free in RX path.
- Monitor mode kernel panic under load: race condition + double-free.
- Build fix for kernel 6.8.
- USB ID `3625:010f` for TP-Link Archer TX35U Plus (PR #3, contributor: jsiwrk).
