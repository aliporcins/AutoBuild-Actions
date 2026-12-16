#!/bin/bash
# AutoBuild Module by Hyy2001 <https://github.com/Hyy2001X/AutoBuild-Actions-BETA>
# AutoBuild DiyScript -- adapted for aliporcins/AutoBuild-Actions-BETA:
# builds official openwrt-25.12 for x86_64 with the production VM100 package set.
# No credentials are baked into the image; default address is 192.168.2.1
# for x86_64 (main router) and 192.168.2.5 for the AX6000 (2026-11-23
# fixed firmware: the AX6000 build default was .1, colliding with the
# main router; .5 is now the true default, set in Firmware_Diy_Core).

Firmware_Diy_Core() {

	Author=AUTO
	# 作者名称, AUTO: [自动识别]

	Author_URL=AUTO
	# 自定义作者网站或域名, AUTO: [自动识别]

	Default_Flag=AUTO
	# 固件标签 (名称后缀), 适用不同配置文件, AUTO: [自动识别]

	Default_IP="192.168.2.1"
	# 固件 IP 地址 (user decision 2026-11-20: production 192.168.2.1 is
	# now baked in for the x86_64 main router. The AX6000 is overridden
	# to 192.168.2.5 just below -- 2026-11-23 fixed firmware: the .1
	# default collided with the main router and .5 only came from the
	# one-shot 99-firstboot-init. A workflow Tempoary_IP input still
	# overrides this when supplied.)
	# AX6000 (qualcommax) only: production LAN is 192.168.2.5.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
		Default_IP="192.168.2.5"
	fi

	Default_Title="Powered by AutoBuild-Actions"
	# 固件终端首页显示的额外信息

	Short_Fw_Date=true
	# 简短的固件日期, true: [20210601]; false: [202106012359]

	x86_Full_Images=false
	# 额外上传已检测到的 x86 虚拟磁盘镜像, true: [上传]; false: [不上传]
	# (Both squashfs combined images -- plain + efi -- are shipped via the
	#  patched Process_Fw_Core in AutoBuild_Function.sh regardless of this flag.)

	Fw_MFormat=AUTO
	# 自定义固件格式, AUTO: [自动识别]

	Regex_Skip="packages|buildinfo|sha256sums|manifest|kernel|rootfs|factory|itb|profile|ext4|json"
	# 输出固件时丢弃包含该内容的固件/文件 (ext4 stays out of the Release dir;
	# it remains available in the bin artifact)

	# AX6000 (qualcommax/ipq50xx) only: the xmir-patcher flash flow needs
	# the initramfs-factory.ubi as the temporary firmware, so "factory"
	# must NOT be skipped for this target, and both .bin (sysupgrade)
	# and .ubi (factory) outputs must be collected. Detect via the target
	# line in .config (already copied + defconfig'd by the workflow
	# before this runs). Other targets keep the defaults above.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
		Regex_Skip="packages|buildinfo|sha256sums|manifest|kernel|rootfs|itb|profile|ext4|json"
		Fw_MFormat="bin ubi"
	fi

	AutoBuild_Features=false
	# 添加 AutoBuild 固件特性, true: [开启]; false: [关闭]
	# (false: no autoupdate app, no banner/profile overrides -- image stays
	#  aligned with the production package set)

	AutoBuild_Features_Patch=false
	AutoBuild_Features_Kconfig=false
}

Firmware_Diy() {

	# External packages, ALL pinned to exact commits (core3 lesson: never float
	# on a moving branch). Runs after feeds install, before make defconfig.
	# luci-app-totp (vendored in this repo, user's own ucode package).
	# Restored on x86_64 2026-11-20 and on AX6000 2026-11-21 (user
	# decisions). It needs no clone here -- BUT it does need copying
	# into the tree: the repo's package/ dir is not the openwrt
	# tree's package/ dir, and nothing else copies it, so make
	# defconfig silently dropped CONFIG_PACKAGE_luci-app-totp and
	# every build so far shipped without TOTP (found 2026-11-18).
	# Gated on the package being selected, not on the target.
	if grep -q "^CONFIG_PACKAGE_luci-app-totp=y" .config 2>/dev/null; then
	cp -a $GITHUB_WORKSPACE/package/luci-app-totp package/luci-app-totp
	[ -d package/luci-app-totp ] || { echo "ERROR: vendored luci-app-totp missing from tree"; exit 1; }
	fi

	# 2026-11-21: AX6000 dropped daed (user decision); only clone/build
	# it when the config selects it. x86_64 and xiaomi_ax6000 (25.12)
	# still select daed and are unaffected.
	if grep -q "^CONFIG_PACKAGE_daed=y" .config 2>/dev/null; then
		# Defensive: official 25.12 feeds ship no daed, but drop any feed copy
		# if one ever appears, so the pinned kenzok8 copy is the only one.
		rm -rf feeds/packages/net/daed feeds/luci/applications/luci-app-daed
	
		# daed (dae + wing) + luci-app-daede UI -- kenzok8, pinned 2026-11-19 (daed 2026.11.18)
		# (switched from QiuSimons after runs 2-5 died in its Build/Prepare:
		# ';'-chained pnpm web build, then missing system Go for go get).
		# kenzok8's daed/Makefile Prepare only unpacks a CI prebuilt tarball
		# (PKG_VERSION 2026.11.18, PKG_HASH ae3f66c6...), no go get / pnpm.
		git clone https://github.com/kenzok8/openwrt-daede /tmp/daed-src
		git -C /tmp/daed-src checkout 519c19312c8719513cf8a07f390ae2a273039eaa
		cp -a /tmp/daed-src/daed package/daed
		cp -a /tmp/daed-src/luci-app-daede package/luci-app-daede
		# luci-app-daede/Makefile:83 installs ../dae/files/dae.config (run 8
		# died on its absence); kenzok8 ships a dae/ dir -- copy it too.
		# Config does not select dae, so it is not built, only referenced.
		cp -a /tmp/daed-src/dae package/dae
		# Fallback only: kenzok8 also ships a vmlinux-btf/ dir, never copied.
		# With kernel BTF enabled (Configs/x86_64) daed's choice stays on the
		# integrated path and this package is not built; it only covers the
		# case where the choice falls to DAED_USE_VMLINUX_BTF.
		cp -a /tmp/daed-src/vmlinux-btf package/vmlinux-btf
		# kenzok8 519c193 (daed 2026.11.18) Build/Prepare hard-requires
		# package/ci/patches/dae-core/0001-keep-protocol-wrappers-in-tcp-relay.patch
		# (DAE_CORE_PATCH_DIR is $(CURDIR)/../ci/patches/dae-core; the
		# '@test -s' guard fails silently -- run 44650072855 died there
		# with no tar error, only make Error 1). The old pin 1eedcafd
		# (2026.10.30) had no such requirement, which is why earlier
		# runs passed. Copy only the patches subtree, not the whole ci/.
		mkdir -p package/ci
		cp -a /tmp/daed-src/ci/patches package/ci/patches
		[ -s package/ci/patches/dae-core/0001-keep-protocol-wrappers-in-tcp-relay.patch ] || { echo "ERROR: daed dae-core patch missing from kenzok8 clone"; exit 1; }
	
		# daed 2026.11.18 requires Go >= 1.27, but the 25.12 feed default is
		# 1.26 (run 6 died on 'go.mod requires go >= 1.27.0'). Point only
		# daed at the feed's versioned 1.27 host toolchain; everything else
		# keeps the default 1.26 it already built fine with in run 6.
		sed -i 's/^PKG_BUILD_DEPENDS:=golang\/host /PKG_BUILD_DEPENDS:=golang1.27\/host /' package/daed/Makefile
	fi # end daed (config-gated)

	# NOTE (2026-11-02, kenzok8 switch): the old fork-local fail-fast patch
	# (Scripts/patch_daed_makefile.py) is NOT applied here -- its anchors
	# (go get / .node_tmp) do not exist in kenzok8's tarball-only Prepare.
	# Applying it would fail this diy step outright. The script file stays
	# in the repo as dead code for now.

	# §1 fix (3000T run 46808998137): a luci feed can ALSO ship these
	# packages (ImmortalWrt feed: openclash 0.47.156, autoreboot/ramfree
	# 26.315.10333) and the build then resolves the FEED copy, silently
	# ignoring the pinned clone in package/ (feeds install runs BEFORE
	# this script). The AX6000 rework verify proved the clones win in
	# this OpenWrt SNAPSHOT tree -- but make it airtight anyway: force
	# every feed copy to BE the pinned clone, so whichever path the
	# build picks, the pinned version ships. (Contrast the daed block
	# above, which rm -rf's the feed dirs: overwrite keeps the dir +
	# symlink intact, so the second `feeds install -a` cannot leave a
	# dangling link.) $1 = package dir name, $2 = pinned-version fixed
	# string for its Makefile.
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

	# OpenClash UI. Symbol-guarded clone (x86_64 main router + AX6000 v10
	# both select it; v9 AX6000 dropped it, v10 2026-12-14 restored it as
	# second proxy next to sing-box/HomeProxy). The AX6000-only patches
	# below (keep.d narrowing + chown copy-up guard, qualcommax-guarded so
	# the x86_64 build is untouched) run on package/ BEFORE
	# overwrite_feed_copy, so any feed copy the build might pick carries
	# the patched tree too (3000T run 48325685258 lesson: patching only
	# package/ after the feed overwrite ships the unpatched feed copy).
	if grep -q "^CONFIG_PACKAGE_luci-app-openclash=y" .config 2>/dev/null; then
	# NOTE (2026-11-04, runs 11+12): full `git clone` of OpenClash
	# stalled twice (80-105 min no output, then fetch-pack disconnect
	# / early EOF, exit 128). Only the pinned commit's tree is used
	# (cp below), so fetch just that commit (depth 1 by SHA) with a
	# codeload-tarball fallback; tree is identical to checking out
	# the same commit from a full clone. Both paths fail fast.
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
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	# v10 AX6000-only OpenClash patches (3000T v12.9 + v12.13 fixes):
	# (1) keep.d narrowing at the generation source: upstream
	# uci-defaults writes keep.d/luci-app-openclash containing ONLY
	# "/etc/openclash/" (whole dir) at first boot, so a keep-settings
	# sysupgrade would tar clash_meta (57MB) + Geo (~10MB) into the
	# backup and restore them into the ~14MB overlay. Shipping a
	# narrowed keep.d in the image alone is NOT enough (the uci-defaults
	# script overwrites it on first boot; v8 needed a zz-fix hook for
	# exactly this). Patch the heredoc to write the narrowed user-data
	# list instead (same list as the image overlay file
	# Files-ax6000/lib/upgrade/keep.d/luci-app-openclash, gated exact
	# in the sysupgrade block below). Excluded: core/ (ROM-baked
	# mihomo), Geo Country.mmdb/GeoSite.dat (package /rom files),
	# cache.db + clash symlink (runtime, recreated on start).
	OC_UCI_DEFAULTS="package/luci-app-openclash/root/etc/uci-defaults/luci-openclash"
	[ -f "$OC_UCI_DEFAULTS" ] || { echo "ERROR: OpenClash uci-defaults missing (upstream tree moved?)"; exit 1; }
	python3 - "$OC_UCI_DEFAULTS" <<'PYEOF' || { echo "ERROR: OpenClash keep.d narrowing patch failed"; exit 1; }
import sys
p = sys.argv[1]
src = open(p).read()
anchor = 'cat > "/lib/upgrade/keep.d/luci-app-openclash" <<-EOF\n/etc/openclash/\nEOF\n'
assert src.count(anchor) == 1, 'keep.d heredoc anchor count != 1: %d' % src.count(anchor)
narrowed = ('cat > "/lib/upgrade/keep.d/luci-app-openclash" <<-EOF\n'
            '/etc/openclash/config/\n'
            '/etc/openclash/custom/\n'
            '/etc/openclash/history/\n'
            '/etc/openclash/overwrite/\n'
            '/etc/openclash/rule_provider/\n'
            '/etc/openclash/proxy_provider/\n'
            '/etc/openclash/china_ip_route.ipset\n'
            '/etc/openclash/china_ip6_route.ipset\n'
            '/etc/openclash/*.yaml\n'
            '/etc/openclash/*.yml\n'
            'EOF\n')
src = src.replace(anchor, narrowed, 1)
open(p, 'w').write(src)
print('openclash keep.d narrowing patch OK')
PYEOF
	grep -qx '/etc/openclash/config/' "$OC_UCI_DEFAULTS" || { echo "ERROR: keep.d narrowing missing config/ after patch (v10)"; exit 1; }
	if grep -qx '/etc/openclash/' "$OC_UCI_DEFAULTS"; then echo "ERROR: keep.d still whole-directory /etc/openclash/ after patch (v10)"; exit 1; fi
	echo "openclash keep.d OK: narrowed to user data (no core/, no Geo) at generation source (v10)"
	# (2) core chown copy-up guard (3000T v12.13, live-proven 2026-12-13):
	# upstream init runs an unconditional `chown root:root "$CLASH"`
	# right before procd_open_instance; $CLASH=/etc/openclash/clash is a
	# symlink to core/clash_meta, and with the ROM-baked core the
	# ownership change triggers overlayfs copy-up of the whole 57MB
	# binary into the writable overlay (~14MB free in v10 -- it cannot
	# fit and would fill the overlay). Guard the chown so it only runs
	# when an upper (user-updated) core exists. The other chown in the
	# script (inside `if [ ! -x "$CLASH" ]`, paired with chmod 4755) is
	# conditional already and untouched -- the anchor includes the
	# procd_open_instance line so only the unconditional site matches.
	OC_INIT="package/luci-app-openclash/root/etc/init.d/openclash"
	[ -f "$OC_INIT" ] || { echo "ERROR: OpenClash init script missing (upstream tree moved?)"; exit 1; }
	python3 - "$OC_INIT" <<'PYEOF' || { echo "ERROR: OpenClash chown guard patch failed"; exit 1; }
import sys
p = sys.argv[1]
src = open(p).read()
old = '   chown root:root "$CLASH"\n   procd_open_instance "openclash"\n'
new = '   [ -f /overlay/upper/etc/openclash/core/clash_meta ] && chown root:root "$CLASH"\n   procd_open_instance "openclash"\n'
assert src.count(old) == 1, 'unconditional chown anchor count != 1: %d (upstream init structure changed?)' % src.count(old)
assert '/overlay/upper/etc/openclash/core/clash_meta' not in src, 'chown guard already applied?'
src = src.replace(old, new, 1)
open(p, 'w').write(src)
print('openclash chown guard patch OK')
PYEOF
	grep -qxF '   [ -f /overlay/upper/etc/openclash/core/clash_meta ] && chown root:root "$CLASH"' "$OC_INIT" || { echo "ERROR: chown guard line missing after patch (v10)"; exit 1; }
	if grep -qxF '   chown root:root "$CLASH"' "$OC_INIT"; then echo "ERROR: unconditional chown line still present after patch (v10)"; exit 1; fi
	sh -n "$OC_INIT" || { echo "ERROR: OpenClash init fails shell syntax check after chown guard patch (v10)"; exit 1; }
	echo "openclash chown guard OK: core chown only when upper core exists (no ROM copy-up, v10)"
	# (3) default-OFF + ROM-core defaults in the packaged config, and
	# the package Geo files that ship in /rom (read directly with
	# small_flash_memory='0'; auto-update defaults OFF so nothing
	# downloads Geo/core into the small overlay unasked).
	OC_CONF="package/luci-app-openclash/root/etc/config/openclash"
	[ -f "$OC_CONF" ] || { echo "ERROR: OpenClash default config missing (upstream tree moved?)"; exit 1; }
	# First-match awk, not plain grep: later sections repeat
	# "option enable '0'" (subscription update blocks), so a plain
	# grep would pass even if the main config enable flipped to 1
	# (fixture-caught 2026-12-14).
	[ "$(awk '/option enable /{print $3; exit}' "$OC_CONF")" = "'0'" ] || { echo "ERROR: OpenClash default enable is not 0 (v10 default-off)"; exit 1; }
	[ "$(awk '/option small_flash_memory /{print $3; exit}' "$OC_CONF")" = "'0'" ] || { echo "ERROR: OpenClash default small_flash_memory is not 0 (v10 ROM core)"; exit 1; }
	[ "$(awk '/option auto_update /{print $3; exit}' "$OC_CONF")" = "'0'" ] || { echo "ERROR: OpenClash default auto_update is not 0 (v10)"; exit 1; }
	[ "$(stat -c%s package/luci-app-openclash/root/etc/openclash/Country.mmdb)" -eq 205449 ] || { echo "ERROR: package Country.mmdb size changed (expected 205449)"; exit 1; }
	[ "$(stat -c%s package/luci-app-openclash/root/etc/openclash/GeoSite.dat)" -eq 10407328 ] || { echo "ERROR: package GeoSite.dat size changed (expected 10407328)"; exit 1; }
	echo "openclash defaults OK: enable=0, small_flash_memory=0 (ROM core), auto_update=0, package Geo in /rom (v10)"
	fi # end AX6000-only OpenClash patches (v10)
	overwrite_feed_copy luci-app-openclash 'PKG_VERSION:=0.48.002'
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	# Verify the patches in EVERY feed copy too (the build compiles
	# whichever copy package scan resolves; NSS official feeds ship no
	# openclash, so zero feed copies is expected here -- package/ is
	# the compiled copy and was gated above).
	OC_FEED_COPIES=0
	for d in $(find feeds -type d -name luci-app-openclash 2>/dev/null || true); do
		OC_FEED_COPIES=$((OC_FEED_COPIES+1))
		grep -qx '/etc/openclash/config/' "$d/root/etc/uci-defaults/luci-openclash" || { echo "ERROR: keep.d narrowing missing in feed copy $d (v10)"; exit 1; }
		if grep -qx '/etc/openclash/' "$d/root/etc/uci-defaults/luci-openclash"; then echo "ERROR: keep.d whole-directory line still in feed copy $d (v10)"; exit 1; fi
		grep -qxF '   [ -f /overlay/upper/etc/openclash/core/clash_meta ] && chown root:root "$CLASH"' "$d/root/etc/init.d/openclash" || { echo "ERROR: chown guard missing in feed copy $d (v10)"; exit 1; }
		if grep -qxF '   chown root:root "$CLASH"' "$d/root/etc/init.d/openclash"; then echo "ERROR: unconditional chown still in feed copy $d (v10)"; exit 1; fi
	done
	echo "openclash feed copies OK: $OC_FEED_COPIES feed copie(s) carry keep.d narrowing + chown guard (v10)"
	fi # end AX6000-only OpenClash feed-copy verification (v10)
	fi # end OpenClash (guarded: only when selected)

	# HomeProxy UI (2026-12-13 v9, AX6000 scheme A): official feeds have
	# no HomeProxy (openwrt/luci + packages 404, verified 2026-12-13), so
	# clone the upstream single-package repo immortalwrt/homeproxy at a
	# pinned commit, same pattern as autoreboot/ramfree/openclash above.
	# Pin fadaa676104f59ff6ace480a780a258d846d0aec (2026-10-02, verified
	# via GitHub API: Makefile LUCI_DEPENDS +sing-box +firewall4
	# +kmod-nft-tproxy +ucode-mod-digest; root/etc/config/homeproxy ships
	# main_node 'nil' + server enabled '0' = default OFF; po/zh_Hans
	# present, luci.mk generates luci-i18n-homeproxy-zh-cn).
	# conffiles narrowed at the source: drop /etc/homeproxy/ruleset/
	# (downloaded .srs rule-sets, re-downloadable, can be MBs -- the
	# whole-dir sysupgrade-backup lesson); the image keep.d list in the
	# sysupgrade block below pins the same narrowed set.
	if grep -q "^CONFIG_PACKAGE_luci-app-homeproxy=y" .config 2>/dev/null; then
	rm -rf /tmp/homeproxy-src /tmp/homeproxy.tar.gz
	git init -q /tmp/homeproxy-src
	git -C /tmp/homeproxy-src remote add origin https://github.com/immortalwrt/homeproxy
	if git -C /tmp/homeproxy-src fetch -q --depth 1 origin fadaa676104f59ff6ace480a780a258d846d0aec; then
		git -C /tmp/homeproxy-src checkout -q FETCH_HEAD
	else
		echo "SHA fetch failed, falling back to codeload tarball"
		rm -rf /tmp/homeproxy-src
		mkdir -p /tmp/homeproxy-src
		curl -fsSL -o /tmp/homeproxy.tar.gz https://codeload.github.com/immortalwrt/homeproxy/tar.gz/fadaa676104f59ff6ace480a780a258d846d0aec
		tar -xzf /tmp/homeproxy.tar.gz -C /tmp/homeproxy-src --strip-components=1
	fi
	[ -f /tmp/homeproxy-src/Makefile ] || { echo "ERROR: homeproxy clone missing Makefile"; exit 1; }
	cp -a /tmp/homeproxy-src package/luci-app-homeproxy
	rm -rf package/luci-app-homeproxy/.git
	grep -q "PKG_NAME:=luci-app-homeproxy" package/luci-app-homeproxy/Makefile || { echo "ERROR: homeproxy Makefile PKG_NAME wrong"; exit 1; }
	grep -q "+sing-box" package/luci-app-homeproxy/Makefile || { echo "ERROR: homeproxy no longer depends on +sing-box"; exit 1; }
	grep -q "+kmod-nft-tproxy" package/luci-app-homeproxy/Makefile || { echo "ERROR: homeproxy missing +kmod-nft-tproxy dep"; exit 1; }
	grep -q "+ucode-mod-digest" package/luci-app-homeproxy/Makefile || { echo "ERROR: homeproxy missing +ucode-mod-digest dep"; exit 1; }
	[ -f package/luci-app-homeproxy/po/zh_Hans/homeproxy.po ] || { echo "ERROR: homeproxy zh_Hans translation missing (i18n zh-cn would not generate)"; exit 1; }
	grep -q "option main_node 'nil'" package/luci-app-homeproxy/root/etc/config/homeproxy || { echo "ERROR: homeproxy default main_node is not nil (v9 default-off)"; exit 1; }
	grep -q "option enabled '0'" package/luci-app-homeproxy/root/etc/config/homeproxy || { echo "ERROR: homeproxy server default is not enabled=0 (v9 default-off)"; exit 1; }
	sed -i '\#^/etc/homeproxy/ruleset/$#d' package/luci-app-homeproxy/Makefile
	if grep -q "^/etc/homeproxy/ruleset/$" package/luci-app-homeproxy/Makefile; then echo "ERROR: homeproxy conffiles still list ruleset/ after narrowing"; exit 1; fi
	grep -qx "/etc/config/homeproxy" package/luci-app-homeproxy/Makefile || { echo "ERROR: homeproxy conffiles lost /etc/config/homeproxy"; exit 1; }
	overwrite_feed_copy luci-app-homeproxy 'PKG_NAME:=luci-app-homeproxy'
	echo "homeproxy OK: pinned fadaa676 cloned, deps + zh_Hans + default-off verified, conffiles narrowed (no ruleset/)"
	fi # end HomeProxy (guarded: only when selected)

	# sing-box feed gates + conffiles narrowing (2026-12-13 v9, AX6000):
	# feed sing-box 1.14.0, tiny variant PROVIDES sing-box (satisfies
	# HomeProxy's dep) and CONFLICTS the full package; tiny tags are
	# hard-coded (gVisor/QUIC/uTLS/Clash API, no embedded Tailscale).
	# Narrow conffiles /etc/sing-box/ whole-dir -> config.json only, at
	# the generation source (3000T v12.11 same fix). Default OFF:
	# feed config ships enabled '0'.
	if grep -q "^CONFIG_PACKAGE_sing-box-tiny=y" .config 2>/dev/null; then
	SB_MK="feeds/packages/net/sing-box/Makefile"
	[ -f "$SB_MK" ] || { echo "ERROR: sing-box Makefile missing: $SB_MK (feed layout moved?)"; exit 1; }
	grep -q "PKG_NAME:=sing-box" "$SB_MK" || { echo "ERROR: sing-box feed Makefile does not look like sing-box"; exit 1; }
	grep -q "define Package/sing-box-tiny" "$SB_MK" || { echo "ERROR: sing-box-tiny variant missing from feed Makefile (v9)"; exit 1; }
	grep -q "PROVIDES:=sing-box" "$SB_MK" || { echo "ERROR: sing-box-tiny no longer PROVIDES sing-box (HomeProxy dep would pull full)"; exit 1; }
	echo "sing-box feed version: $(grep -m1 '^PKG_VERSION:=' "$SB_MK")"
	python3 - "$SB_MK" <<'PYEOF' || { echo "ERROR: sing-box conffiles narrowing patch failed"; exit 1; }
import sys
path = sys.argv[1]
src = open(path).read()
anchor = "define Package/sing-box/conffiles\n/etc/config/sing-box\n/etc/sing-box/\nendef\n"
assert src.count(anchor) == 1, 'conffiles anchor count != 1: %d' % src.count(anchor)
narrowed = "define Package/sing-box/conffiles\n/etc/config/sing-box\n/etc/sing-box/config.json\nendef\n"
open(path, 'w').write(src.replace(anchor, narrowed))
print('sing-box conffiles narrowing patch OK')
PYEOF
	grep -qx "/etc/sing-box/config.json" "$SB_MK" || { echo "ERROR: sing-box conffiles narrowing missing after patch (v9)"; exit 1; }
	if grep -qx "/etc/sing-box/" "$SB_MK"; then echo "ERROR: sing-box conffiles still whole-directory /etc/sing-box/ after patch (v9)"; exit 1; fi
	grep -q "option enabled '0'" feeds/packages/net/sing-box/files/sing-box.conf || { echo "ERROR: sing-box default config is not enabled=0 (v9 default-off)"; exit 1; }
	echo "sing-box-tiny OK: feed variant + conffiles narrowed + default OFF (v9)"
	fi # end sing-box-tiny gates (guarded: only when selected)

	# Lucky UI + binary package (both dirs in the same pinned repo)
	# -- x86_64 (main router) ONLY, restored 2026-11-20 (user
	# decision: main router keeps Lucky). Removed from the AX6000
	# (NSS) config 2026-11-19 (user decision, to make room for the
	# OpenClash Meta core). It is NOT in any official 25.12 feed --
	# the old "packages come from the feeds" comment was wrong, and
	# run 44567316875 shipped without Lucky because defconfig
	# silently dropped the still-selected symbols. Pin 91b50662 is
	# the same as the 11-04 build that shipped Lucky 3.5.0-r1.
	if ! grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	git clone https://github.com/gdy666/luci-app-lucky /tmp/lucky-src
	git -C /tmp/lucky-src checkout 91b506627c1d81fa323816e3aeafcbde493d03a9
	cp -a /tmp/lucky-src/luci-app-lucky package/luci-app-lucky
	# luci-app-lucky declares +lucky, but only the UI dir was copied --
	# run 9 died at package/install on `lucky (no such package)`. The
	# sibling `lucky` binary package lives in the same pinned repo
	# (prebuilt release tarball, no build work); copy it too. Same
	# class of gap as run 9's dae/ sibling.
	cp -a /tmp/lucky-src/lucky package/lucky
	[ -d package/luci-app-lucky ] || { echo "ERROR: luci-app-lucky missing from tree"; exit 1; }
	[ -d package/lucky ] || { echo "ERROR: lucky missing from tree"; exit 1; }
	fi

	# Disk manager (Lua + luci-compat, which exists in the 25.12 luci feed)
	git clone https://github.com/lisaac/luci-app-diskman /tmp/diskman-src
	git -C /tmp/diskman-src checkout c20df1d4f40d86e32fd919f33122b2a48f8a99b4
	cp -a /tmp/diskman-src/applications/luci-app-diskman package/luci-app-diskman

	# RAM-free (JS) -- only when selected (removed from AX6000 2026-11-21,
	# user decision; x86_64 still selects it, so the clone stays guarded,
	# not deleted).
	if grep -q "^CONFIG_PACKAGE_luci-app-ramfree=y" .config 2>/dev/null; then
	git clone https://github.com/sbwml/luci-app-ramfree /tmp/ramfree-src
	git -C /tmp/ramfree-src checkout 54dc42ded2e19f2f191b3ee54ac952f9d4acc8f4
	cp -a /tmp/ramfree-src package/luci-app-ramfree
	overwrite_feed_copy luci-app-ramfree 'PKG_VERSION:=1.0'
	fi

	# OTA REMOVED 2026-11-19 (user decision): no clone, no copy;
	# Config no longer selects CONFIG_PACKAGE_luci-app-ota.

	# Scheduled reboot (2026-11-21: only when selected -- removed from
	# AX6000, user decision; x86_64 still selects it, so the block stays
	# guarded, not deleted).
	if grep -q "^CONFIG_PACKAGE_luci-app-autoreboot=y" .config 2>/dev/null; then
	# Scheduled reboot UI (Lua; f8q8's Makefile is package.mk-based
	# with an explicit install section -- it installs ./files/root/
	# directly, so unlike Wenjw28's luci.mk version there is NO
	# files/-ignored-by-luci.mk trap and NO restructure is needed.
	# ROOT CAUSE of the old +cron drop (2026-11-18, runs 44179668449
	# + 44237725082): Wenjw28's LUCI_DEPENDS named `+cron`, which is
	# not a package in OpenWrt main; an unsatisfiable dep makes the
	# symbol unselectable and defconfig drops the =y line silently.
	# f8q8's Makefile names NO deps at all, so instead of a sed we
	# ADD the deps the Lua UI needs on ucode LuCI: +luci-base (the
	# framework) + +luci-compat (Lua compat shim). Fail fast if the
	# insert does not apply. (Upstream source change 2026-11-21:
	# Wenjw28/luci-app-autoreboot is gone -- GitHub API 404, and git
	# ls-remote reproduces the runner's auth-prompt failure, which
	# killed run 44875269339 at the clone step. f8q8's repo is the
	# same package lineage: zxl78585's fork, renamed/transferred to
	# f8q8; the 4 files and the cron-reboot logic are identical,
	# only the files/ level differs (files/root/... vs files/...).
	# Pinned to its only commit d211e56, 2017-09-22.)
	git clone https://github.com/f8q8/luci-app-autoreboot /tmp/autoreboot-src
	git -C /tmp/autoreboot-src checkout d211e5681093967015bf87167fd54a09f0727f3e
	cp -a /tmp/autoreboot-src package/luci-app-autoreboot
	# f8q8 ships the same 4 files under files/root/ (not files/).
	# Fail fast if the layout changes (pinned commit d211e56 has
	# exactly these 4 files).
	[ "$(find package/luci-app-autoreboot/files -type f | wc -l)" -eq 4 ] || { echo "ERROR: autoreboot files/ layout changed (expected exactly 4 files)"; exit 1; }
	for f in root/etc/config/autoreboot root/etc/init.d/autoreboot root/usr/lib/lua/luci/controller/autoreboot.lua root/usr/lib/lua/luci/model/cbi/autoreboot.lua; do
		[ -f "package/luci-app-autoreboot/files/$f" ] || { echo "ERROR: autoreboot file missing: files/$f"; exit 1; }
	done
	# init script arrives 644 from git; INSTALL_BIN makes it 755 at
	# install time, but keep it executable in the tree too.
	chmod 755 package/luci-app-autoreboot/files/root/etc/init.d/autoreboot
	[ -x package/luci-app-autoreboot/files/root/etc/init.d/autoreboot ] || { echo "ERROR: autoreboot init script not executable"; exit 1; }
	# Default OFF (2026-11-23 fixed firmware): the package ships
	# enable='1' (05:00 daily reboot); the 2026-11-23 incident was a
	# 05:00 reboot on a device whose config had just been lost. The
	# package stays (user wants it), the schedule stays OFF until the
	# user turns it on in LuCI. The init script removes any reboot
	# cron line when disabled, so no crontab change is needed.
	sed -i "s/option enable '1'/option enable '0'/" package/luci-app-autoreboot/files/root/etc/config/autoreboot
	grep -q "option enable '0'" package/luci-app-autoreboot/files/root/etc/config/autoreboot || { echo "ERROR: autoreboot default enable=0 did not apply"; exit 1; }
	if grep -q "option enable '1'" package/luci-app-autoreboot/files/root/etc/config/autoreboot; then echo "ERROR: autoreboot config still contains enable '1'"; exit 1; fi
	# v11 (2026-12-16, v10 deep audit BLOCKER): config enable='0' alone
	# never disabled anything -- the upstream init tests
	# `if [ $enable ]`, and the string "0" is non-empty, so the test is
	# always true: every boot wrote the 05:00 reboot cron line and the
	# else branch (cron cleanup) was dead code. Patch the test to an
	# explicit = "1" comparison and gate on the LOGIC (simulate both
	# values), not just on the config string.
	python3 - <<'PYEOF' || { echo "ERROR: autoreboot init logic patch failed (v11)"; exit 1; }
path = 'package/luci-app-autoreboot/files/root/etc/init.d/autoreboot'
src = open(path).read()
old = 'if [ $enable ]; then'
assert src.count(old) == 1, 'autoreboot init test anchor count != 1 (upstream changed, re-verify logic)'
open(path, 'w').write(src.replace(old, 'if [ "$enable" = "1" ]; then'))
print('autoreboot init logic patch OK (v11)')
PYEOF
	grep -qF 'if [ "$enable" = "1" ]; then' package/luci-app-autoreboot/files/root/etc/init.d/autoreboot || { echo "ERROR: autoreboot init logic fix missing after patch (v11)"; exit 1; }
	if grep -qF 'if [ $enable ]; then' package/luci-app-autoreboot/files/root/etc/init.d/autoreboot; then echo "ERROR: autoreboot init still has always-true enable test (v11)"; exit 1; fi
	enable=0; if [ "$enable" = "1" ]; then echo "ERROR: autoreboot logic gate: enable=0 must be OFF (v11)"; exit 1; fi
	enable=1; if [ "$enable" = "1" ]; then :; else echo "ERROR: autoreboot logic gate: enable=1 must be ON (v11)"; exit 1; fi
	echo "autoreboot OK: default OFF, init logic =1 test verified (v11)"
	# Deps the Lua UI needs on ucode LuCI (see comment above).
	sed -i 's|^\tPKGARCH:=all$|\tDEPENDS:=+luci-base +luci-compat\n\tPKGARCH:=all|' package/luci-app-autoreboot/Makefile
	grep -q "DEPENDS:=+luci-base +luci-compat" package/luci-app-autoreboot/Makefile || { echo "ERROR: autoreboot DEPENDS fix did not apply"; exit 1; }
	if grep -q "DEPENDS:=.*+cron" package/luci-app-autoreboot/Makefile; then echo "ERROR: autoreboot Makefile references +cron"; exit 1; fi
	# scan.mk only discovers a package whose OWN Makefile contains a
	# literal "call $(BuildPackage...)" line; f8q8's Makefile already
	# ends with $(eval $(call BuildPackage,luci-app-autoreboot)), so
	# no append is needed -- just fail fast if the line is absent.
	grep -q 'call BuildPackage' package/luci-app-autoreboot/Makefile || { echo "ERROR: autoreboot BuildPackage line missing"; exit 1; }
	# conffiles (2026-12-13 v9, same as 3000T v12.12): config file only,
	# so sysupgrade keep.d backs up /etc/config/autoreboot and nothing else.
	python3 - <<'PYEOF' || { echo "ERROR: autoreboot conffiles patch failed"; exit 1; }
path = 'package/luci-app-autoreboot/Makefile'
src = open(path).read()
anchor = "define Build/Prepare\n"
assert src.count(anchor) == 1, 'autoreboot Build/Prepare anchor count != 1'
src = src.replace(anchor, "define Package/luci-app-autoreboot/conffiles\n/etc/config/autoreboot\nendef\n\n" + anchor)
open(path, 'w').write(src)
print('autoreboot conffiles patch OK')
PYEOF
	grep -qx "/etc/config/autoreboot" package/luci-app-autoreboot/Makefile || { echo "ERROR: autoreboot conffiles missing after patch (v9)"; exit 1; }

	# Scheduled reboot UI text (2026-11-19, user decision): f8q8's
	# menu name is already Chinese ("定时重启"); its description is
	# the generic "配置定时重启。" with no wrong hardware/branch
	# name. Keep the menu-name fix as a no-op guard (it still fixes
	# an upstream revert to English), and put the device name into
	# the description. Fail fast if either sed does not match.
	sed -i 's/_("Scheduled Reboot")/_("定时重启")/' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/controller/autoreboot.lua
	grep -q '_("定时重启")' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/controller/autoreboot.lua || { echo "ERROR: autoreboot menu name fix did not apply"; exit 1; }
	if grep -q 'Scheduled Reboot' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/controller/autoreboot.lua; then echo "ERROR: autoreboot controller still contains Scheduled Reboot"; exit 1; fi
	# Description names the device: AX6000 (NSS fork) keeps its device
	# name; x86_64 (main router) and other targets get generic text.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
		sed -i 's|配置定时重启。|小米 AX6000 定时重启插件。|' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua
		grep -q '小米 AX6000 定时重启插件' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua || { echo "ERROR: autoreboot description fix did not apply"; exit 1; }
	else
		sed -i 's|配置定时重启。|定时重启插件|' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua
		grep -q '定时重启插件' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua || { echo "ERROR: autoreboot description fix did not apply"; exit 1; }
	fi
	if grep -q 'MT7987A' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua; then echo "ERROR: autoreboot CBI still contains MT7987A"; exit 1; fi
	# The feed copy must be the fully patched clone too (Chinese menu +
	# enable=0 + DEPENDS fix), not the feed's English JS-view package.
	# (On AX6000 the description sed writes "小米 AX6000 定时重启插件。",
	# so the feed-copy check below only asserts the menu + enable=0.)
	overwrite_feed_copy luci-app-autoreboot 'PKG_VERSION=1.0'
	for d in $(find feeds -type d -name luci-app-autoreboot 2>/dev/null || true); do
		grep -Fq '_("定时重启")' "$d/files/root/usr/lib/lua/luci/controller/autoreboot.lua" || { echo "ERROR: feed autoreboot copy $d missing 定时重启 menu"; exit 1; }
		grep -Fq "option enable '0'" "$d/files/root/etc/config/autoreboot" || { echo "ERROR: feed autoreboot copy $d not default enable=0"; exit 1; }
	done
	fi # end autoreboot (guarded: only when selected)

	# cloudflared: NOT cloned here (it comes from the feeds). It was
	# removed from the AX6000 (NSS) config 2026-11-19 (user decision,
	# to make room for the OpenClash Meta core), restored 2026-11-21,
	# and removed again 2026-11-21 (user decision: tunnel runs on the
	# main router, not the AX6000 AP). Configs/x86_64 (main router)
	# still selects CONFIG_PACKAGE_cloudflared per user decision
	# 2026-11-20 (kept as-is).

	# Mount Points + Plugins menu entries -- AX6000 (qualcommax) ONLY.
	# This build deletes block-mount (AX6000 has no USB port), so the
	# LuCI Mount Points page (admin/system/mounts) fails when opened;
	# and the Plugins page (admin/system/plugins) is unused clutter.
	# x86_64 (main router) HAS USB + block-mount, so both stay there.
	# v9 (2026-12-13): the overlay is GENERATED at build time from the
	# feed's own luci-mod-system.json (delete mounts + plugins keys),
	# replacing the vendored copy -- upstream drift broke the vendored
	# equality assert on 2026-12-09 (run 48190588199) and would keep
	# breaking it. Generation + assertions: feed must contain both
	# keys, overlay must be exactly feed-minus-two, entry count drops
	# by exactly 2, and no mounts/plugins//sbin/block string remains.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	FEED_MENU=$(find feeds -path '*luci-mod-system*menu.d/luci-mod-system.json' -type f 2>/dev/null)
	[ "$(printf '%s' "$FEED_MENU" | grep -c .)" -eq 1 ] || { echo "ERROR: expected exactly 1 luci-mod-system menu file under feeds, got: $FEED_MENU"; exit 1; }
	mkdir -p files/usr/share/luci/menu.d
	python3 - "$FEED_MENU" files/usr/share/luci/menu.d/luci-mod-system.json <<'PYEOF'
import json, sys
feed_path, overlay_path = sys.argv[1], sys.argv[2]
with open(feed_path) as f:
    feed = json.load(f)
assert 'admin/system/mounts' in feed, 'feed menu has no mounts entry (upstream changed?)'
assert 'admin/system/plugins' in feed, 'feed menu has no plugins entry (upstream changed?)'
overlay = {k: v for k, v in feed.items() if k not in ('admin/system/mounts', 'admin/system/plugins')}
assert len(overlay) == len(feed) - 2, 'overlay count %d != feed %d - 2' % (len(overlay), len(feed))
with open(overlay_path, 'w') as f:
    json.dump(overlay, f, indent='\t')
    f.write('\n')
# Re-read what was written and verify it, not just the in-memory dict.
with open(overlay_path) as f:
    written = json.load(f)
assert written == overlay, 'written overlay != generated overlay'
blob = open(overlay_path, 'rb').read()
assert b'mounts' not in blob and b'/sbin/block' not in blob and b'plugins' not in blob, 'overlay still mentions mounts, plugins or /sbin/block'
print('menu overlay generated OK: feed %d entries -> overlay %d, mounts + plugins + /sbin/block gone' % (len(feed), len(overlay)))
PYEOF
	[ -f files/usr/share/luci/menu.d/luci-mod-system.json ] || { echo "ERROR: generated menu overlay missing from tree files/"; exit 1; }
	fi # end AX6000-only menu overlay

	# LED night-off timer + default timezone (2026-11-19, user request)
	# -- AX6000 (qualcommax) ONLY. Bake the LED scripts/crontab and
	# first-boot scripts into the image via the standard buildroot
	# files/ overlay (same mechanism as the mounts menu fix above).
	# files/ is copied into the target rootfs after package files.
	# No credentials here: the LED scripts only write LED brightness
	# nodes, the crontab only schedules them, 99-set-timezone only
	# sets timezone/zonename (the build default is now CST-8 too),
	# and 99-firstboot-init is a safety net that fixes the LAN to
	# 192.168.2.5 (AP mode) + hostname to ax6000 + LAN gateway/DNS +
	# DHCP ignore + WAN to DHCP, only if they are
	# somehow still at router-mode defaults; it exits without
	# touching anything when settings were preserved. x86_64
	# (main router) has no such LED
	# nodes and its timezone is already set via config, so this whole
	# block is skipped there to keep the image identical to the
	# current one.
	# Fail fast if any vendored file is missing or its content drifts.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	mkdir -p files/root files/etc/crontabs files/etc/uci-defaults files/etc/config
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/root/led-night.sh" files/root/led-night.sh
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/root/led-day.sh" files/root/led-day.sh
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/crontabs/root" files/etc/crontabs/root
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/uci-defaults/99-set-timezone" files/etc/uci-defaults/99-set-timezone
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/uci-defaults/99-firstboot-init" files/etc/uci-defaults/99-firstboot-init
	# (2026-11-25 v5) dnsmasq default-upstream fallback: 223.5.5.5 +
	# 223.6.6.6 as plain-DNS upstreams so foreign domains still resolve
	# when DoH (or the main router's DNS) is dead -- the 2026-11-25
	# main-router root cause (apple.com/google.com timeout -> iPhone
	# captive check fails -> WiFi drops). No per-domain lines touched.
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/uci-defaults/99-dns-fallback" files/etc/uci-defaults/99-dns-fallback
	# Roaming (2026-12-02): 802.11r/k/v uci-defaults + usteer band-steering
	# config. 99-roaming enforces the roaming options at first boot (covers
	# a sysupgrade that preserves the old wireless config); the static
	# wireless file above already has them baked in.
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/uci-defaults/99-roaming" files/etc/uci-defaults/99-roaming
	# No-kick (2026-12-02): max_inactivity=315360000 (10y) + disassoc_low_ack=0
	# on every wifi-iface at first boot, so idle clients are never kicked.
	# NEVER max_inactivity=0 (0-second timeout = instant kick, 2026-12-02
	# AX6000 outage); the script carries a fail-closed grep for it below.
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/uci-defaults/99-wifi-no-kick" files/etc/uci-defaults/99-wifi-no-kick
	# Defaults-off (2026-12-02; v10: miniupnpd/etherwake/openclash
	# autostart OFF, preserved v8 openclash config reset to enable=0 +
	# small_flash_memory=0, rc.local hook cleanup for v8 upgrades)
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/uci-defaults/99-defaults-off" files/etc/uci-defaults/99-defaults-off
	# Tailscale last state (2026-12-05): first-boot script that restores
	# the Tailscale boot state from /etc/config/tailscale
	# settings.enabled (recorded by the panel Start/Stop actions).
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/uci-defaults/99-tailscale-last-state" files/etc/uci-defaults/99-tailscale-last-state
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/config/usteer" files/etc/config/usteer
	# LuCI status patch (2026-12-03 v3): System table Temperature + CPU
	# frequency rows (upstream Master has neither; the 24.10 rows came
	# from ImmortalWrt autocore, which this image does not ship).
	# The JS reads via the ubus object luci.sysinfo getTempFreq (rpcd
	# ucode, root-side readfile); the old fs RPC path is abandoned --
	# this rpcd build's file.read refuses all session calls (verified
	# 2026-12-03, UBUS_STATUS_PERMISSION_DENIED). The ACL grants the
	# luci.sysinfo method; the file path grants are kept harmlessly.
	mkdir -p files/www/luci-static/resources/view/status/include files/usr/share/rpcd/acl.d files/usr/share/rpcd/ucode
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/www/luci-static/resources/view/status/include/10_system.js" files/www/luci-static/resources/view/status/include/10_system.js
	# Memory "Used" patch (2026-12-04 v6): upstream Used is total - free,
	# which counts reclaimable page cache as used (~94% on this 512MB
	# box). Patched to total - available (~62%). v5 MISSED this cp
	# (only 10_system.js was copied), so v5 shipped upstream's file.
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/www/luci-static/resources/view/status/include/20_memory.js" files/www/luci-static/resources/view/status/include/20_memory.js
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/usr/share/rpcd/acl.d/luci-mod-status-temp-cpufreq.json" files/usr/share/rpcd/acl.d/luci-mod-status-temp-cpufreq.json
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/usr/share/rpcd/ucode/luci.sysinfo" files/usr/share/rpcd/ucode/luci.sysinfo
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/uci-defaults/99-rpcd-acl-reload" files/etc/uci-defaults/99-rpcd-acl-reload
	# Static wireless (psk2, NO key -- password entered in LuCI after flashing).
	# (2026-11-21: the disabled-by-default WARP WireGuard interface and the
	# pbr split-tunnel config + China-list user file were removed with
	# WireGuard/pbr -- AX6000 is a pure AP now.)
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/config/wireless" files/etc/config/wireless
	chmod 755 files/root/led-night.sh files/root/led-day.sh files/etc/uci-defaults/99-set-timezone files/etc/uci-defaults/99-firstboot-init files/etc/uci-defaults/99-dns-fallback files/etc/uci-defaults/99-roaming files/etc/uci-defaults/99-wifi-no-kick files/etc/uci-defaults/99-defaults-off files/etc/uci-defaults/99-tailscale-last-state files/etc/uci-defaults/99-rpcd-acl-reload
	for f in root/led-night.sh root/led-day.sh etc/crontabs/root etc/uci-defaults/99-set-timezone etc/uci-defaults/99-firstboot-init etc/uci-defaults/99-dns-fallback etc/uci-defaults/99-roaming etc/uci-defaults/99-wifi-no-kick etc/uci-defaults/99-defaults-off etc/uci-defaults/99-tailscale-last-state etc/uci-defaults/99-rpcd-acl-reload etc/config/usteer etc/config/wireless www/luci-static/resources/view/status/include/10_system.js www/luci-static/resources/view/status/include/20_memory.js usr/share/rpcd/acl.d/luci-mod-status-temp-cpufreq.json usr/share/rpcd/ucode/luci.sysinfo; do
		[ -f "files/$f" ] || { echo "ERROR: LED/timezone overlay missing from tree files/: $f"; exit 1; }
	done
	[ -x files/root/led-night.sh ] || { echo "ERROR: led-night.sh not executable in tree files/"; exit 1; }
	[ -x files/root/led-day.sh ] || { echo "ERROR: led-day.sh not executable in tree files/"; exit 1; }
	[ -x files/etc/uci-defaults/99-set-timezone ] || { echo "ERROR: 99-set-timezone not executable in tree files/"; exit 1; }
	[ -x files/etc/uci-defaults/99-firstboot-init ] || { echo "ERROR: 99-firstboot-init not executable in tree files/"; exit 1; }
	[ -x files/etc/uci-defaults/99-dns-fallback ] || { echo "ERROR: 99-dns-fallback not executable in tree files/"; exit 1; }
	[ -x files/etc/uci-defaults/99-tailscale-last-state ] || { echo "ERROR: 99-tailscale-last-state not executable in tree files/"; exit 1; }
	sh -n files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state fails shell syntax check"; exit 1; }
	grep -q "settings.enabled" files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state missing settings.enabled read"; exit 1; }
	grep -q "/etc/init.d/tailscale disable" files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state missing disable path"; exit 1; }
	[ "$(wc -l < files/root/led-night.sh)" -eq 7 ] || { echo "ERROR: led-night.sh line count changed (expected 7)"; exit 1; }
	[ "$(wc -l < files/root/led-day.sh)" -eq 2 ] || { echo "ERROR: led-day.sh line count changed (expected 2)"; exit 1; }
	[ "$(wc -l < files/etc/crontabs/root)" -eq 2 ] || { echo "ERROR: crontab line count changed (expected 2: LED night/day only, 04:00 sub-refresh removed 2026-12-02)"; exit 1; }
	grep -Fq "0 22 * * * /root/led-night.sh" files/etc/crontabs/root || { echo "ERROR: crontab missing 22:00 night line"; exit 1; }
	grep -Fq "0 7 * * * /root/led-day.sh" files/etc/crontabs/root || { echo "ERROR: crontab missing 07:00 day line"; exit 1; }
	grep -q "blue:power" files/root/led-night.sh || { echo "ERROR: led-night.sh missing blue:power"; exit 1; }
	grep -q "blue:power" files/root/led-day.sh || { echo "ERROR: led-day.sh missing blue:power"; exit 1; }
	grep -q "timezone='CST-8'" files/etc/uci-defaults/99-set-timezone || { echo "ERROR: timezone script missing CST-8"; exit 1; }
	grep -q "zonename='Asia/Shanghai'" files/etc/uci-defaults/99-set-timezone || { echo "ERROR: timezone script missing Asia/Shanghai"; exit 1; }
	grep -q "uci commit system" files/etc/uci-defaults/99-set-timezone || { echo "ERROR: timezone script missing uci commit"; exit 1; }
	grep -q "192.168.2.5" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init missing AP LAN 192.168.2.5"; exit 1; }
	grep -Fq "network.lan.gateway='192.168.2.1'" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init missing LAN gateway 192.168.2.1"; exit 1; }
	grep -Fq "network.lan.dns='192.168.2.1'" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init missing LAN DNS 192.168.2.1"; exit 1; }
	grep -Fq "dhcp.lan.ignore='1'" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init missing DHCP ignore=1"; exit 1; }
	! grep -q "proto='pppoe'" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init must not set WAN PPPoE (AP mode)"; exit 1; }
	! grep -q "network.wan.username='" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init must not set a WAN username"; exit 1; }
	! grep -q "network.wan.password='" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init must not set a WAN password"; exit 1; }
	! grep -q "192.168.2.209" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init still contains old LAN 192.168.2.209"; exit 1; }
	grep -q "hostname='ax6000'" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init missing hostname ax6000"; exit 1; }
	grep -Fq '"$LAN_IP" = "192.168.2.1"' files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init missing router-LAN guard (LAN 192.168.2.1)"; exit 1; }
	grep -q "rm -f /overlay/sysupgrade.tgz" files/etc/uci-defaults/99-firstboot-init || { echo "ERROR: firstboot-init missing sysupgrade.tgz cleanup"; exit 1; }
	grep -Fq "223.5.5.5" files/etc/uci-defaults/99-dns-fallback || { echo "ERROR: 99-dns-fallback missing 223.5.5.5"; exit 1; }
	grep -Fq "223.6.6.6" files/etc/uci-defaults/99-dns-fallback || { echo "ERROR: 99-dns-fallback missing 223.6.6.6"; exit 1; }
	grep -Fq "uci commit dhcp" files/etc/uci-defaults/99-dns-fallback || { echo "ERROR: 99-dns-fallback missing uci commit dhcp"; exit 1; }
	sh -n files/etc/uci-defaults/99-dns-fallback || { echo "ERROR: 99-dns-fallback fails shell syntax check"; exit 1; }
	# Roaming (2026-12-02): 99-roaming + usteer config content checks.
	grep -q "ieee80211r" files/etc/uci-defaults/99-roaming || { echo "ERROR: 99-roaming missing ieee80211r"; exit 1; }
	sh -n files/etc/uci-defaults/99-roaming || { echo "ERROR: 99-roaming fails shell syntax check"; exit 1; }
	# No-kick (2026-12-02): 10-year max_inactivity + disassoc_low_ack=0.
	grep -q "max_inactivity=315360000" files/etc/uci-defaults/99-wifi-no-kick || { echo "ERROR: 99-wifi-no-kick missing max_inactivity=315360000"; exit 1; }
	grep -q "disassoc_low_ack=0" files/etc/uci-defaults/99-wifi-no-kick || { echo "ERROR: 99-wifi-no-kick missing disassoc_low_ack=0"; exit 1; }
	! grep -q "max_inactivity=0" files/etc/uci-defaults/99-wifi-no-kick || { echo "ERROR: 99-wifi-no-kick must never set max_inactivity=0 (instant kick)"; exit 1; }
	sh -n files/etc/uci-defaults/99-wifi-no-kick || { echo "ERROR: 99-wifi-no-kick fails shell syntax check"; exit 1; }
	# Defaults-off (v10): miniupnpd/etherwake/openclash autostart OFF;
	# the v8 rc.local OpenClash hook cleanup must be present, and a
	# preserved v8 config must be reset to enable=0 +
	# small_flash_memory=0 (ROM core). Anchored greps: comment lines
	# mentioning these strings must not satisfy the gates.
	grep -q "OpenClash small-flash core in tmp" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off missing rc.local hook cleanup (v10)"; exit 1; }
	grep -q "^for svc in miniupnpd etherwake openclash autoreboot ttyd; do$" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off does not disable openclash/autoreboot/ttyd init (v11 default-off)"; exit 1; }
	grep -qF 'cp "/rom/etc/openclash/$geo" "/etc/openclash/$geo"' files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off missing Geo symlink repair (v11)"; exit 1; }
	grep -q "^[[:space:]]*uci -q set openclash.config.enable='0'$" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off missing openclash enable=0 reset (v10)"; exit 1; }
	grep -q "^[[:space:]]*uci -q set openclash.config.small_flash_memory='0'$" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off missing small_flash_memory=0 reset (v10 ROM core)"; exit 1; }
	grep -q "miniupnpd" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off missing miniupnpd"; exit 1; }
	grep -q "etherwake" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off missing etherwake"; exit 1; }
	sh -n files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off fails shell syntax check"; exit 1; }
	sh -n files/etc/uci-defaults/99-rpcd-acl-reload || { echo "ERROR: 99-rpcd-acl-reload fails shell syntax check"; exit 1; }
	grep -Fq "list ssid_list 'AX6000'" files/etc/config/usteer || { echo "ERROR: usteer config missing ssid_list AX6000"; exit 1; }
	grep -q "option enabled '1'" files/etc/config/usteer || { echo "ERROR: usteer config missing enabled=1"; exit 1; }
	# LuCI status patch (2026-12-03 v3): Temperature + CPU frequency rows
	# now read via the luci.sysinfo ubus object (file RPC abandoned).
	grep -q "CPU frequency" files/www/luci-static/resources/view/status/include/10_system.js || { echo "ERROR: 10_system.js missing CPU frequency row"; exit 1; }
	grep -q "scaling_cur_freq" files/www/luci-static/resources/view/status/include/10_system.js || { echo "ERROR: 10_system.js missing scaling_cur_freq"; exit 1; }
	grep -q "thermal_zone" files/www/luci-static/resources/view/status/include/10_system.js || { echo "ERROR: 10_system.js missing thermal_zone"; exit 1; }
	grep -q "luci.sysinfo" files/www/luci-static/resources/view/status/include/10_system.js || { echo "ERROR: 10_system.js missing luci.sysinfo call"; exit 1; }
	grep -q "getTempFreq" files/www/luci-static/resources/view/status/include/10_system.js || { echo "ERROR: 10_system.js missing getTempFreq call"; exit 1; }
	# Memory patch gate (2026-12-04 v6): the patched file computes Used
	# as mem.total-mem.available (minified, no spaces). Upstream has only
	# mem.total-mem.free here. Grep the literal minified expression, NOT
	# "total-available" (that string never appears in the file -- the
	# 0.4.2 gate text was wrong about the spelling, v6 fixes it).
	grep -q "mem.total-mem.available" files/www/luci-static/resources/view/status/include/20_memory.js || { echo "ERROR: 20_memory.js missing mem.total-mem.available patch (upstream file shipped?)"; exit 1; }
	# Tailscale simple panel gate (v9: synced to 3000T 0.5.0-r6 --
	# stopped-state UI, login tri-state + guard, last-IP persistence,
	# status cache writer, keep.d). AX6000 adaptations gated here:
	# LAN_ROUTE 192.168.2.0/24, NO --accept-routes (AP shares the LAN
	# with the main router), --accept-dns=false kept, set_contains
	# exact nft match kept, persist_boot_state kept.
	for pf in luasrc/controller/tailscale-simple.lua luasrc/view/tailscale-simple/overview.htm root/etc/init.d/tailscale-lan-filter root/usr/bin/tailscale-status-cache root/lib/upgrade/keep.d/luci-app-tailscale-simple; do
		[ -f "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/$pf" ] || { echo "ERROR: tailscale-simple package missing $pf"; exit 1; }
	done
	grep -q "^PKG_VERSION:=0.5.0$" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/Makefile" || { echo "ERROR: tailscale-simple Makefile is not 0.5.0"; exit 1; }
	grep -q "^PKG_RELEASE:=6$" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/Makefile" || { echo "ERROR: tailscale-simple Makefile is not r6"; exit 1; }
	grep -q "ts_lan_filter" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/root/etc/init.d/tailscale-lan-filter" || { echo "ERROR: tailscale-lan-filter init missing ts_lan_filter table"; exit 1; }
	grep -q 'local LAN_ROUTE = "192.168.2.0/24"' "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua" || { echo "ERROR: tailscale-simple LAN_ROUTE is not 192.168.2.0/24 (AX6000)"; exit 1; }
	if grep -q "192.168.3.0/24" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/root/etc/init.d/tailscale-lan-filter"; then echo "ERROR: tailscale-simple still carries 3000T LAN 192.168.3.0/24"; exit 1; fi
	if grep -q -- "--accept-routes" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm"; then echo "ERROR: tailscale-simple must not use --accept-routes on AX6000 (AP, same LAN as main router)"; exit 1; fi
	grep -q -- "--accept-dns=false" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua" || { echo "ERROR: tailscale-simple missing --accept-dns=false"; exit 1; }
	grep -q "set_contains" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua" || { echo "ERROR: tailscale-simple missing set_contains exact nft match"; exit 1; }
	grep -q "persist_boot_state" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua" || { echo "ERROR: tailscale-simple missing persist_boot_state"; exit 1; }
	grep -qx "/etc/tailscale-lan-blocked" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/root/lib/upgrade/keep.d/luci-app-tailscale-simple" || { echo "ERROR: tailscale-simple keep.d missing lan-blocked"; exit 1; }
	grep -qx "/etc/tailscale-simple-last-state" "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/root/lib/upgrade/keep.d/luci-app-tailscale-simple" || { echo "ERROR: tailscale-simple keep.d missing last-state"; exit 1; }
	sh -n "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple/root/usr/bin/tailscale-status-cache" || { echo "ERROR: tailscale-status-cache fails shell syntax check"; exit 1; }
	# Panel copy into the build tree (v7 F-TS fix: gating repo files
	# alone shipped an image with no panel at all).
	cp -a "$GITHUB_WORKSPACE/package/luci-app-tailscale-simple" package/luci-app-tailscale-simple
	for pf in luasrc/controller/tailscale-simple.lua luasrc/view/tailscale-simple/overview.htm root/etc/init.d/tailscale-lan-filter root/usr/bin/tailscale-status-cache root/lib/upgrade/keep.d/luci-app-tailscale-simple; do
		[ -f "package/luci-app-tailscale-simple/$pf" ] || { echo "ERROR: tailscale-simple $pf missing from build tree"; exit 1; }
	done
	[ -f package/luci-app-tailscale-simple/Makefile ] || { echo "ERROR: tailscale-simple Makefile missing from build tree"; exit 1; }
	python3 -c "import json; json.load(open('files/usr/share/rpcd/acl.d/luci-mod-status-temp-cpufreq.json'))" || { echo "ERROR: temp-cpufreq ACL is not valid JSON"; exit 1; }
	grep -q "scaling_cur_freq" files/usr/share/rpcd/acl.d/luci-mod-status-temp-cpufreq.json || { echo "ERROR: temp-cpufreq ACL missing scaling_cur_freq"; exit 1; }
	grep -q "luci.sysinfo" files/usr/share/rpcd/acl.d/luci-mod-status-temp-cpufreq.json || { echo "ERROR: temp-cpufreq ACL missing luci.sysinfo grant"; exit 1; }
	grep -q "luci.sysinfo" files/usr/share/rpcd/ucode/luci.sysinfo || { echo "ERROR: luci.sysinfo missing object name"; exit 1; }
	grep -q "getTempFreq" files/usr/share/rpcd/ucode/luci.sysinfo || { echo "ERROR: luci.sysinfo missing getTempFreq method"; exit 1; }
	grep -q "readfile" files/usr/share/rpcd/ucode/luci.sysinfo || { echo "ERROR: luci.sysinfo missing readfile import"; exit 1; }
	grep -Fq 'return { "luci.sysinfo": methods }' files/usr/share/rpcd/ucode/luci.sysinfo || { echo "ERROR: luci.sysinfo missing return statement"; exit 1; }
	# NTP (2026-12-02): the three China servers must be in 99-set-timezone.
	grep -q "ntp.tencent.com" files/etc/uci-defaults/99-set-timezone || { echo "ERROR: 99-set-timezone missing NTP ntp.tencent.com"; exit 1; }
	grep -q "ntp1.aliyun.com" files/etc/uci-defaults/99-set-timezone || { echo "ERROR: 99-set-timezone missing NTP ntp1.aliyun.com"; exit 1; }
	grep -q "ntp.ntsc.ac.cn" files/etc/uci-defaults/99-set-timezone || { echo "ERROR: 99-set-timezone missing NTP ntp.ntsc.ac.cn"; exit 1; }
	# Static wireless: ONE shared SSID 'AX6000' on all three radios
	# (2026-12-02: merged from '5G-36'/'2.4G'/'5G-149' so 802.11r +
	# usteer work across bands), channels 36/11/149, psk2, NO key line,
	# 802.11r/k/v options baked in (also enforced by 99-roaming).
	grep -q "option ssid 'AX6000'" files/etc/config/wireless || { echo "ERROR: wireless missing SSID AX6000"; exit 1; }
	[ "$(grep -c "option ssid 'AX6000'" files/etc/config/wireless)" -eq 3 ] || { echo "ERROR: wireless must have SSID AX6000 on all 3 radios"; exit 1; }
	! grep -q "option ssid '5G-36'\|option ssid '2.4G'\|option ssid '5G-149'" files/etc/config/wireless || { echo "ERROR: wireless still has per-radio SSID"; exit 1; }
	grep -q "option channel '36'" files/etc/config/wireless || { echo "ERROR: wireless missing channel 36"; exit 1; }
	grep -q "option channel '11'" files/etc/config/wireless || { echo "ERROR: wireless missing channel 11"; exit 1; }
	grep -q "option channel '149'" files/etc/config/wireless || { echo "ERROR: wireless missing channel 149"; exit 1; }
	grep -q "option encryption 'psk2'" files/etc/config/wireless || { echo "ERROR: wireless missing psk2"; exit 1; }
	grep -q "option ieee80211r '1'" files/etc/config/wireless || { echo "ERROR: wireless missing ieee80211r"; exit 1; }
	grep -q "option mobility_domain '3b58'" files/etc/config/wireless || { echo "ERROR: wireless missing mobility_domain 3b58"; exit 1; }
	grep -q "option bss_transition '1'" files/etc/config/wireless || { echo "ERROR: wireless missing bss_transition"; exit 1; }
	! grep -q "option key" files/etc/config/wireless || { echo "ERROR: wireless contains a key line (password must never enter firmware)"; exit 1; }
	echo "LED/timezone overlay check OK: 6 files in tree files/, scripts executable, content verified"
	fi # end AX6000-only LED/timezone overlay

	# hostapd patch: BSS Max Idle Period floor (2026-12-03) -- AX6000
	# (qualcommax) ONLY. hostapd adopts the client-advertised BSS Max
	# Idle Period and lets it override the AP-wide ap_max_inactivity,
	# so clients advertising a short period (~270 units = ~277 s) are
	# deauthenticated ~281 s after association even with
	# ap_max_inactivity=315360000 in the running config (OpenWrt issue
	# #25416, hostap list 2026-09-26). The patch floors the adopted
	# value at ap_max_inactivity in ap_handle_timer() and ap_sta_add()
	# (src/ap/sta_info.c), so the client value can only extend the
	# timeout, never shorten it. skip_inactivity_poll=1 does NOT fix
	# this (it only skips the nullfunc poll grace step; the timer
	# still fires at the adopted value, and the station is
	# disconnected directly with even less chance to recover).
	# The patch was verified against hostapd 96e58eab (2026-12-03, the
	# NSS tree's current pin; re-verified 2026-12-13 after the tree
	# moved from 831364bf: clean git-apply on the pristine source and
	# clean patch dry-run after the tree's own 281 patches, hunks at
	# offset +215/+245 in sta_info.c). Originally verified against
	# 831364bf (2026-08-07, the
	# version pinned by the kuncy7 openwrt-nss-edma tree): generated
	# from that exact source and dry-run verified to apply cleanly
	# with -p1. NOTE: in 831364bf+ the association-time site lives in
	# ap_sta_add() (ap_sta_alloc was renamed upstream between
	# 5ace39b0 and 831364bf); the logic is the same site. Fail fast if
	# the source moves, so a silent hostapd bump never ships an
	# unpatched or broken build. Patch number 9999: the NSS tree's
	# hostapd patches now go up to 999 (991-999 added 2026-12, 993
	# touches sta_info.c), so 9999 applies after all of them.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	HOSTAPD_MK="package/network/services/hostapd/Makefile"
	[ -f "$HOSTAPD_MK" ] || { echo "ERROR: hostapd Makefile missing: $HOSTAPD_MK"; exit 1; }
	grep -q "PKG_SOURCE_VERSION:=96e58eab7e597c0e4ba5cc5a931df9b4b20057e6" "$HOSTAPD_MK" || { echo "ERROR: hostapd source version moved (expected 96e58eab 2026-12-03); the inactivity-floor patch must be re-verified against the new source"; exit 1; }
	HOSTAPD_PATCH_DIR="package/network/services/hostapd/patches"
	[ -d "$HOSTAPD_PATCH_DIR" ] || { echo "ERROR: hostapd patches dir missing: $HOSTAPD_PATCH_DIR"; exit 1; }
	cp "$GITHUB_WORKSPACE/Patches-ax6000/9999-ap-never-disconnect-sooner-than-ap_max_inactivity.patch" "$HOSTAPD_PATCH_DIR/" || { echo "ERROR: hostapd floor patch copy failed"; exit 1; }
	[ -s "$HOSTAPD_PATCH_DIR/9999-ap-never-disconnect-sooner-than-ap_max_inactivity.patch" ] || { echo "ERROR: hostapd floor patch missing/empty after copy"; exit 1; }
	grep -q "Never disconnect a station sooner than the AP-wide" "$HOSTAPD_PATCH_DIR/9999-ap-never-disconnect-sooner-than-ap_max_inactivity.patch" || { echo "ERROR: hostapd floor patch content wrong"; exit 1; }
	grep -q "adopted < max_inactivity" "$HOSTAPD_PATCH_DIR/9999-ap-never-disconnect-sooner-than-ap_max_inactivity.patch" || { echo "ERROR: hostapd floor patch missing floor logic"; exit 1; }
	echo "hostapd OK: inactivity-floor patch 9999 in $HOSTAPD_PATCH_DIR (source 96e58eab verified)"
	fi # end AX6000-only hostapd inactivity-floor patch

	# Build defaults: LAN 192.168.2.5 + hostname ax6000 + timezone
	# CST-8 (2026-11-23 fixed firmware) -- AX6000 (qualcommax) ONLY.
	# The build default LAN was 192.168.2.1 (collides with the main
	# router; .5 only came from the one-shot 99-firstboot-init) and
	# the build default timezone was GMT0/UTC with hostname OpenWrt.
	# Bake the production values into config_generate itself so a
	# factory reset comes up at .5 / ax6000 / CST-8 without relying
	# on any first-boot script (99-firstboot-init + 99-set-timezone
	# stay as safety nets). The framework's Default_IP sed (which
	# replaces 192.168.1.1 with Default_IP) runs independently and
	# does not touch these lines; Tempoary_IP/HOSTNAME workflow
	# inputs still override when supplied. Fail fast if the NSS
	# tree's config_generate drifts.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	CG_FILE="package/base-files/files/bin/config_generate"
	[ -f "$CG_FILE" ] || { echo "ERROR: config_generate missing from tree: $CG_FILE"; exit 1; }
	grep -qF "set system.@system[-1].timezone='GMT0'" "$CG_FILE" || { echo "ERROR: config_generate timezone default changed (expected GMT0)"; exit 1; }
	grep -qF "set system.@system[-1].zonename='UTC'" "$CG_FILE" || { echo "ERROR: config_generate zonename default changed (expected UTC)"; exit 1; }
	# Hostname may ALREADY be ax6000 here: Firmware_Diy_Main runs BEFORE
	# this block and applies the workflow's Tempoary_HOSTNAME=ax6000 first
	# (run 45086622364, job log 10035). Accept either state; the sed below
	# is a no-op when it is already ax6000.
	(grep -qF "set system.@system[-1].hostname='OpenWrt'" "$CG_FILE" || grep -qF "set system.@system[-1].hostname='ax6000'" "$CG_FILE") || { echo "ERROR: config_generate hostname default changed (expected OpenWrt or ax6000)"; exit 1; }
	sed -i "s/set system.@system\[-1\].timezone='GMT0'/set system.@system[-1].timezone='CST-8'/" "$CG_FILE"
	sed -i "s/set system.@system\[-1\].zonename='UTC'/set system.@system[-1].zonename='Asia\/Shanghai'/" "$CG_FILE"
	sed -i "s/set system.@system\[-1\].hostname='OpenWrt'/set system.@system[-1].hostname='ax6000'/" "$CG_FILE"
	grep -qF "set system.@system[-1].timezone='CST-8'" "$CG_FILE" || { echo "ERROR: config_generate timezone=CST-8 did not apply"; exit 1; }
	grep -qF "set system.@system[-1].zonename='Asia/Shanghai'" "$CG_FILE" || { echo "ERROR: config_generate zonename=Asia/Shanghai did not apply"; exit 1; }
	grep -qF "set system.@system[-1].hostname='ax6000'" "$CG_FILE" || { echo "ERROR: config_generate hostname=ax6000 did not apply"; exit 1; }
	if grep -qF "timezone='GMT0'" "$CG_FILE"; then echo "ERROR: config_generate still contains GMT0"; exit 1; fi
	if grep -qF "zonename='UTC'" "$CG_FILE"; then echo "ERROR: config_generate still contains zonename UTC"; exit 1; fi
	echo "config_generate defaults OK: LAN via Default_IP, hostname ax6000, timezone CST-8 / Asia/Shanghai"
	fi # end AX6000-only build defaults (config_generate)

	# sysupgrade backup + leftover cleanup -- AX6000 (qualcommax) ONLY.
	# (a) /etc/sysupgrade.conf + narrowed keep.d lists: OpenClash
	#     (v10, 3000T v12.9 user-data list, NO core/ NO Geo; generation
	#     source patched in the clone block above), HomeProxy
	#     (config/certs/direct+proxy lists, NO ruleset/), sing-box
	#     (config + config.json, NO whole dir), autoreboot/ttyd/
	#     etherwake (config file only). The image keep.d copies pin the
	#     exact lists. The v8 zz-fix/tmpcore hooks stay deleted.
	# (b) /etc/init.d/sysupgrade-cleanup (+ rc.d symlink): delete
	#     /overlay/sysupgrade.tgz on EVERY boot (NAND sysupgrade leaves
	#     the backup tarball in rootfs_data and never deletes it).
	# (c) ath11k calibration files (per-device, SHA-pinned below).
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	mkdir -p files/etc files/etc/init.d files/etc/rc.d files/lib/upgrade/keep.d
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/sysupgrade.conf" files/etc/sysupgrade.conf
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/etc/init.d/sysupgrade-cleanup" files/etc/init.d/sysupgrade-cleanup
	for kd in luci-app-openclash luci-app-homeproxy sing-box luci-app-autoreboot ttyd etherwake; do
		cp -a "$GITHUB_WORKSPACE/Files-ax6000/lib/upgrade/keep.d/$kd" "files/lib/upgrade/keep.d/$kd"
		[ -f "files/lib/upgrade/keep.d/$kd" ] || { echo "ERROR: keep.d/$kd missing from tree files/"; exit 1; }
	done
	ln -sf ../init.d/sysupgrade-cleanup files/etc/rc.d/S99sysupgrade-cleanup
	chmod 755 files/etc/init.d/sysupgrade-cleanup
	[ -f files/etc/sysupgrade.conf ] || { echo "ERROR: sysupgrade.conf missing from tree files/"; exit 1; }
	[ -f files/etc/init.d/sysupgrade-cleanup ] || { echo "ERROR: sysupgrade-cleanup init missing from tree files/"; exit 1; }
	[ -x files/etc/init.d/sysupgrade-cleanup ] || { echo "ERROR: sysupgrade-cleanup init not executable in tree files/"; exit 1; }
	[ -L files/etc/rc.d/S99sysupgrade-cleanup ] || { echo "ERROR: S99sysupgrade-cleanup is not a symlink in tree files/"; exit 1; }
	[ "$(readlink files/etc/rc.d/S99sysupgrade-cleanup)" = "../init.d/sysupgrade-cleanup" ] || { echo "ERROR: S99sysupgrade-cleanup symlink target wrong"; exit 1; }
	grep -q "^/etc/config/tailscale$" files/etc/sysupgrade.conf || { echo "ERROR: sysupgrade.conf missing /etc/config/tailscale"; exit 1; }
	grep -q "^/etc/sing-box/config.json$" files/etc/sysupgrade.conf || { echo "ERROR: sysupgrade.conf missing /etc/sing-box/config.json"; exit 1; }
	grep -q "^/etc/config/homeproxy$" files/etc/sysupgrade.conf || { echo "ERROR: sysupgrade.conf missing /etc/config/homeproxy"; exit 1; }
	grep -qxF "/etc/openclash/config/*.yaml" files/etc/sysupgrade.conf || { echo "ERROR: sysupgrade.conf missing /etc/openclash/config/*.yaml (v10)"; exit 1; }
	if grep -qx "/etc/openclash/" files/etc/sysupgrade.conf; then echo "ERROR: sysupgrade.conf lists bare /etc/openclash/ whole dir (v10)"; exit 1; fi
	if grep -qx "/etc/openclash/config/" files/etc/sysupgrade.conf; then echo "ERROR: sysupgrade.conf lists bare /etc/openclash/config/ dir, use the *.yaml glob (v10)"; exit 1; fi
	cat > /tmp/keepd-openclash-expected <<'KEEPEOF'
/etc/openclash/config/
/etc/openclash/custom/
/etc/openclash/history/
/etc/openclash/overwrite/
/etc/openclash/rule_provider/
/etc/openclash/proxy_provider/
/etc/openclash/china_ip_route.ipset
/etc/openclash/china_ip6_route.ipset
/etc/openclash/*.yaml
/etc/openclash/*.yml
KEEPEOF
	diff -u /tmp/keepd-openclash-expected files/lib/upgrade/keep.d/luci-app-openclash || { echo "ERROR: keep.d/luci-app-openclash differs from narrowed list (v10)"; exit 1; }
	if grep -v '^#' files/lib/upgrade/keep.d/luci-app-openclash | grep -q "core/clash_meta\|Country.mmdb\|GeoIP.dat\|GeoSite.dat"; then echo "ERROR: keep.d/luci-app-openclash lists core/Geo (v10)"; exit 1; fi
	cat > /tmp/keepd-homeproxy-expected <<'KEEPEOF'
/etc/config/homeproxy
/etc/homeproxy/certs/
/etc/homeproxy/resources/direct_list.txt
/etc/homeproxy/resources/proxy_list.txt
KEEPEOF
	diff -u /tmp/keepd-homeproxy-expected files/lib/upgrade/keep.d/luci-app-homeproxy || { echo "ERROR: keep.d/luci-app-homeproxy differs from narrowed list (v9)"; exit 1; }
	cat > /tmp/keepd-singbox-expected <<'KEEPEOF'
/etc/config/sing-box
/etc/sing-box/config.json
KEEPEOF
	diff -u /tmp/keepd-singbox-expected files/lib/upgrade/keep.d/sing-box || { echo "ERROR: keep.d/sing-box differs from narrowed list (v9)"; exit 1; }
	for kd in luci-app-autoreboot:/etc/config/autoreboot ttyd:/etc/config/ttyd etherwake:/etc/config/etherwake; do
		kd_name="${kd%%:*}"; kd_path="${kd#*:}"
		[ "$(cat "files/lib/upgrade/keep.d/$kd_name")" = "$kd_path" ] || { echo "ERROR: keep.d/$kd_name is not exactly $kd_path (v9)"; exit 1; }
	done
	grep -q "rm -f /overlay/sysupgrade.tgz" files/etc/init.d/sysupgrade-cleanup || { echo "ERROR: sysupgrade-cleanup missing rm /overlay/sysupgrade.tgz"; exit 1; }
	grep -q "^START=99$" files/etc/init.d/sysupgrade-cleanup || { echo "ERROR: sysupgrade-cleanup missing START=99"; exit 1; }
	sh -n files/etc/init.d/sysupgrade-cleanup || { echo "ERROR: sysupgrade-cleanup fails shell syntax check"; exit 1; }
	echo "sysupgrade backup+cleanup check OK: sysupgrade.conf + narrowed keep.d (openclash/homeproxy/sing-box/autoreboot/ttyd/etherwake) + cleanup init + rc.d symlink in tree files/"
	# ath11k WiFi calibration (2026-11-29 AP build) -- AX6000
	# (qualcommax) ONLY: bake the two calibration files from the
	# live box into the image so WiFi comes up even if the files
	# are not regenerated at boot. 131,072 B each, SHA256-verified.
	mkdir -p files/lib/firmware/ath11k/IPQ5018/hw1.0 files/lib/firmware/ath11k/QCN9074/hw1.0
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/lib/firmware/ath11k/IPQ5018/hw1.0/cal-ahb-c000000.wifi.bin" files/lib/firmware/ath11k/IPQ5018/hw1.0/cal-ahb-c000000.wifi.bin
	cp -a "$GITHUB_WORKSPACE/Files-ax6000/lib/firmware/ath11k/QCN9074/hw1.0/cal-pci-0000:01:00.0.bin" files/lib/firmware/ath11k/QCN9074/hw1.0/cal-pci-0000:01:00.0.bin
	[ "$(stat -c%s files/lib/firmware/ath11k/IPQ5018/hw1.0/cal-ahb-c000000.wifi.bin)" -eq 131072 ] || { echo "ERROR: IPQ5018 cal file size changed (expected 131072)"; exit 1; }
	[ "$(stat -c%s files/lib/firmware/ath11k/QCN9074/hw1.0/cal-pci-0000:01:00.0.bin)" -eq 131072 ] || { echo "ERROR: QCN9074 cal file size changed (expected 131072)"; exit 1; }
	[ "$(sha256sum files/lib/firmware/ath11k/IPQ5018/hw1.0/cal-ahb-c000000.wifi.bin | cut -d' ' -f1)" = "35876654e265d82a5d08e335593e85de380ff2a3283361a6369763adcf269ec1" ] || { echo "ERROR: IPQ5018 cal file SHA256 mismatch"; exit 1; }
	[ "$(sha256sum files/lib/firmware/ath11k/QCN9074/hw1.0/cal-pci-0000:01:00.0.bin | cut -d' ' -f1)" = "4bf9681943ec711be3a9bdbb9362f3e5a1a47dd9969bd7fde11868f9ac9a3977" ] || { echo "ERROR: QCN9074 cal file SHA256 mismatch"; exit 1; }
	echo "ath11k calibration check OK: 2 files in tree files/, 131072 B each, SHA256 verified"
	fi # end AX6000-only sysupgrade backup+cleanup + ath11k calibration

	# libwebsockets pin to 4.3.3 (2026-12-01) -- AX6000 (qualcommax)
	# ONLY: ttyd 1.7.7 + libwebsockets 5.1.0 exits ~20ms after
	# "Listening on port: 7681" (clean exit 0, zero errors; reproduced
	# 6x on the live AP 2026-12-01 07:38-07:43, independent of startup
	# method / -i / -W / log level). Upstream evidence: libwebsockets
	# 5.0.0 is documented to break ttyd (ALT Linux errata ALT-PU-2026-17585:
	# "broke ttyd package, possibly others"), and the official ttyd 1.7.7
	# release binary shipped against libwebsockets 4.3.3 (ttyd#1456).
	# Pin the feed Makefile back to 4.3.3 (hash verified three ways:
	# two codeload URL forms + the feed's own 4.3.3-era Makefile at
	# openwrt/packages commit feb64a05; SOVERSION 19 confirmed in the
	# 4.3.3 CMakeLists). Only ttyd consumes libwebsockets in this
	# image (apk db: libwebsockets-full23 + ttyd + luci-app-ttyd),
	# so the downgrade affects nothing else. The 5.1.0 Makefile is
	# kept as the base (GCC 15 workaround + DISABLE_WERROR stay);
	# the two 5.x-only CMake options (LWS_ROLE_QUIC, LWS_WITH_HTTP3)
	# do not exist in 4.3.3 and CMake ignores unknown -D vars.
	# CMake 4 compat (2026-12-01, run 46554275522): 4.3.3's
	# CMakeLists.txt:25 is cmake_minimum_required(VERSION 2.8.12)
	# and OpenWrt master now builds with host CMake 4.x, which
	# removed < 3.5 compat ("Configuring incomplete" at the
	# .configured step). Fix is the flag CMake itself prescribes:
	# -DCMAKE_POLICY_VERSION_MINIMUM=3.5 via CMAKE_OPTIONS (it
	# reaches the configure command line like the other -D vars;
	# verified locally with real CMake 4.4.5 + real 4.3.3 source:
	# configure fails without it, completes and builds
	# libwebsockets.so with it).
	# Reverting is deleting this block.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	LWS_MK="feeds/packages/libs/libwebsockets/Makefile"
	[ -f "$LWS_MK" ] || { echo "ERROR: libwebsockets feed Makefile missing: $LWS_MK"; exit 1; }
	# v9 recheck (2026-12-13): upstream feed still ships libwebsockets
	# 5.1.0 + ttyd 1.7.7 (verified via GitHub API), so the pin stays.
	echo "libwebsockets feed version before pin: $(grep -m1 '^PKG_VERSION:=' "$LWS_MK")"
	echo "ttyd feed version: $(grep -m1 '^PKG_VERSION:=' feeds/packages/utils/ttyd/Makefile 2>/dev/null || echo unknown)" 
	sed -i 's/^PKG_VERSION:=.*/PKG_VERSION:=4.3.3/' "$LWS_MK"
	sed -i 's/^PKG_HASH:=.*/PKG_HASH:=6fd33527b410a37ebc91bb64ca51bdabab12b076bc99d153d7c5dd405e4bdf90/' "$LWS_MK"
	sed -i 's/^[[:space:]]*ABI_VERSION:=.*/  ABI_VERSION:=19/' "$LWS_MK"
	sed -i '/^CMAKE_OPTIONS += -DDISABLE_WERROR=ON$/a CMAKE_OPTIONS += -DCMAKE_POLICY_VERSION_MINIMUM=3.5' "$LWS_MK"
	grep -q "^PKG_VERSION:=4.3.3$" "$LWS_MK" || { echo "ERROR: libwebsockets pin failed (PKG_VERSION)"; exit 1; }
	grep -q "^PKG_HASH:=6fd33527b410a37ebc91bb64ca51bdabab12b076bc99d153d7c5dd405e4bdf90$" "$LWS_MK" || { echo "ERROR: libwebsockets pin failed (PKG_HASH)"; exit 1; }
	grep -q "ABI_VERSION:=19" "$LWS_MK" || { echo "ERROR: libwebsockets pin failed (ABI_VERSION)"; exit 1; }
	grep -q "CMAKE_POLICY_VERSION_MINIMUM=3.5" "$LWS_MK" || { echo "ERROR: libwebsockets CMake 4 compat flag missing"; exit 1; }
	echo "libwebsockets pin OK: 4.3.3 (ABI 19) for ttyd 1.7.7"
	fi # end AX6000-only libwebsockets 4.3.3 pin


	# ttyd default OFF (2026-12-13 v9, same as 3000T v12.12) -- AX6000
	# (qualcommax) ONLY: the feed ttyd config ships no enable option and
	# the init defaults enable=1, so the web terminal autostarted in v8.
	# Patch the feed default to enable '0'; interface stays '@lan' (LAN
	# only, never WAN) and command stays '/bin/login' (root password
	# required). User enables it in LuCI Services -> Terminal.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	TTYD_CONF="feeds/packages/utils/ttyd/files/ttyd.config"
	[ -f "$TTYD_CONF" ] || { echo "ERROR: ttyd default config missing: $TTYD_CONF"; exit 1; }
	python3 - "$TTYD_CONF" <<'PYEOF' || { echo "ERROR: ttyd default-off patch failed"; exit 1; }
import sys
path = sys.argv[1]
src = open(path).read()
assert "option enable" not in src, 'ttyd config already has enable option (feed changed, re-verify default)'
anchor = "config ttyd\n"
assert src.count(anchor) == 1, 'ttyd config anchor count != 1'
open(path, 'w').write(src.replace(anchor, anchor + "\toption enable '0'\n"))
print('ttyd default-off patch OK')
PYEOF
	grep -q "option enable '0'" "$TTYD_CONF" || { echo "ERROR: ttyd default enable=0 missing after patch (v9)"; exit 1; }
	grep -q "option interface '@lan'" "$TTYD_CONF" || { echo "ERROR: ttyd interface is not @lan (v9 LAN-only)"; exit 1; }
	grep -q "option command '/bin/login'" "$TTYD_CONF" || { echo "ERROR: ttyd command is not /bin/login (v9 password login)"; exit 1; }
	TTYD_INIT="feeds/packages/utils/ttyd/files/ttyd.init"
	grep -q "'enable:bool:1'" "$TTYD_INIT" || { echo "ERROR: ttyd init enable default anchor moved (re-verify default-off logic)"; exit 1; }
	grep -q '\[ "$enable" = 0 \] && return 1' "$TTYD_INIT" || { echo "ERROR: ttyd init does not honor enable=0 (v9)"; exit 1; }
	echo "ttyd OK: default OFF, @lan, /bin/login (v9)"
	fi # end AX6000-only ttyd default-off

	# OpenClash Meta core bake-in (v10, 2026-12-14) -- AX6000
	# (qualcommax) ONLY: bake the mihomo binary into the image at
	# /etc/openclash/core/clash_meta (the path the init uses with
	# small_flash_memory='0') so OpenClash works out of the box from
	# /rom -- no /tmp copy, no rc.local hook, no kernel-restore init
	# (the v8 hook stack stays deleted). Source: the SAME permanent
	# release asset the 3000T v12.13 build bakes (mihomo v1.19.34,
	# 57,344,126 B, SHA256 022da41e...; asset liveness + streaming
	# SHA re-verified 2026-12-14). The v8 pin (Prerelease-Alpha
	# alpha-8800161) is dead -- upstream prunes the rolling alpha
	# release and it 404s (verified 2026-12-14) -- so it is NOT
	# restored; a permanent asset also cannot be pruned under us.
	# Space (recomputed 2026-12-14): v9 factory 344 PEB + OpenClash
	# stack (~195 PEB: core xz ~13.7MB + GeoSite 10.4MB + ruby/UI)
	# = ~539 PEB < 652 cap, overlay spare ~113 PEB (~13.7MiB). The
	# 57MB core can never live in that overlay, hence ROM + chown
	# guard + narrowed keep.d; core updates ride firmware updates
	# (same as 3000T), manual UI core update would not fit overlay.
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	mkdir -p files/etc/openclash/core
	curl -fsSL -o files/etc/openclash/core/clash_meta https://github.com/aliporcins/AutoBuild-Actions/releases/download/ax3000t-112m-clean-assets/clash_meta || { echo "ERROR: clash_meta download failed (release asset ax3000t-112m-clean-assets/clash_meta)"; exit 1; }
	chmod 755 files/etc/openclash/core/clash_meta
	[ -f files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta missing from tree files/ (v10)"; exit 1; }
	[ ! -L files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta must be a real file, not a symlink (v10)"; exit 1; }
	[ -x files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta not executable in tree files/ (v10)"; exit 1; }
	[ "$(stat -c%s files/etc/openclash/core/clash_meta)" -eq 57344126 ] || { echo "ERROR: clash_meta size changed (expected 57344126)"; exit 1; }
	echo "022da41e03ce70641a2f50c485b4f69ade8f1c7aeeece2cf1ec45c614a029441  files/etc/openclash/core/clash_meta" | sha256sum -c - || { echo "ERROR: clash_meta SHA256 mismatch (v10)"; exit 1; }
	file files/etc/openclash/core/clash_meta | grep -q "ARM aarch64" || { echo "ERROR: clash_meta is not ARM aarch64 ELF (v10)"; exit 1; }
	file files/etc/openclash/core/clash_meta | grep -q "ELF 64-bit" || { echo "ERROR: clash_meta is not 64-bit ELF (v10)"; exit 1; }
	grep -aq "v1.19.34" files/etc/openclash/core/clash_meta || { echo "ERROR: clash_meta version string mismatch (expected v1.19.34)"; exit 1; }
	echo "Meta core check OK: clash_meta v1.19.34 57344126 B, aarch64 ELF, SHA256 verified, ROM-baked (v10)"
	fi # end AX6000-only mihomo arm64 core (v10)
	
	# v10 dual-proxy gates (2026-12-14): BOTH proxies selected
	# (OpenClash + sing-box-tiny/HomeProxy), full sing-box absent, and
	# the v8 hook stack (tmpcore/zz-fix/kernel-restore, small_flash=1,
	# rc.local cp lines) must NOT return. A silent defconfig drop or a
	# hook re-appearance fails the build instead of shipping quietly.
	# BEGIN v10 dual-proxy gates (fixture-extractable)
	if grep -q "^CONFIG_TARGET_qualcommax=y" .config 2>/dev/null; then
	for pkg in luci-app-openclash sing-box-tiny luci-app-homeproxy luci-i18n-homeproxy-zh-cn; do
		grep -q "^CONFIG_PACKAGE_${pkg}=y" .config || { echo "ERROR: .config missing CONFIG_PACKAGE_${pkg}=y (v10 dual proxy)"; exit 1; }
	done
	if grep -q "^CONFIG_PACKAGE_sing-box=y" .config; then echo "ERROR: full sing-box selected in AX6000 seed (v10 ships sing-box-tiny only)"; exit 1; fi
	for gone in etc/uci-defaults/zz-openclash-tmpcore etc/uci-defaults/zz-fix-openclash-keepd etc/init.d/clash-kernel-restore; do
		[ ! -e "files/$gone" ] || { echo "ERROR: files/$gone present in overlay (v8 hook stack must stay deleted, v10)"; exit 1; }
	done
	[ -f files/lib/upgrade/keep.d/luci-app-openclash ] || { echo "ERROR: narrowed keep.d/luci-app-openclash missing from overlay (v10)"; exit 1; }
	[ -x files/etc/openclash/core/clash_meta ] || { echo "ERROR: ROM clash_meta missing from overlay (v10)"; exit 1; }
	if [ -f files/etc/rc.local ] && grep -v '^[[:space:]]*#' files/etc/rc.local | grep -q "openclash\|clash_meta\|small_flash"; then echo "ERROR: rc.local overlay carries OpenClash hook lines (v10)"; exit 1; fi
	if grep -rq "small_flash_memory='1'\|small_flash_memory=\"1\"" files/etc/uci-defaults/ 2>/dev/null; then echo "ERROR: uci-defaults set small_flash_memory=1 (v10 ROM core)"; exit 1; fi
	echo "v10 gates OK: openclash+sing-box-tiny+homeproxy selected, ROM core present, no v8 hooks/small_flash (v10)"
	fi # end AX6000-only v10 dual-proxy gates
	# END v10 dual-proxy gates

	# pbr stop/start nft residue fix (2026-11-21, main-router next build).
	# ROOT CAUSE (verified on the live main router 2026-11-21): pbr
	# 1.2.2's stop_service() only deletes the ruleset file
	# (/usr/share/nftables.d/ruleset-post/30-pbr.nft) and cleans the
	# ip rules/routing tables -- it leaves the LIVE pbr chains, mark
	# chains and sets in the fw4 table. The next start's `nft -c -f`
	# validation then fails on `add chain` (chain already exists), so
	# a stop/start cycle used to require a full reboot (14:57 restart
	# hung 8 min and was killed; LuCI stop/start only recovered after
	# a whole-router reboot). Fix: on stop, flush/delete the live nft
	# objects AND reload fw4 (the file is gone, so fw4 rebuilds the
	# tables without any pbr state); on start, also clean the marking
	# chains before rebuilding. Gated on pbr being selected, and the
	# patch fails fast if upstream pbr changes the anchor lines.
	if grep -q "^CONFIG_PACKAGE_pbr=y" .config 2>/dev/null; then
	PBR_INIT="feeds/packages/net/pbr/files/etc/init.d/pbr"
	[ -f "$PBR_INIT" ] || { echo "ERROR: pbr init script missing from feeds: $PBR_INIT"; exit 1; }
	python3 - "$PBR_INIT" <<'PYEOF'
import sys
path = sys.argv[1]
src = open(path).read()
# Patch A (stop_service): extend cleanup to the live nft objects.
old_a = "\tif nft_file 'delete' 'main' && \\\n\t\tcleanup 'main_table' 'rt_tables' && \\\n\t\tip route flush cache; then\n\t\toutput_okn\n\telse\n\t\toutput_failn\n\tfi\n\tunset ifaceMark"
new_a = "\tif nft_file 'delete' 'main' && \\\n\t\tcleanup 'main_table' 'rt_tables' 'main_chains' 'marking_chains' 'sets' && \\\n\t\tip route flush cache; then\n\t\toutput_okn\n\telse\n\t\toutput_failn\n\tfi\n\t# The ruleset file is gone, so a fw4 reload rebuilds the tables\n\t# without any pbr chains/sets/jump rules. Without this, the live\n\t# pbr chains survive the stop and the next start's `nft -c -f`\n\t# validation fails on `add chain` (chain already exists) -- this\n\t# is why a stop/start cycle used to require a full reboot.\n\t# (2026-11-21: pbr stop/start nft residue root cause.)\n\t! nft_file 'exists' 'main' && fw4 -q reload >/dev/null 2>&1\n\tunset ifaceMark"
assert src.count(old_a) == 1, 'pbr stop_service anchor not found exactly once (upstream changed?)'
src = src.replace(old_a, new_a)
# Patch B (start_service on_start/on_reload): also clean marking chains.
old_b = "\t\t\tcleanup 'main_table' 'rt_tables' 'main_chains' 'sets'"
new_b = "\t\t\tcleanup 'main_table' 'rt_tables' 'main_chains' 'marking_chains' 'sets'"
assert src.count(old_b) == 1, 'pbr start_service anchor not found exactly once (upstream changed?)'
src = src.replace(old_b, new_b)
open(path, 'w').write(src)
print('pbr init patch OK: stop flushes nft objects + fw4 reload, start cleans marking chains')
PYEOF
	grep -q "cleanup 'main_table' 'rt_tables' 'main_chains' 'marking_chains' 'sets'" "$PBR_INIT" || { echo "ERROR: pbr init patch did not apply (stop)"; exit 1; }
	grep -q "! nft_file 'exists' 'main' && fw4 -q reload" "$PBR_INIT" || { echo "ERROR: pbr init patch did not apply (fw4 reload)"; exit 1; }
	sh -n "$PBR_INIT" || { echo "ERROR: patched pbr init fails shell syntax check"; exit 1; }
	echo "pbr nft cleanup check OK: init patched, syntax valid"
	fi # end pbr nft cleanup fix

	# nlbwmon rmem_max (2026-11-21, main-router next build) -- x86_64
	# ONLY. Bake the sysctl fix into the image via a uci-defaults
	# script (same method as the live-router runtime fix, which was
	# verified 2026-11-21: 3 minutes with zero errors after the
	# change). Without this, a reflash loses the runtime fix in
	# /etc/sysctl.conf and nlbwmon goes back to logging
	# "Netlink receive failure: Out of memory" every minute.
	if grep -q "^CONFIG_TARGET_x86_64=y" .config 2>/dev/null; then
	mkdir -p files/etc/uci-defaults
	cp -a "$GITHUB_WORKSPACE/Files-x86_64/etc/uci-defaults/99-nlbwmon-sysctl" files/etc/uci-defaults/99-nlbwmon-sysctl
	[ -f files/etc/uci-defaults/99-nlbwmon-sysctl ] || { echo "ERROR: 99-nlbwmon-sysctl missing from tree files/"; exit 1; }
	chmod 755 files/etc/uci-defaults/99-nlbwmon-sysctl
	[ -x files/etc/uci-defaults/99-nlbwmon-sysctl ] || { echo "ERROR: 99-nlbwmon-sysctl not executable in tree files/"; exit 1; }
	grep -q "net.core.rmem_max=2097152" files/etc/uci-defaults/99-nlbwmon-sysctl || { echo "ERROR: 99-nlbwmon-sysctl missing rmem_max=2097152"; exit 1; }
	sh -n files/etc/uci-defaults/99-nlbwmon-sysctl || { echo "ERROR: 99-nlbwmon-sysctl fails shell syntax check"; exit 1; }
	echo "nlbwmon sysctl check OK: 99-nlbwmon-sysctl in tree files/, executable, rmem_max=2097152"
	fi # end x86_64-only nlbwmon sysctl

	# OpenClash Meta core (2026-11-21, main-router next build) -- x86_64
	# (amd64) ONLY. Same role as the AX6000 arm64 block above, but the
	# amd64 binary (the arm64 binary cannot run on x86_64). Bake the
	# mihomo binary into the image so OpenClash works out of the box
	# instead of downloading the core on first run (the current
	# production firmware has alpha-gbc76c13, 16,021,484 B, fetched by
	# the panel; this build moves to the latest Prerelease-Alpha).
	# Source: MetaCubeX/mihomo Prerelease-Alpha 100ff73 linux-amd64.
	# The binary is NOT vendored in the repo (62M is too large for the
	# git-data API push; it is fetched here like the other externals).
	# Fail fast if the download, the .gz hash, the size, the arch, or
	# the binary hash does not match. Space: x86_64 rootfs is 1024M,
	# the 62M binary xz-compresses to ~14M, so it fits easily.
	# Gated on x86_64 specifically (NOT merely "not qualcommax", so
	# no ARM target gets an amd64 binary by mistake).
	if grep -q "^CONFIG_TARGET_x86_64=y" .config 2>/dev/null; then
	mkdir -p files/etc/openclash/core
	MIHOMO_URL="https://github.com/MetaCubeX/mihomo/releases/download/Prerelease-Alpha/mihomo-linux-amd64-alpha-100ff73.gz"
	MIHOMO_GZ_SHA256="a7b29487a5c68404e3e89e8d9634700d24415c0f0381eda6aa53363600aa2d32"
	curl -fsSL -o mihomo-linux-amd64-alpha-100ff73.gz "$MIHOMO_URL" || { echo "ERROR: mihomo amd64 download failed"; exit 1; }
	echo "$MIHOMO_GZ_SHA256  mihomo-linux-amd64-alpha-100ff73.gz" | sha256sum -c - || { echo "ERROR: mihomo amd64 .gz SHA256 mismatch"; exit 1; }
	gzip -dc mihomo-linux-amd64-alpha-100ff73.gz > files/etc/openclash/core/clash_meta || { echo "ERROR: mihomo amd64 gunzip failed"; exit 1; }
	chmod 755 files/etc/openclash/core/clash_meta
	rm -f mihomo-linux-amd64-alpha-100ff73.gz
	[ -f files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta amd64 missing from tree files/"; exit 1; }
	[ -x files/etc/openclash/core/clash_meta ] || { echo "ERROR: clash_meta amd64 not executable in tree files/"; exit 1; }
	[ "$(wc -c < files/etc/openclash/core/clash_meta)" -eq 61890686 ] || { echo "ERROR: clash_meta amd64 size changed (expected 61890686)"; exit 1; }
	echo "ffc9faaf465d2a6ce4c2672bc782de7c1be87bb0bf5836d167c28c163d4dcca8  files/etc/openclash/core/clash_meta" | sha256sum -c - || { echo "ERROR: clash_meta amd64 SHA256 mismatch"; exit 1; }
	file files/etc/openclash/core/clash_meta | grep -q "x86-64" || { echo "ERROR: clash_meta amd64 is not x86-64 ELF"; exit 1; }
	file files/etc/openclash/core/clash_meta | grep -q "ELF 64-bit" || { echo "ERROR: clash_meta amd64 is not 64-bit ELF"; exit 1; }
	echo "Meta core amd64 check OK: clash_meta 61890686 B, x86-64 ELF, SHA256 verified"
	fi # end x86_64-only mihomo amd64 core
}
