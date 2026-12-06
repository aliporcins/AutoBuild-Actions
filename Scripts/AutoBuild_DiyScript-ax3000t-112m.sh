#!/bin/bash
# AutoBuild DiyScript -- Xiaomi Mi Router AX3000T (112M UBI, NMBM layout)
# Target: immortalwrt/immortalwrt:openwrt-24.10, mediatek/filogic.
# Self-contained: does NOT source AutoBuild_DiyScript.sh / AutoBuild_Function.sh
# (those are the AX6000 NSS tree's scripts; this device is a different tree).
#
# Runs from inside the cloned source tree (openwrt/), AFTER `feeds update`
# and `feeds install -a`, BEFORE the final `make defconfig`. $GITHUB_WORKSPACE
# is the AutoBuild-Actions checkout; .config is already copied in by the
# workflow (config-gated blocks below grep it).
#
# Order:
#   1. Clone the three packages that are NOT in any official feed, at pinned
#      commits (same pins as the verified AX6000 DiyScript):
#      luci-app-openclash (vernesong/OpenClash e553e82), luci-app-autoreboot
#      (f8q8 d211e56), luci-app-ramfree (sbwml 54dc42d).
#   2. Write the new 112m DTS + insert the filogic.mk device definition,
#      with grep verification at every step.
#   3. Verify platform.sh sends the new compatible down the DEFAULT NAND
#      upgrade path (kernel -> kernel volume, rootfs -> rootfs volume),
#      NOT the FIT (fit_do_upgrade) branch.
#   4. Copy the Files-ax3000t-112m/ overlay into the tree files/ and
#      fail-fast on every key file.
#   5. Download the three large binaries at build time (never vendored in
#      git) and verify tarball/.gz SHA256 + extracted size + SHA256 +
#      aarch64 ELF: sing-box-lx 1.14.6-lx.41, mihomo v1.19.34,
#      tailscale 1.104.7 static (v4; the 24.10 feed ships 1.80.3 and its
#      Go is 1.23, while 1.104.x needs Go 1.27, so the daemon cannot be
#      built from source in this tree -- the official static binary is
#      installed over the feed binary via files/, same pattern).
set -eu
set -o pipefail

[ -n "${GITHUB_WORKSPACE:-}" ] || { echo "ERROR: GITHUB_WORKSPACE unset"; exit 1; }
[ -f Makefile ] && [ -d target/linux/mediatek ] || { echo "ERROR: not run from the openwrt tree root (no Makefile / target/linux/mediatek)"; exit 1; }
[ -f .config ] || { echo "ERROR: .config missing (workflow must cp Configs/xiaomi_ax3000t_112m .config first)"; exit 1; }
# base64 input gate (v11.2): the subscription decode path needs `openssl
# base64 -d` (primary) or `base64 -d` (fallback). Do NOT request the
# busybox applet via BUSYBOX_DEFAULT_BASE64 / BUSYBOX_CONFIG_BASE64:
# BUSYBOX_DEFAULT_* symbols are promptless, so Kconfig drops .config
# assignments to them (run 47615088673 proved it: v11.1's
# CONFIG_BUSYBOX_DEFAULT_BASE64=y was dropped by defconfig). The decode
# path is provided by real packages instead; fail here if either is
# missing from the input config.
grep -q "^CONFIG_PACKAGE_openssl-util=y" .config || { echo "ERROR: .config missing CONFIG_PACKAGE_openssl-util=y (subscription base64 decode path dead)"; exit 1; }
grep -q "^CONFIG_PACKAGE_coreutils-base64=y" .config || { echo "ERROR: .config missing CONFIG_PACKAGE_coreutils-base64=y (subscription base64 fallback dead)"; exit 1; }
[ -d "$GITHUB_WORKSPACE/Files-ax3000t-112m" ] || { echo "ERROR: Files-ax3000t-112m/ missing from the repo checkout"; exit 1; }

echo "=== AX3000T-112m DiyScript start ==="

# ---------------------------------------------------------------- 1. packages
# OpenClash UI. Pinned commit e553e82, same as the verified AX6000
# DiyScript. Only the pinned tree is used, so fetch just that commit
# (depth 1 by SHA) with a codeload-tarball fallback.
#
# §1 fix (run 46808998137): the ImmortalWrt luci feed ALSO ships all three
# of these packages (openclash 0.47.156, autoreboot/ramfree 26.315.10333),
# so the old "NOT in any official feed" premise was wrong. `feeds install
# -a` runs BEFORE this script, and the build resolves the FEED copies (log:
# make -C feeds/luci/applications/<pkg> compile), silently ignoring the
# pinned clones in package/. Force every feed copy to BE the pinned clone,
# so whichever path the build picks, the pinned version ships. The second
# `feeds install -a` (workflow, after this script) only re-links symlinks;
# it never restores feed content (feeds update runs before this script).
# $1 = package dir name, $2 = pinned-version fixed string for its Makefile.
overwrite_feed_copy() {
	local pkg="$1" expect="$2" d n=0
	for d in $(find feeds -type d -name "$pkg" 2>/dev/null || true); do
		n=$((n+1))
		rm -rf "$d"
		cp -a "package/$pkg" "$d"
		grep -Fq "$expect" "$d/Makefile" || { echo "ERROR: feed copy of $pkg does not carry pinned version after overwrite"; exit 1; }
	done
	echo "feed overwrite: $pkg ($n feed copie(s) replaced with pinned clone)"
}
rm -rf /tmp/openclash-src /tmp/openclash.tar.gz
git init -q /tmp/openclash-src
git -C /tmp/openclash-src remote add origin https://github.com/vernesong/OpenClash
if git -C /tmp/openclash-src fetch -q --depth 1 origin e553e82e01c697aefbe1555261a503f425e00ccd; then
	git -C /tmp/openclash-src checkout -q FETCH_HEAD
else
	echo "SHA fetch failed, falling back to codeload tarball"
	rm -rf /tmp/openclash-src
	mkdir -p /tmp/openclash-src
	curl -fsSL -o /tmp/openclash.tar.gz https://codeload.github.com/vernesong/OpenClash/tar.gz/e553e82e01c697aefbe1555261a503f425e00ccd
	tar -xzf /tmp/openclash.tar.gz -C /tmp/openclash-src --strip-components=1
fi
cp -a /tmp/openclash-src/luci-app-openclash package/luci-app-openclash
[ -d package/luci-app-openclash ] || { echo "ERROR: luci-app-openclash missing from tree"; exit 1; }
grep -q 'PKG_NAME:=luci-app-openclash' package/luci-app-openclash/Makefile || { echo "ERROR: luci-app-openclash Makefile does not look like OpenClash"; exit 1; }
echo "openclash OK: vernesong/OpenClash e553e82 in package/"
overwrite_feed_copy luci-app-openclash 'PKG_VERSION:=0.48.002'

# RAM-free (sbwml, NOT in any official feed) -- only when selected.
if grep -q "^CONFIG_PACKAGE_luci-app-ramfree=y" .config; then
	git clone https://github.com/sbwml/luci-app-ramfree /tmp/ramfree-src
	git -C /tmp/ramfree-src checkout 54dc42ded2e19f2f191b3ee54ac952f9d4acc8f4
	cp -a /tmp/ramfree-src package/luci-app-ramfree
	[ -d package/luci-app-ramfree ] || { echo "ERROR: luci-app-ramfree missing from tree"; exit 1; }
	echo "ramfree OK: sbwml/luci-app-ramfree 54dc42d in package/"
	overwrite_feed_copy luci-app-ramfree 'PKG_VERSION:=1.0'
fi

# Scheduled reboot (f8q8, NOT in any official feed) -- only when selected.
# f8q8's Makefile is package.mk-based with an explicit install section; it
# installs ./files/root/ directly, so unlike Wenjw28's luci.mk version there
# is NO files/-ignored-by-luci.mk trap and NO restructure is needed.
# Upstream ships enable='1' (05:00 daily reboot); the 2026-11-23 incident was
# a 05:00 reboot on a device whose config had just been lost, so the packaged
# default is sedded to enable='0' -- the package stays, the schedule stays
# off until the user turns it on in LuCI.
if grep -q "^CONFIG_PACKAGE_luci-app-autoreboot=y" .config; then
	git clone https://github.com/f8q8/luci-app-autoreboot /tmp/autoreboot-src
	git -C /tmp/autoreboot-src checkout d211e5681093967015bf87167fd54a09f0727f3e
	cp -a /tmp/autoreboot-src package/luci-app-autoreboot
	[ "$(find package/luci-app-autoreboot/files -type f | wc -l)" -eq 4 ] || { echo "ERROR: autoreboot files/ layout changed (expected exactly 4 files)"; exit 1; }
	for f in root/etc/config/autoreboot root/etc/init.d/autoreboot root/usr/lib/lua/luci/controller/autoreboot.lua root/usr/lib/lua/luci/model/cbi/autoreboot.lua; do
		[ -f "package/luci-app-autoreboot/files/$f" ] || { echo "ERROR: autoreboot file missing: files/$f"; exit 1; }
	done
	chmod 755 package/luci-app-autoreboot/files/root/etc/init.d/autoreboot
	sed -i "s/option enable '1'/option enable '0'/" package/luci-app-autoreboot/files/root/etc/config/autoreboot
	grep -q "option enable '0'" package/luci-app-autoreboot/files/root/etc/config/autoreboot || { echo "ERROR: autoreboot default enable=0 did not apply"; exit 1; }
	if grep -q "option enable '1'" package/luci-app-autoreboot/files/root/etc/config/autoreboot; then echo "ERROR: autoreboot config still contains enable '1'"; exit 1; fi
	# Deps the Lua UI needs on ucode LuCI (f8q8 names NO deps at all).
	sed -i 's|^\tPKGARCH:=all$|\tDEPENDS:=+luci-base +luci-compat\n\tPKGARCH:=all|' package/luci-app-autoreboot/Makefile
	grep -q "DEPENDS:=+luci-base +luci-compat" package/luci-app-autoreboot/Makefile || { echo "ERROR: autoreboot DEPENDS fix did not apply"; exit 1; }
	if grep -q "DEPENDS:=.*+cron" package/luci-app-autoreboot/Makefile; then echo "ERROR: autoreboot Makefile references +cron"; exit 1; fi
	grep -q 'call BuildPackage' package/luci-app-autoreboot/Makefile || { echo "ERROR: autoreboot BuildPackage line missing"; exit 1; }
	sed -i 's/_("Scheduled Reboot")/_("定时重启")/' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/controller/autoreboot.lua
	grep -q '_("定时重启")' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/controller/autoreboot.lua || { echo "ERROR: autoreboot menu name fix did not apply"; exit 1; }
	if grep -q 'Scheduled Reboot' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/controller/autoreboot.lua; then echo "ERROR: autoreboot controller still contains Scheduled Reboot"; exit 1; fi
	sed -i 's|配置定时重启。|定时重启插件|' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua
	grep -q '定时重启插件' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua || { echo "ERROR: autoreboot description fix did not apply"; exit 1; }
	# The feed copy must be the fully patched clone too (Chinese menu +
	# enable=0 + DEPENDS fix), not the feed's English JS-view package.
	overwrite_feed_copy luci-app-autoreboot 'PKG_VERSION=1.0'
	for d in $(find feeds -type d -name luci-app-autoreboot 2>/dev/null || true); do
		grep -Fq '_("定时重启")' "$d/files/root/usr/lib/lua/luci/controller/autoreboot.lua" || { echo "ERROR: feed autoreboot copy $d missing 定时重启 menu"; exit 1; }
		grep -Fq "option enable '0'" "$d/files/root/etc/config/autoreboot" || { echo "ERROR: feed autoreboot copy $d not default enable=0"; exit 1; }
	done
	echo "autoreboot OK: f8q8/luci-app-autoreboot d211e56 in package/, default enable=0"
fi

# TOTP second factor (vendored in this repo, Lua LuCI package).
# Same pattern as the AX6000 DiyScript: the repo's package/ dir is not
# the openwrt tree's package/ dir, so copy it in when selected, or make
# defconfig silently drops CONFIG_PACKAGE_luci-app-totp and the build
# ships without TOTP. The package is Lua (luci.mk + luasrc/), so it
# builds natively on ImmortalWrt 24.10; its LUCI_DEPENDS includes
# +luci-compat, which resolves on 24.10 (proven by luci-app-autoreboot,
# whose DEPENDS the DiyScript patches the same way and built fine in v3).
if grep -q "^CONFIG_PACKAGE_luci-app-totp=y" .config; then
	cp -a "$GITHUB_WORKSPACE/package/luci-app-totp" package/luci-app-totp
	[ -d package/luci-app-totp ] || { echo "ERROR: vendored luci-app-totp missing from tree"; exit 1; }
	grep -q 'PKG_NAME:=luci-app-totp' package/luci-app-totp/Makefile || { echo "ERROR: luci-app-totp Makefile does not look like TOTP"; exit 1; }
	echo "totp OK: vendored luci-app-totp in package/"
fi

# Tailscale minimal panel (handwritten in this repo, Lua LuCI package).
# Same pattern as TOTP above: the repo's package/ dir is not the openwrt
# tree's package/ dir, so copy it in when selected, or defconfig silently
# drops CONFIG_PACKAGE_luci-app-tailscale-simple and the build ships
# without the panel. No luci-app-tailscale* exists in the 24.10 feeds and
# luci-app-tailscale-community is ucode-only, so this minimal panel was
# hand-written 2026-12-03 (user decision): status, start/stop, login link,
# subnet-route display only. Depends on +tailscale (daemon) via LUCI_DEPENDS.
if grep -q "^CONFIG_PACKAGE_luci-app-tailscale-simple=y" .config; then
	cp -a "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple" package/luci-app-tailscale-simple
	[ -d package/luci-app-tailscale-simple ] || { echo "ERROR: vendored luci-app-tailscale-simple missing from tree"; exit 1; }
	grep -q 'PKG_NAME:=luci-app-tailscale-simple' package/luci-app-tailscale-simple/Makefile || { echo "ERROR: luci-app-tailscale-simple Makefile does not look like the panel"; exit 1; }
	echo "tailscale-simple OK: vendored luci-app-tailscale-simple in package/"
fi

# ---------------------------------------------------------------- 2. DTS + filogic.mk
# The stock DTS chain is: mt7981b-xiaomi-mi-router-ax3000t.dts includes
# mt7981b-xiaomi-mi-router-ax3000t.dtsi includes
# mt7981b-xiaomi-mi-router-common.dtsi. The .dtsi files define NO ubi
# partition at all (only BL2/Nvram/Bdata/Factory/FIP/crash/crash_log/KF);
# the stock ubi_kernel/ubi split lives in the stock .dts only. The new DTS
# therefore includes the .dtsi (NOT the stock .dts) and adds the single ubi
# partition -- no /delete-node needed, no conflict possible. Verify that
# premise in the runner before writing anything.
DTSI="target/linux/mediatek/dts/mt7981b-xiaomi-mi-router-ax3000t.dtsi"
[ -f "$DTSI" ] || { echo "ERROR: expected .dtsi missing: $DTSI (ImmortalWrt tree changed?)"; exit 1; }
grep -q 'mt7981b-xiaomi-mi-router-common.dtsi' "$DTSI" || { echo "ERROR: $DTSI does not include the common .dtsi as expected"; exit 1; }
if grep -q "partition@600000" "$DTSI" target/linux/mediatek/dts/mt7981b-xiaomi-mi-router-common.dtsi; then
	echo "ERROR: a partition@600000 already exists in the .dtsi chain -- the single-ubi override would conflict"
	exit 1
fi
echo ".dtsi check OK: $DTSI present, no partition@600000 in the .dtsi chain"

DTS="target/linux/mediatek/dts/mt7981b-xiaomi-mi-router-ax3000t-112m-nmbm.dts"
cat > "$DTS" <<'DTSEOF'
// SPDX-License-Identifier: GPL-2.0-or-later OR MIT
/dts-v1/;
#include "mt7981b-xiaomi-mi-router-ax3000t.dtsi"
/ {
	model = "Xiaomi Mi Router AX3000T (112M UBI with NMBM-Enabled layout)";
	compatible = "xiaomi,mi-router-ax3000t-112m-nmbm", "mediatek,mt7981";
};
&spi_nand {
	mediatek,nmbm;
	mediatek,bmt-max-ratio = <1>;
	mediatek,bmt-max-reserved-blocks = <64>;
};
&partitions {
	partition@600000 {
		label = "ubi";
		reg = <0x600000 0x7000000>;
	};
};
DTSEOF
[ -f "$DTS" ] || { echo "ERROR: new DTS not written: $DTS"; exit 1; }
diff -u "$GITHUB_WORKSPACE/ax3000t-112m/mt7981b-xiaomi-mi-router-ax3000t-112m-nmbm.dts" "$DTS" || { echo "ERROR: written DTS differs from the repo reference copy"; exit 1; }
grep -q 'reg = <0x600000 0x7000000>' "$DTS" || { echo "ERROR: DTS missing single-ubi reg"; exit 1; }
grep -q 'compatible = "xiaomi,mi-router-ax3000t-112m-nmbm"' "$DTS" || { echo "ERROR: DTS missing new compatible"; exit 1; }
echo "DTS OK: $DTS written, matches repo reference, single ubi 0x600000/0x7000000"

# filogic.mk: insert the new device definition right after the stock
# xiaomi_mi-router-ax3000t definition (anchor = its TARGET_DEVICES line,
# which must occur exactly once). Python, not line numbers: the file moves.
# NOTE on `$$$$`: this file's own factory.bin lines all spell it
# `check-size $$$$(IMAGE_SIZE)` (5 occurrences: acelink_ew-7886cax,
# cmcc_a10-stock, ...). The define block is evaluated twice, so four
# dollars in the file become one at build time. The research report's
# `$$` spelling comes from hanwckf's 21.02-era mt7981.mk, which is
# evaluated once -- copying `$$` here would expand IMAGE_SIZE too early
# (empty) and silently drop the 112MB size check. Match the file.
python3 - <<'PYEOF' || { echo "ERROR: filogic.mk device insert failed"; exit 1; }
path = 'target/linux/mediatek/image/filogic.mk'
src = open(path).read()
anchor = 'TARGET_DEVICES += xiaomi_mi-router-ax3000t\n'
assert src.count(anchor) == 1, 'stock TARGET_DEVICES anchor count != 1: %d' % src.count(anchor)
assert 'xiaomi_mi-router-ax3000t-112m-nmbm' not in src, 'new device already present in filogic.mk'
block = '''
define Device/xiaomi_mi-router-ax3000t-112m-nmbm
  DEVICE_VENDOR := Xiaomi
  DEVICE_MODEL := Mi Router AX3000T
  DEVICE_VARIANT := (112M UBI with NMBM-Enabled layout)
  DEVICE_DTS := mt7981b-xiaomi-mi-router-ax3000t-112m-nmbm
  DEVICE_DTS_DIR := ../dts
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  DEVICE_PACKAGES := kmod-mt7981-firmware mt7981-wo-firmware
  IMAGE_SIZE := 114688k
  KERNEL_IN_UBI := 1
  IMAGES += factory.bin
  IMAGE/factory.bin := append-ubi | check-size $$$$(IMAGE_SIZE)
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
endef
TARGET_DEVICES += xiaomi_mi-router-ax3000t-112m-nmbm
'''
src = src.replace(anchor, anchor + block, 1)
open(path, 'w').write(src)
print('filogic.mk insert OK')
PYEOF
grep -q '^define Device/xiaomi_mi-router-ax3000t-112m-nmbm$' target/linux/mediatek/image/filogic.mk || { echo "ERROR: new device define missing from filogic.mk"; exit 1; }
grep -q '^TARGET_DEVICES += xiaomi_mi-router-ax3000t-112m-nmbm$' target/linux/mediatek/image/filogic.mk || { echo "ERROR: new TARGET_DEVICES line missing from filogic.mk"; exit 1; }
grep -q 'DEVICE_DTS := mt7981b-xiaomi-mi-router-ax3000t-112m-nmbm' target/linux/mediatek/image/filogic.mk || { echo "ERROR: new DEVICE_DTS missing from filogic.mk"; exit 1; }
grep -q 'IMAGE_SIZE := 114688k' target/linux/mediatek/image/filogic.mk || { echo "ERROR: IMAGE_SIZE 114688k missing from filogic.mk"; exit 1; }
grep -q 'IMAGE/factory.bin := append-ubi | check-size \$\$\$\$(IMAGE_SIZE)' target/linux/mediatek/image/filogic.mk || { echo "ERROR: factory.bin check-size line missing/wrong escaping in filogic.mk"; exit 1; }
grep -q 'IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata' target/linux/mediatek/image/filogic.mk || { echo "ERROR: sysupgrade.bin recipe missing from filogic.mk"; exit 1; }
echo "filogic.mk OK: device xiaomi_mi-router-ax3000t-112m-nmbm defined, IMAGE_SIZE 114688k, factory.bin + sysupgrade.bin"

# ---------------------------------------------------------------- 3. platform.sh
# The new compatible must NOT be routed to the FIT branch (fit_do_upgrade,
# used by xiaomi,mi-router-ax3000t-ubootmod) nor to the stock split-UBI
# branch (CI_KERN_UBIPART=ubi_kernel). With neither match it falls through
# to the default `*) nand_do_upgrade` case: kernel -> kernel UBI volume,
# rootfs -> rootfs UBI volume. That is the whole point of the 112m layout.
PLATFORM_SH="target/linux/mediatek/filogic/base-files/lib/upgrade/platform.sh"
if [ ! -f "$PLATFORM_SH" ]; then
	PLATFORM_SH=$(find target/linux/mediatek/filogic -path '*lib/upgrade/platform.sh' -type f | head -n1)
fi
[ -n "$PLATFORM_SH" ] && [ -f "$PLATFORM_SH" ] || { echo "ERROR: filogic platform.sh not found under target/linux/mediatek/filogic"; exit 1; }
echo "platform.sh located: $PLATFORM_SH"
grep -q 'fit_do_upgrade' "$PLATFORM_SH" || { echo "ERROR: platform.sh has no fit_do_upgrade (wrong file?)"; exit 1; }
if grep -q 'xiaomi,mi-router-ax3000t-112m-nmbm' "$PLATFORM_SH"; then
	echo "ERROR: new compatible already appears in platform.sh -- would need a routing decision, not a silent default"
	exit 1
fi
grep -q 'xiaomi,mi-router-ax3000t-ubootmod' "$PLATFORM_SH" || { echo "ERROR: platform.sh missing the known ubootmod entry (wrong file?)"; exit 1; }
grep -q 'nand_do_upgrade' "$PLATFORM_SH" || { echo "ERROR: platform.sh has no nand_do_upgrade default"; exit 1; }
echo "platform.sh OK: new compatible matches no special branch, falls to default nand_do_upgrade (kernel/rootfs volumes)"

# ---------------------------------------------------------------- 4. files overlay
# The git Contents API cannot carry symlinks or exec bits, so the overlay is
# copied plain and modes + the rc.d symlink are (re-)applied here, exactly
# like the AX6000 DiyScript does for its own overlay.
mkdir -p files/etc/openclash/config files/etc/openclash/core files/etc/rc.d
cp -a "$GITHUB_WORKSPACE/Files-ax3000t-112m/." files/
ln -sf ../init.d/sing-box files/etc/rc.d/S99sing-box
chmod 755 files/etc/init.d/sing-box files/etc/uci-defaults/99-ax3000t-addr files/etc/uci-defaults/99-dns-fallback files/etc/uci-defaults/99-warp-handshake-route files/etc/uci-defaults/zz-fix-openclash-keepd files/etc/uci-defaults/zz-openclash-tmpcore files/etc/uci-defaults/99-roaming files/etc/uci-defaults/99-wifi-no-kick files/etc/uci-defaults/99-defaults-off files/etc/uci-defaults/99-tailscale-last-state files/root/led-day.sh files/root/led-night.sh files/usr/bin/proxy-switch
[ -L files/etc/rc.d/S99sing-box ] || { echo "ERROR: S99sing-box is not a symlink in tree files/"; exit 1; }
[ "$(readlink files/etc/rc.d/S99sing-box)" = "../init.d/sing-box" ] || { echo "ERROR: S99sing-box symlink target wrong"; exit 1; }
[ -x files/etc/init.d/sing-box ] || { echo "ERROR: sing-box init not executable in tree files/"; exit 1; }
[ -x files/etc/sing-box/sb-drift-watch.lua ] || { echo "ERROR: drift-watch not executable in tree files/"; exit 1; }
for f in usr/lib/lua/luci/controller/sing-box.lua usr/lib/lua/luci/view/sing-box/sing-box.htm etc/sing-box/config.json etc/sing-box/geoip-cn.srs etc/sing-box/geosite-cn.srs etc/sing-box/geosite-nocn.srs etc/sing-box/sub-refresh-cron.lua etc/sing-box/sb-drift-watch.lua etc/config/sing-box etc/config/openclash etc/config/autoreboot etc/crontabs/root etc/sysupgrade.conf etc/board.d/03_ax3000t_defaults etc/uci-defaults/99-ax3000t-addr etc/uci-defaults/99-dns-fallback etc/uci-defaults/99-warp-handshake-route etc/uci-defaults/zz-fix-openclash-keepd etc/uci-defaults/zz-openclash-tmpcore etc/uci-defaults/99-roaming etc/uci-defaults/99-wifi-no-kick etc/uci-defaults/99-defaults-off etc/uci-defaults/99-tailscale-last-state etc/config/usteer lib/upgrade/keep.d/luci-app-openclash lib/upgrade/keep.d/sing-box usr/share/luci/menu.d/luci-mod-system.json root/led-day.sh root/led-night.sh usr/bin/proxy-switch etc/openclash/GeoSite.dat etc/openclash/Country.mmdb etc/openclash/china_ip_route.ipset etc/openclash/china_ip6_route.ipset; do
	[ -f "files/$f" ] || { echo "ERROR: overlay missing from tree files/: $f"; exit 1; }
done
for f in etc/sing-box/geoip-cn.srs etc/sing-box/geosite-cn.srs etc/sing-box/geosite-nocn.srs etc/openclash/GeoSite.dat etc/openclash/Country.mmdb; do
	[ -s "files/$f" ] || { echo "ERROR: overlay file empty: $f"; exit 1; }
done
grep -q "192.168.3.1" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing LAN 192.168.3.1"; exit 1; }
grep -q "192.168.3.1" files/etc/board.d/03_ax3000t_defaults || { echo "ERROR: board.d defaults missing LAN 192.168.3.1"; exit 1; }
# Tailscale last state (2026-12-05): sysupgrade.conf must list the
# tailscale config (carries settings.enabled), and the first-boot
# applier must be present + executable + contain the restore logic.
grep -q "^/etc/config/tailscale$" files/etc/sysupgrade.conf || { echo "ERROR: sysupgrade.conf missing /etc/config/tailscale"; exit 1; }
[ -x files/etc/uci-defaults/99-tailscale-last-state ] || { echo "ERROR: 99-tailscale-last-state not executable in tree files/"; exit 1; }
sh -n files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state fails shell syntax check"; exit 1; }
grep -q "settings.enabled" files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state missing settings.enabled read"; exit 1; }
grep -q "/etc/init.d/tailscale disable" files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state missing disable path"; exit 1; }
# 04:00 sub-refresh cron removed by default (2026-12-02: no subscriptions on
# this box to refresh). The .lua helper stays in the image for manual refresh.
! grep -Fq "0 4 * * * lua /etc/sing-box/sub-refresh-cron.lua" files/etc/crontabs/root || { echo "ERROR: crontab must not contain 04:00 sub-refresh line (removed 2026-12-02)"; exit 1; }
# Drift watch (2026-12-05, v6): hourly drift check must be in crontab.
# New gate: warning-only on first run (v6); promote to blocking in v7
# after one successful build proves the check works.
grep -Fq "17 * * * * lua /etc/sing-box/sb-drift-watch.lua" files/etc/crontabs/root || echo "WARNING: crontab missing drift-watch line (17 * * * * sb-drift-watch.lua)"
# OpenClash direct-ROM (2026-12-07): small_flash_memory=0 + first-boot
# hook repoints any stale /tmp symlinks at /rom. The 57MB core + 10MB
# GeoSite.dat + Country.mmdb + ipsets live in /rom (squashfs) and are
# read in place -- no 65MB copy to /tmp on every boot, no "Can't find
# MMDB" after reboot (live-proven 2026-12-07 00:18). Trade-off: manual
# core updates via the panel can't fit the 17.9MB overlay any more;
# the core is pinned in firmware (mihomo v1.19.34, §5).
grep -q "option small_flash_memory '0'" files/etc/config/openclash || echo "WARNING: openclash config missing small_flash_memory '0'"
grep -q "small_flash_memory" files/etc/uci-defaults/zz-openclash-tmpcore || echo "WARNING: zz-openclash-tmpcore missing small_flash_memory uci set"
grep -q "OpenClash direct-ROM" files/etc/uci-defaults/zz-openclash-tmpcore || echo "WARNING: zz-openclash-tmpcore missing direct-ROM marker"
python3 -c "import json; json.load(open('files/etc/sing-box/config.json'))" || { echo "ERROR: sing-box starter config is not valid JSON"; exit 1; }
# Direct-ROM gates (blocking): the hook must not contain a real copy
# command from /rom to /tmp, and must not carry the old tmpcopy marker.
# (The hook's cleanup seds mention /tmp/etc/openclash with escaped
# slashes, so they do not trip the unescaped pattern below.)
grep -q "cp -f /rom/etc/openclash" files/etc/uci-defaults/zz-openclash-tmpcore && { echo "ERROR: zz-openclash-tmpcore must not copy /rom files to /tmp (direct-ROM design)"; exit 1; }
grep -q "small-flash core+data in tmp" files/etc/uci-defaults/zz-openclash-tmpcore && { echo "ERROR: zz-openclash-tmpcore still carries the old tmpcopy hook marker"; exit 1; }
# Roaming (2026-12-02): 802.11r/k/v script + usteer config must be in the
# image, and the factory WiFi must use one shared SSID 'AX3000T' on both
# bands (802.11r + usteer require the same SSID on every radio).
grep -q "ieee80211r" files/etc/uci-defaults/99-roaming || { echo "ERROR: 99-roaming missing ieee80211r"; exit 1; }
sh -n files/etc/uci-defaults/99-roaming || { echo "ERROR: 99-roaming fails shell syntax check"; exit 1; }
sh -n files/etc/uci-defaults/zz-fix-openclash-keepd || { echo "ERROR: zz-fix-openclash-keepd fails shell syntax check"; exit 1; }
sh -n files/etc/uci-defaults/zz-openclash-tmpcore || { echo "ERROR: zz-openclash-tmpcore fails shell syntax check"; exit 1; }
# No-kick (2026-12-02): 10-year max_inactivity + disassoc_low_ack=0.
# NEVER max_inactivity=0 (0-second timeout = instant kick, 2026-12-02 AX6000 outage).
grep -q "max_inactivity=315360000" files/etc/uci-defaults/99-wifi-no-kick || { echo "ERROR: 99-wifi-no-kick missing max_inactivity=315360000"; exit 1; }
grep -q "disassoc_low_ack=0" files/etc/uci-defaults/99-wifi-no-kick || { echo "ERROR: 99-wifi-no-kick missing disassoc_low_ack=0"; exit 1; }
! grep -q "max_inactivity=0" files/etc/uci-defaults/99-wifi-no-kick || { echo "ERROR: 99-wifi-no-kick must never set max_inactivity=0 (instant kick)"; exit 1; }
sh -n files/etc/uci-defaults/99-wifi-no-kick || { echo "ERROR: 99-wifi-no-kick fails shell syntax check"; exit 1; }
# AI button + apro green badge (2026-12-02): live controller/view sync.
grep -q "route-ai" files/usr/lib/lua/luci/controller/sing-box.lua || { echo "ERROR: sing-box controller missing route-ai (AI button sync)"; exit 1; }
grep -q "ai_ensure_selector" files/usr/lib/lua/luci/controller/sing-box.lua || { echo "ERROR: sing-box controller missing ai_ensure_selector"; exit 1; }
grep -q "sbSetAI" files/usr/lib/lua/luci/view/sing-box/sing-box.htm || { echo "ERROR: sing-box view missing sbSetAI (AI button)"; exit 1; }
grep -q "66bb6a" files/usr/lib/lua/luci/view/sing-box/sing-box.htm || { echo "ERROR: sing-box view missing apro green badge 66bb6a"; exit 1; }
# Defaults-off (2026-12-02): openclash autostart OFF.
# + odhcpd (2026-12-04): AP-mode trim, 256MB box memory-critical.
# v11.4-clash: miniupnpd/etherwake/nlbwmon were removed from the image,
# so they are no longer listed in 99-defaults-off either.
grep -q "openclash" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off missing openclash"; exit 1; }
grep -q "for svc in .*odhcpd" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off for-loop missing odhcpd"; exit 1; }
! grep -q "^for svc in .*\(miniupnpd\|etherwake\|nlbwmon\)" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off for-loop must not list removed services (miniupnpd/etherwake/nlbwmon)"; exit 1; }
sh -n files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off fails shell syntax check"; exit 1; }
# sing-box enabled gate (2026-12-02 R1 rework): the init must keep it,
# otherwise enabled=0 no longer blocks autostart (AX6000 verify FAIL section 0).
grep -q 'config_get_bool enabled "main" "enabled" "0"' files/etc/init.d/sing-box || { echo "ERROR: sing-box init missing enabled gate"; exit 1; }
grep -Fq "list ssid_list 'AX3000T'" files/etc/config/usteer || { echo "ERROR: usteer config missing ssid_list AX3000T"; exit 1; }
grep -q "option enabled '1'" files/etc/config/usteer || { echo "ERROR: usteer config missing enabled=1"; exit 1; }
grep -q "ssid='AX3000T'" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing shared SSID AX3000T"; exit 1; }
! grep -q "ssid='2.4G'\|ssid='5G'" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr still has per-band SSID"; exit 1; }
grep -q "ntp.tencent.com" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing NTP ntp.tencent.com"; exit 1; }
grep -q "ntp1.aliyun.com" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing NTP ntp1.aliyun.com"; exit 1; }
grep -q "ntp.ntsc.ac.cn" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing NTP ntp.ntsc.ac.cn"; exit 1; }
# Repo config must stay keyless: no subscriptions / credentials in git.
! grep -qi "subscription\|vless\|vmess\|trojan\|uuid\|password\|token\|private_key" files/etc/sing-box/config.json || { echo "ERROR: sing-box starter config in git contains credentials (must never enter the repo)"; exit 1; }
echo "overlay OK: Files-ax3000t-112m/ in tree files/, key files present, LAN 192.168.3.1, starter config valid + keyless"

# ---------------------------------------------------------------- 5. big binaries
# sing-box-lx 1.14.6-lx.41 arm64 (Leadaxe/sing-box-lx fork; the MASQUE
# outbound exists only in this fork). NOT vendored in git: fetched here at
# build time, hash-verified twice (tarball SHA256, then binary size + SHA256).
mkdir -p files/usr/bin
SINGBOX_URL="https://github.com/Leadaxe/sing-box-lx/releases/download/v1.14.6-lx.41/sing-box-1.14.6-lx.41-linux-arm64.tar.gz"
SINGBOX_TGZ_SHA256="ad15e7eb731e6a391ac62ae5df6db2f63944aa77cc3057a162a7e731f2b6e3e5"
curl -fsSL -o sing-box-1.14.6-lx.41-linux-arm64.tar.gz "$SINGBOX_URL" || { echo "ERROR: sing-box download failed"; exit 1; }
echo "$SINGBOX_TGZ_SHA256  sing-box-1.14.6-lx.41-linux-arm64.tar.gz" | sha256sum -c - || { echo "ERROR: sing-box .tar.gz SHA256 mismatch"; exit 1; }
tar xzf sing-box-1.14.6-lx.41-linux-arm64.tar.gz sing-box-1.14.6-lx.41-linux-arm64/sing-box || { echo "ERROR: sing-box tar extract failed"; exit 1; }
mv sing-box-1.14.6-lx.41-linux-arm64/sing-box files/usr/bin/sing-box || { echo "ERROR: sing-box move to tree files/ failed"; exit 1; }
rm -rf sing-box-1.14.6-lx.41-linux-arm64 sing-box-1.14.6-lx.41-linux-arm64.tar.gz
chmod 755 files/usr/bin/sing-box
[ -x files/usr/bin/sing-box ] || { echo "ERROR: sing-box binary not executable in tree files/"; exit 1; }
[ "$(stat -c%s files/usr/bin/sing-box)" -eq 77556296 ] || { echo "ERROR: sing-box binary size changed (expected 77556296)"; exit 1; }
echo "bd5d5c72feaabcc0db71a51b9509ceea97590d87296c4a7ea3b9d0ceca330c7e  files/usr/bin/sing-box" | sha256sum -c - || { echo "ERROR: sing-box binary SHA256 mismatch"; exit 1; }
if command -v file >/dev/null 2>&1; then
	file files/usr/bin/sing-box | grep -q "ARM aarch64" || { echo "ERROR: sing-box is not ARM aarch64 ELF"; exit 1; }
fi
echo "sing-box OK: lx.41 binary 77556296 B, aarch64, SHA256 verified"

# OpenClash Meta core (mihomo v1.19.34 stable, linux-arm64). Same pattern:
# fetched here, .gz SHA256 verified, then binary size + SHA256 + ELF arch.
# v1.19.34 (2026-11-27) replaces the Prerelease-Alpha 8800161 pin
# (2026-12-07 user decision: latest stable). Stable releases are kept,
# so this pin does not 404 when a newer alpha lands. .gz SHA256 +
# binary size/SHA256 verified locally 2026-12-07 from the GitHub asset
# before pinning (binary also contains the "v1.19.34" version string).
mkdir -p files/etc/openclash/core
MIHOMO_URL="https://github.com/MetaCubeX/mihomo/releases/download/v1.19.34/mihomo-linux-arm64-v1.19.34.gz"
MIHOMO_GZ_SHA256="daaf78a6240a282cdfd75bcbf98fe321f6bd52765cc29e79f344191198f0b50f"
curl -fsSL -o mihomo-linux-arm64-v1.19.34.gz "$MIHOMO_URL" || { echo "ERROR: mihomo download failed"; exit 1; }
echo "$MIHOMO_GZ_SHA256  mihomo-linux-arm64-v1.19.34.gz" | sha256sum -c - || { echo "ERROR: mihomo .gz SHA256 mismatch"; exit 1; }
gzip -dc mihomo-linux-arm64-v1.19.34.gz > files/etc/openclash/core/clash_meta || { echo "ERROR: mihomo gunzip failed"; exit 1; }
chmod 755 files/etc/openclash/core/clash_meta
rm -f mihomo-linux-arm64-v1.19.34.gz
[ -f files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta missing from tree files/"; exit 1; }
[ -x files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta not executable in tree files/"; exit 1; }
[ "$(wc -c < files/etc/openclash/core/clash_meta)" -eq 57344126 ] || { echo "ERROR: clash_meta size changed (expected 57344126)"; exit 1; }
echo "022da41e03ce70641a2f50c485b4f69ade8f1c7aeeece2cf1ec45c614a029441  files/etc/openclash/core/clash_meta" | sha256sum -c - || { echo "ERROR: clash_meta SHA256 mismatch"; exit 1; }
file files/etc/openclash/core/clash_meta | grep -q "ARM aarch64" || { echo "ERROR: clash_meta is not ARM aarch64 ELF"; exit 1; }
file files/etc/openclash/core/clash_meta | grep -q "ELF 64-bit" || { echo "ERROR: clash_meta is not 64-bit ELF"; exit 1; }
echo "clash_meta OK: mihomo v1.19.34, 57344126 B, aarch64 ELF, SHA256 verified"

# Tailscale 1.104.7 arm64 static binaries (pkgs.tailscale.com, v4).
# The 24.10 feed ships tailscale 1.80.3 and its Go is 1.23, while
# 1.104.x needs Go 1.27 (go.mod: go 1.27.4), so the daemon cannot be
# built from source in this tree. Same pattern as mihomo:
# fetch the official static tarball, verify SHA256, install tailscaled
# over the feed binary via files/ (the files/ overlay wins over the
# package file at image build time). The feed package still provides
# /etc/init.d/tailscale + /etc/config/tailscale.
# v11: install the REAL tailscale CLI binary too (files/usr/sbin/tailscale,
# overwriting the feed symlink). The feed builds tailscaled with
# ts_include_cli, so its tailscale->tailscaled symlink works as a CLI;
# the official static tailscaled does NOT do argv[0] CLI dispatch
# (verified 2026-12-05/06: `tailscale version` fails with
# "tailscaled does not take non-flag arguments"), so a symlink here
# leaves the panel calling a dead CLI. The real CLI (31,913,193 B)
# must sit at /usr/sbin/tailscale: PATH has /usr/sbin first, so a
# leftover symlink there would shadow a /usr/bin copy.
mkdir -p files/usr/sbin
TS_URL="https://pkgs.tailscale.com/stable/tailscale_1.104.7_arm64.tgz"
TS_TGZ_SHA256="d6bed2720310b328b861f943d7b4016c5358a9bad60575eb51e8143b79068484"
curl -fsSL -o tailscale_1.104.7_arm64.tgz "$TS_URL" || { echo "ERROR: tailscale download failed"; exit 1; }
echo "$TS_TGZ_SHA256  tailscale_1.104.7_arm64.tgz" | sha256sum -c - || { echo "ERROR: tailscale .tgz SHA256 mismatch"; exit 1; }
tar xzf tailscale_1.104.7_arm64.tgz tailscale_1.104.7_arm64/tailscaled tailscale_1.104.7_arm64/tailscale || { echo "ERROR: tailscale tar extract failed"; exit 1; }
mv tailscale_1.104.7_arm64/tailscaled files/usr/sbin/tailscaled || { echo "ERROR: tailscaled move to tree files/ failed"; exit 1; }
mv tailscale_1.104.7_arm64/tailscale files/usr/sbin/tailscale || { echo "ERROR: tailscale CLI move to tree files/ failed"; exit 1; }
rm -rf tailscale_1.104.7_arm64 tailscale_1.104.7_arm64.tgz
chmod 755 files/usr/sbin/tailscaled files/usr/sbin/tailscale
[ -x files/usr/sbin/tailscaled ] || { echo "ERROR: tailscaled not executable in tree files/"; exit 1; }
[ -x files/usr/sbin/tailscale ] || { echo "ERROR: tailscale CLI not executable in tree files/"; exit 1; }
[ ! -L files/usr/sbin/tailscale ] || { echo "ERROR: tailscale must be the real CLI binary, not a symlink"; exit 1; }
[ "$(stat -c%s files/usr/sbin/tailscaled)" -eq 40986698 ] || { echo "ERROR: tailscaled size changed (expected 40986698)"; exit 1; }
echo "bd34e19b71fdbb11a6e603ac69af5e4d360ea983d0d9f93ff0a7210afff52ad5  files/usr/sbin/tailscaled" | sha256sum -c - || { echo "ERROR: tailscaled SHA256 mismatch"; exit 1; }
grep -aq "1.104.7" files/usr/sbin/tailscaled || { echo "ERROR: tailscaled version string mismatch (expected 1.104.7)"; exit 1; }
[ "$(stat -c%s files/usr/sbin/tailscale)" -eq 31913193 ] || { echo "ERROR: tailscale CLI size changed (expected 31913193)"; exit 1; }
echo "362426a7417d85879cb76ae767375b1e839996cc63d5d2ebccd5b8bfdc736ec8  files/usr/sbin/tailscale" | sha256sum -c - || { echo "ERROR: tailscale CLI SHA256 mismatch"; exit 1; }
grep -aq "1.104.7" files/usr/sbin/tailscale || { echo "ERROR: tailscale CLI version string mismatch (expected 1.104.7)"; exit 1; }
if command -v file >/dev/null 2>&1; then
	file files/usr/sbin/tailscaled | grep -q "ARM aarch64" || { echo "ERROR: tailscaled is not ARM aarch64 ELF"; exit 1; }
fi
echo "tailscaled OK: 1.104.7 static binary 40986698 B, aarch64, SHA256 verified"
if command -v file >/dev/null 2>&1; then
	file files/usr/sbin/tailscale | grep -q "ARM aarch64" || { echo "ERROR: tailscale CLI is not ARM aarch64 ELF"; exit 1; }
fi
echo "tailscale CLI OK: 1.104.7 static binary 31913193 B, aarch64, SHA256 verified"

# ---------------------------------------------------------------- 6. hostapd patch
# BSS Max Idle Period floor (2026-12-03): hostapd adopts the
# client-advertised BSS Max Idle Period and lets it override the
# AP-wide ap_max_inactivity, so clients advertising a short period
# (~270 units = ~277 s) are deauthenticated ~281 s after association
# even with ap_max_inactivity=315360000 in the running config
# (OpenWrt issue #25416, hostap list 2026-09-26). The patch floors the
# adopted value at ap_max_inactivity in ap_handle_timer() and
# ap_sta_alloc() (src/ap/sta_info.c), so the client value can only
# extend the timeout, never shorten it.
# skip_inactivity_poll=1 does NOT fix this (it only skips the nullfunc
# poll grace step; the timer still fires at the adopted value, and the
# station is disconnected directly with even less chance to recover).
# The patch was verified against hostapd 5ace39b0 (2024-09-15, the
# version pinned by immortalwrt-24.10): generated from that exact source
# and dry-run verified to apply cleanly with -p1. Fail fast if the
# source moves, so a silent hostapd bump never ships an unpatched or
# broken build.
HOSTAPD_MK="package/network/services/hostapd/Makefile"
[ -f "$HOSTAPD_MK" ] || { echo "ERROR: hostapd Makefile missing: $HOSTAPD_MK"; exit 1; }
grep -q "PKG_SOURCE_VERSION:=5ace39b0a4cdbe18ddbc4e18f80ee3876233c20b" "$HOSTAPD_MK" || { echo "ERROR: hostapd source version moved (expected 5ace39b0 2024-09-15); the inactivity-floor patch must be re-verified against the new source"; exit 1; }
HOSTAPD_PATCH_DIR="package/network/services/hostapd/patches"
[ -d "$HOSTAPD_PATCH_DIR" ] || { echo "ERROR: hostapd patches dir missing: $HOSTAPD_PATCH_DIR"; exit 1; }
cp "$GITHUB_WORKSPACE/Patches-ax3000t-112m/310-ap-never-disconnect-sooner-than-ap_max_inactivity.patch" "$HOSTAPD_PATCH_DIR/" || { echo "ERROR: hostapd floor patch copy failed"; exit 1; }
[ -s "$HOSTAPD_PATCH_DIR/310-ap-never-disconnect-sooner-than-ap_max_inactivity.patch" ] || { echo "ERROR: hostapd floor patch missing/empty after copy"; exit 1; }
grep -q "Never disconnect a station sooner than the AP-wide" "$HOSTAPD_PATCH_DIR/310-ap-never-disconnect-sooner-than-ap_max_inactivity.patch" || { echo "ERROR: hostapd floor patch content wrong"; exit 1; }
grep -q "adopted < max_inactivity" "$HOSTAPD_PATCH_DIR/310-ap-never-disconnect-sooner-than-ap_max_inactivity.patch" || { echo "ERROR: hostapd floor patch missing floor logic"; exit 1; }
echo "hostapd OK: inactivity-floor patch 310 in $HOSTAPD_PATCH_DIR (source 5ace39b0 verified)"

echo "=== AX3000T-112m DiyScript done: DTS + filogic.mk + platform.sh + overlay + 2 binaries + hostapd floor patch all verified ==="
