#!/bin/bash
# AutoBuild DiyScript -- Xiaomi Mi Router AX3000T (112M UBI, NMBM layout)
# CLEAN BUILD v12.3-clean (2026-12-10). Based on v12.2-clean (branch
# build/ax3000t-112m-20261209-v12.2-clean, commit b98c409, run
# 48389353895 verified PASS), plus three user-requested changes:
#   (a) Tailscale LuCI panel (luci-app-tailscale-community v4.5.2),
#   (b) default LAN 192.168.3.1, (c) default hostname AX3000T.
#
# Built from pristine ImmortalWrt 24.10 source. NOT based on v12.1: no
# reused Files overlay, no custom uci-defaults, no rc.local hooks, no
# /tmp symlink scheme, no vendored packages, no content patches except
# the user-requested fixes below (OpenClash guide auto-open; first-boot
# defaults in config_generate).
#
# What this script does (and nothing else):
#   1. Clone official OpenClash v0.48.002 (vernesong/OpenClash release
#      tag, unmodified) into package/, overwrite the luci feed's older
#      0.47.156 copy, and apply the user-requested status.js fix
#      (autoOpenGuide() returns immediately -- no auto guide popup).
#      Tailscale daemon comes from the official packages feed (1.80.3);
#      its LuCI panel (luci-app-tailscale-community v4.5.2, see 1c)
#      is vendored into package/ the same way, because no official
#      24.10 feed ships any Tailscale LuCI panel.
#   1c. Vendor the Tailscale LuCI panel (luci-app-tailscale-community
#      v4.5.2, Tokisaki-Galaxy, pinned tag + commit SHA) into package/.
#   1d. Patch first-boot defaults in config_generate (LAN 192.168.3.1,
#      hostname AX3000T) -- a build-time source patch, NOT a runtime
#      hook: nothing runs at boot, the generated defaults simply are
#      these values from the first boot on.
#   2. Write the 112m-nmbm DTS + insert the filogic.mk device definition.
#      Upstream ImmortalWrt 24.10 has no 112m-nmbm profile; without this
#      there is no target to build. DEVICE_PACKAGES is clean (firmware
#      only, no -pkg exclusions -- standard LuCI ships as-is).
#   3. Verify platform.sh routes the new compatible to the default
#      nand_do_upgrade path (read-only checks, no modification).
#   4. Copy the minimal Files-ax3000t-112m/ overlay (exactly 3 Geo
#      database files, all real files in /rom) into the tree files/,
#      download the mihomo core (clash_meta v1.19.34) at build time
#      from the ax3000t-112m-clean-assets release (too large to vendor
#      in git via the API), and verify size + SHA256 + exec bit for
#      all 4, and verify there are NO symlinks, NO uci-defaults,
#      NO rc.local, NO init scripts anywhere in the overlay
#      (no hooks, no /tmp).
#   5. Reverse gates: none of the removed packages may be selected.
#
# Runs from inside the cloned source tree (openwrt/), AFTER `feeds update`
# and `feeds install -a`, BEFORE the final `make defconfig`. $GITHUB_WORKSPACE
# is the AutoBuild-Actions checkout; .config is already copied in by the
# workflow (config-gated blocks below grep it).
set -eu
set -o pipefail

[ -n "${GITHUB_WORKSPACE:-}" ] || { echo "ERROR: GITHUB_WORKSPACE unset"; exit 1; }
[ -f Makefile ] && [ -d target/linux/mediatek ] || { echo "ERROR: not run from the openwrt tree root (no Makefile / target/linux/mediatek)"; exit 1; }
[ -f .config ] || { echo "ERROR: .config missing (workflow must cp Configs/xiaomi_ax3000t_112m .config first)"; exit 1; }
# base64 input gate: the subscription decode path needs `openssl base64 -d`
# (primary) or `base64 -d` (fallback). BUSYBOX_DEFAULT_* symbols are
# promptless, so Kconfig drops .config assignments to them -- the decode
# path is provided by real packages instead; fail here if either is
# missing from the input config.
grep -q "^CONFIG_PACKAGE_openssl-util=y" .config || { echo "ERROR: .config missing CONFIG_PACKAGE_openssl-util=y (subscription base64 decode path dead)"; exit 1; }
grep -q "^CONFIG_PACKAGE_coreutils-base64=y" .config || { echo "ERROR: .config missing CONFIG_PACKAGE_coreutils-base64=y (subscription base64 fallback dead)"; exit 1; }
grep -q "^CONFIG_TARGET_mediatek_filogic_DEVICE_xiaomi_mi-router-ax3000t-112m-nmbm=y" .config || { echo "ERROR: .config missing 112m-nmbm target device symbol"; exit 1; }
[ -d "$GITHUB_WORKSPACE/Files-ax3000t-112m" ] || { echo "ERROR: Files-ax3000t-112m/ missing from the repo checkout"; exit 1; }

echo "=== AX3000T-112m clean DiyScript start (v12.3-clean) ==="

# ---------------------------------------------------------------- 1. OpenClash (official upstream v0.48.002)
# The ImmortalWrt luci feed ships luci-app-openclash 0.47.156; the
# official upstream release is 0.48.002 (the version with the guide
# auto-open that the user asked to disable). Clone the release TAG
# (stable -- tags never move) with a codeload-tarball fallback, then
# force every feed copy to BE the upstream tree, so whichever path the
# build picks, 0.48.002 ships.
overwrite_feed_copy() {
	local pkg="$1" expect="$2" d n=0
	for d in $(find feeds -type d -name "$pkg" 2>/dev/null || true); do
		n=$((n+1))
		rm -rf "$d"
		cp -a "package/$pkg" "$d"
		grep -Fq "$expect" "$d/Makefile" || { echo "ERROR: feed copy of $pkg does not carry expected version after overwrite"; exit 1; }
	done
	echo "feed overwrite: $pkg ($n feed copie(s) replaced with upstream tree)"
}
rm -rf /tmp/openclash-src /tmp/openclash.tar.gz
git init -q /tmp/openclash-src
git -C /tmp/openclash-src remote add origin https://github.com/vernesong/OpenClash
if git -C /tmp/openclash-src fetch -q --depth 1 origin tag v0.48.002; then
	git -C /tmp/openclash-src checkout -q FETCH_HEAD
else
	echo "tag fetch failed, falling back to codeload tarball"
	rm -rf /tmp/openclash-src
	mkdir -p /tmp/openclash-src
	curl -fsSL -o /tmp/openclash.tar.gz https://codeload.github.com/vernesong/OpenClash/tar.gz/v0.48.002
	tar -xzf /tmp/openclash.tar.gz -C /tmp/openclash-src --strip-components=1
fi
cp -a /tmp/openclash-src/luci-app-openclash package/luci-app-openclash
[ -d package/luci-app-openclash ] || { echo "ERROR: luci-app-openclash missing from tree"; exit 1; }
grep -q 'PKG_NAME:=luci-app-openclash' package/luci-app-openclash/Makefile || { echo "ERROR: luci-app-openclash Makefile does not look like OpenClash"; exit 1; }
grep -q 'PKG_VERSION:=0.48.002' package/luci-app-openclash/Makefile || { echo "ERROR: luci-app-openclash is not 0.48.002 (upstream moved?)"; exit 1; }
echo "openclash OK: vernesong/OpenClash v0.48.002 (official release tag, unmodified)"

# ---------------------------------------------------------------- 1b. OpenClash guide auto-open fix (user-requested)
# v12.1 issue: every visit to the OpenClash UI auto-opened the "check
# updates" guide (stuck at step 2/6). The user fixed it live on the
# router by inserting `return;` at the start of autoOpenGuide() in
# status.js. Bake exactly that fix in: the function returns immediately
# and the guide never auto-opens. The manual guide button is untouched.
STATUS_JS="package/luci-app-openclash/root/www/luci-static/resources/openclash/js/status.js"
[ -f "$STATUS_JS" ] || { echo "ERROR: OpenClash status.js missing (upstream tree moved?)"; exit 1; }
python3 - "$STATUS_JS" <<'PYEOF' || { echo "ERROR: status.js guide fix failed"; exit 1; }
import sys
p = sys.argv[1]
src = open(p).read()
anchor = "    function autoOpenGuide() {\n"
assert src.count(anchor) == 1, 'autoOpenGuide anchor count != 1: %d' % src.count(anchor)
assert 'guide no longer auto-opens (v12.2-clean)' not in src, 'guide fix already applied?'
src = src.replace(anchor, anchor + "        return; // disabled: guide no longer auto-opens (v12.2-clean)\n", 1)
open(p, 'w').write(src)
print('status.js guide fix OK')
PYEOF
grep -q 'return; // disabled: guide no longer auto-opens (v12.2-clean)' "$STATUS_JS" || { echo "ERROR: status.js guide fix missing after patch"; exit 1; }
echo "status.js OK: autoOpenGuide() returns immediately (guide no longer auto-opens)"
# Feed sync MUST come AFTER the patch (run 48325685258 lesson): the build
# compiles feeds/luci/applications/luci-app-openclash, not package/. If
# the feed copy is overwritten before the patch, it keeps the UNPATCHED
# status.js and the guide fix silently never ships (the package/-only
# self-check above passes while the firmware lacks the fix). Overwrite
# the feed copies with the PATCHED tree, then verify the fix in EVERY
# feed copy, not just package/.
overwrite_feed_copy luci-app-openclash 'PKG_VERSION:=0.48.002'
FEED_FIXED=0
for d in $(find feeds -type d -name luci-app-openclash 2>/dev/null || true); do
	FEED_FIXED=$((FEED_FIXED+1))
	grep -q 'return; // disabled: guide no longer auto-opens (v12.2-clean)' "$d/root/www/luci-static/resources/openclash/js/status.js" || { echo "ERROR: status.js guide fix missing in feed copy $d (build would ship unpatched UI)"; exit 1; }
done
[ "$FEED_FIXED" -ge 1 ] || { echo "ERROR: no feed copy of luci-app-openclash found after overwrite (build path unknown)"; exit 1; }
echo "feed status.js OK: guide fix present in package/ + all $FEED_FIXED feed copie(s)"

# ---------------------------------------------------------------- 1c. Tailscale LuCI panel (v12.3-clean, user-requested)
# No official 24.10 feed ships any Tailscale LuCI panel (verified 404
# on immortalwrt-24.10 and openwrt-24.10 luci feeds, 2026-12-09; the
# community app was later merged into official LuCI for 25.12+, not
# 24.10). Vendor the community app the same way OpenClash is vendored:
# clone the pinned release TAG v4.5.2 of Tokisaki-Galaxy/
# luci-app-tailscale-community (most-starred Tailscale panel,
# Apache-2.0, actively maintained, README states "Supported version:
# OpenWrt 24.10 or later") into package/luci-app-tailscale-community,
# and verify the checkout is exactly the pinned commit. The app is
# arch-independent (LUCI_PKGARCH:=all), needs only +tailscale +ip-full
# +luci-base (all already selected), and ships no /etc/config/tailscale
# of its own -- it reads the feed daemon's config, so there is no file
# conflict with the stock tailscale package. The shipped package name
# is luci-app-tailscale-community (NOT luci-app-tailscale); the Config
# seed selects CONFIG_PACKAGE_luci-app-tailscale-community=y and the
# workflow manifest gate checks for it by that name.
TS_SHA="241b8340c907b43cb75065af49a4b5f190010712"
rm -rf /tmp/ts-src /tmp/ts.tar.gz
git init -q /tmp/ts-src
git -C /tmp/ts-src remote add origin https://github.com/Tokisaki-Galaxy/luci-app-tailscale-community
if git -C /tmp/ts-src fetch -q --depth 1 origin tag v4.5.2; then
	git -C /tmp/ts-src checkout -q FETCH_HEAD
	[ "$(git -C /tmp/ts-src rev-parse HEAD)" = "$TS_SHA" ] || { echo "ERROR: luci-app-tailscale-community checkout is not the pinned v4.5.2 commit $TS_SHA"; exit 1; }
else
	echo "tag fetch failed, falling back to codeload tarball"
	rm -rf /tmp/ts-src
	mkdir -p /tmp/ts-src
	curl -fsSL -o /tmp/ts.tar.gz https://codeload.github.com/Tokisaki-Galaxy/luci-app-tailscale-community/tar.gz/v4.5.2
	tar -xzf /tmp/ts.tar.gz -C /tmp/ts-src --strip-components=1
fi
cp -a /tmp/ts-src/luci-app-tailscale-community package/luci-app-tailscale-community
[ -d package/luci-app-tailscale-community ] || { echo "ERROR: luci-app-tailscale-community missing from tree"; exit 1; }
grep -q 'LUCI_TITLE:=LuCI support for Tailscale' package/luci-app-tailscale-community/Makefile || { echo "ERROR: luci-app-tailscale-community Makefile does not look like the Tailscale panel"; exit 1; }
grep -q 'LUCI_DEPENDS:=+tailscale +ip-full +luci-base' package/luci-app-tailscale-community/Makefile || { echo "ERROR: luci-app-tailscale-community DEPENDS changed (expected +tailscale +ip-full +luci-base)"; exit 1; }
for f in root/usr/share/luci/menu.d/luci-app-tailscale-community.json root/usr/share/rpcd/ucode/tailscale.uc root/usr/share/rpcd/acl.d/luci-app-tailscale-community.json root/etc/init.d/tailscale-settings htdocs/luci-static/resources/view/tailscale.js; do
	[ -f "package/luci-app-tailscale-community/$f" ] || { echo "ERROR: luci-app-tailscale-community missing expected file: $f"; exit 1; }
done
[ ! -e package/luci-app-tailscale-community/root/etc/config/tailscale ] || { echo "ERROR: luci-app-tailscale-community ships its own /etc/config/tailscale (would conflict with the feed daemon's config)"; exit 1; }
if [ -n "$(find feeds -type d -name luci-app-tailscale-community 2>/dev/null || true)" ]; then
	echo "ERROR: a feed copy of luci-app-tailscale-community exists -- the 24.10 feeds were expected to have none; stop rather than build a mixed tree"
	exit 1
fi
echo "tailscale UI OK: Tokisaki-Galaxy/luci-app-tailscale-community v4.5.2 (pinned $TS_SHA), package/ only, no feed copy"

# ---------------------------------------------------------------- 1d. First-boot defaults: LAN 192.168.3.1, hostname AX3000T (v12.3-clean, user-requested)
# Build-time SOURCE patch of package/base-files/files/bin/config_generate
# -- the script that writes /etc/config/network and /etc/config/system
# on first boot. This is NOT a runtime hook: there is no uci-defaults
# script, no rc.local entry, nothing that runs at boot to rewrite
# values. The generated defaults simply ARE 192.168.3.1 / AX3000T from
# the first boot on. (The distinction matters: the hooks removed in
# v12.2-clean copied files to /tmp and made symlinks at every boot;
# this patch changes two constants in the pristine source, like the
# filogic.mk device definition in section 2.)
# NOTE: the WiFi first-boot default is NOT touched here (still enabled,
# open SSID ImmortalWrt per mac80211.uc -- same warning as v12.2-clean).
CG="package/base-files/files/bin/config_generate"
[ -f "$CG" ] || { echo "ERROR: config_generate missing (base-files tree moved?)"; exit 1; }
python3 - "$CG" <<'PYEOF' || { echo "ERROR: config_generate defaults patch failed"; exit 1; }
import sys
p = sys.argv[1]
src = open(p).read()
a1 = '\t\t\t\tlan) ipad=${ipaddr:-"192.168.1.1"} ;;'
assert src.count(a1) == 1, 'LAN default anchor count != 1: %d' % src.count(a1)
src = src.replace(a1, '\t\t\t\tlan) ipad=${ipaddr:-"192.168.3.1"} ;;', 1)
a2 = "\t\tset system.@system[-1].hostname='ImmortalWrt'"
assert src.count(a2) == 1, 'hostname anchor count != 1: %d' % src.count(a2)
src = src.replace(a2, "\t\tset system.@system[-1].hostname='AX3000T'", 1)
open(p, 'w').write(src)
print('config_generate defaults patch OK')
PYEOF
grep -Fq 'lan) ipad=${ipaddr:-"192.168.3.1"} ;;' "$CG" || { echo "ERROR: LAN default 192.168.3.1 missing after patch"; exit 1; }
grep -Fq "set system.@system[-1].hostname='AX3000T'" "$CG" || { echo "ERROR: hostname AX3000T missing after patch"; exit 1; }
grep -Fq '192.168.1.1' "$CG" && { echo "ERROR: old LAN default 192.168.1.1 still present in config_generate"; exit 1; }
grep -Fq "hostname='ImmortalWrt'" "$CG" && { echo "ERROR: old hostname ImmortalWrt still present in config_generate"; exit 1; }
echo "defaults OK: first-boot LAN 192.168.3.1, hostname AX3000T (source patch, no hooks)"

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
# `check-size $$$$(IMAGE_SIZE)` (5 occurrences). The define block is
# evaluated twice, so four dollars in the file become one at build time.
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
grep -q 'DEVICE_PACKAGES := kmod-mt7981-firmware mt7981-wo-firmware$' target/linux/mediatek/image/filogic.mk || { echo "ERROR: 112m DEVICE_PACKAGES wrong (must be firmware only, no -pkg exclusions)"; exit 1; }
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

# ---------------------------------------------------------------- 4. files overlay (baked binaries only, no hooks)
# The overlay carries EXACTLY 3 real files, all baked into /rom:
#   etc/openclash/GeoSite.dat, GeoIP.dat, Country.mmdb (Geo databases)
# The mihomo core (clash_meta v1.19.34, 57,344,126 B) is NOT vendored in
# git -- the GitHub blobs API rejects a 57MB blob (HTTP 422, too large),
# and git-over-HTTPS push is unavailable in this environment. Instead it
# is downloaded at build time from the release asset
# https://github.com/aliporcins/AutoBuild-Actions/releases/download/ax3000t-112m-clean-assets/clash_meta
# and verified (size + SHA256 + ELF + version string) below, then placed
# at files/etc/openclash/core/clash_meta so it is baked into /rom the
# same way. OpenClash reads all 4 directly from /rom at startup -- no
# download, no /tmp, no symlinks. There are deliberately NO uci-defaults,
# NO rc.local, NO init scripts and NO other files in this overlay:
# nothing here runs at boot, nothing copies anything to /tmp, nothing
# creates symlinks. (The old /tmp symlink scheme and its hooks are gone
# by design.)
mkdir -p files/etc/openclash/core
cp -a "$GITHUB_WORKSPACE/Files-ax3000t-112m/." files/
# The overlay must contain ONLY the 3 Geo files -- fail loudly if
# anything else (a hook, a script, a config) sneaks in.
OVERLAY_COUNT=$(find files/etc/openclash -type f | wc -l)
[ "$OVERLAY_COUNT" -eq 3 ] || { echo "ERROR: overlay must contain exactly 3 files under etc/openclash, found $OVERLAY_COUNT"; find files/etc/openclash -type f; exit 1; }
[ ! -e files/etc/uci-defaults ] || { echo "ERROR: uci-defaults must not ship in v12.3-clean (no hooks)"; exit 1; }
[ ! -e files/etc/rc.local ] || { echo "ERROR: rc.local must not ship in v12.3-clean (no hooks)"; exit 1; }
[ ! -e files/etc/init.d ] || { echo "ERROR: init.d must not ship in v12.3-clean (no custom init)"; exit 1; }
[ ! -e files/etc/config ] || { echo "ERROR: etc/config must not ship in v12.3-clean (no baked configs)"; exit 1; }
# All 3 must be REAL files, never symlinks (no /tmp scheme, no /rom links).
for f in etc/openclash/GeoSite.dat etc/openclash/GeoIP.dat etc/openclash/Country.mmdb; do
	[ -f "files/$f" ] || { echo "ERROR: overlay file missing: $f"; exit 1; }
	[ ! -L "files/$f" ] || { echo "ERROR: overlay file must be real, not a symlink: $f"; exit 1; }
done
# Size + SHA256 gates (exact values verified from the user's files).
[ "$(stat -c%s files/etc/openclash/GeoSite.dat)" -eq 4356022 ] || { echo "ERROR: GeoSite.dat size changed (expected 4356022)"; exit 1; }
echo "3fee9b84efce1ef142974a18b48b9b12d2cf8ccb8017dd4ec16e3906bcb7da69  files/etc/openclash/GeoSite.dat" | sha256sum -c - || { echo "ERROR: GeoSite.dat SHA256 mismatch"; exit 1; }
[ "$(stat -c%s files/etc/openclash/GeoIP.dat)" -eq 16546071 ] || { echo "ERROR: GeoIP.dat size changed (expected 16546071)"; exit 1; }
echo "06c1d50d0013af57ffe78c5af93f0dc6aa998890f3ee231393816f9117810c4a  files/etc/openclash/GeoIP.dat" | sha256sum -c - || { echo "ERROR: GeoIP.dat SHA256 mismatch"; exit 1; }
[ "$(stat -c%s files/etc/openclash/Country.mmdb)" -eq 7650367 ] || { echo "ERROR: Country.mmdb size changed (expected 7650367)"; exit 1; }
echo "f604d54eb3d5a6fdab9747c0c62f0b489134b6d94df9e9eb20f1c5e2a537dbfa  files/etc/openclash/Country.mmdb" | sha256sum -c - || { echo "ERROR: Country.mmdb SHA256 mismatch"; exit 1; }
echo "overlay Geo OK: 3 real files in /rom (GeoSite 4356022 + GeoIP 16546071 + Country.mmdb 7650367, all SHA256 verified, no hooks, no symlinks)"
# mihomo core: download at build time from the release asset (see header
# note), verify, and bake into /rom. Fail loudly on any mismatch.
curl -fsSL -o files/etc/openclash/core/clash_meta https://github.com/aliporcins/AutoBuild-Actions/releases/download/ax3000t-112m-clean-assets/clash_meta || { echo "ERROR: clash_meta download failed (release asset ax3000t-112m-clean-assets/clash_meta)"; exit 1; }
[ -f files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta missing after download"; exit 1; }
[ ! -L files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta must be real, not a symlink"; exit 1; }
chmod 755 files/etc/openclash/core/clash_meta
[ "$(stat -c%s files/etc/openclash/core/clash_meta)" -eq 57344126 ] || { echo "ERROR: clash_meta size changed (expected 57344126)"; exit 1; }
echo "022da41e03ce70641a2f50c485b4f69ade8f1c7aeeece2cf1ec45c614a029441  files/etc/openclash/core/clash_meta" | sha256sum -c - || { echo "ERROR: clash_meta SHA256 mismatch"; exit 1; }
[ -x files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta not executable in tree files/"; exit 1; }
if command -v file >/dev/null 2>&1; then
	file files/etc/openclash/core/clash_meta | grep -q "ARM aarch64" || { echo "ERROR: clash_meta is not ARM aarch64 ELF"; exit 1; }
fi
grep -aq "v1.19.34" files/etc/openclash/core/clash_meta || { echo "ERROR: clash_meta version string mismatch (expected v1.19.34)"; exit 1; }
echo "overlay OK: 4 real files in /rom (GeoSite 4356022 + GeoIP 16546071 + Country.mmdb 7650367 + clash_meta v1.19.34 57344126, all SHA256 verified, no hooks, no symlinks)"

# ---------------------------------------------------------------- 5. reverse gates (removed packages must not be selected)
# Fail the build if any of these is selected in the input .config.
for pkg in sing-box luci-app-passwall passwall daed luci-app-daed adguardhome luci-app-adguardhome luci-app-ramfree luci-app-tailscale-simple luci-app-totp luci-app-autoreboot usteer umdns luci-app-ttyd ttyd v2ray-geoip v2ray-geosite cloudflared luci-app-cloudflared miniupnpd-nftables luci-app-upnp nlbwmon luci-app-nlbwmon; do
	if grep -q "^CONFIG_PACKAGE_${pkg}=y" .config; then echo "ERROR: ${pkg} must not ship in v12.3-clean"; exit 1; fi
done
echo "reverse gates OK: none of the removed packages selected"

# Tailscale comes from the official packages feed (daemon only -- there is
# no luci-app-tailscale in any official 24.10 feed). Fail fast if the feed
# does not provide it, so a silent feed move never ships an image without
# Tailscale.
[ -d package/feeds/packages/tailscale ] || { echo "ERROR: tailscale missing from packages feed (feed layout moved?)"; exit 1; }
grep -q 'PKG_NAME:=tailscale' package/feeds/packages/tailscale/Makefile || { echo "ERROR: tailscale feed Makefile does not look like tailscale"; exit 1; }
echo "tailscale OK: official packages feed provides the daemon"

echo "=== AX3000T-112m clean DiyScript done: openclash 0.48.002 + guide fix + tailscale UI 4.5.2 + defaults 192.168.3.1/AX3000T + DTS + filogic.mk + platform.sh + 4 baked files + reverse gates ==="
