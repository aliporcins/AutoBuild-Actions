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
#   1. Clone the two packages that are NOT in any official feed, at pinned
#      commits (same pins as the verified AX6000 DiyScript):
#      luci-app-openclash (vernesong/OpenClash e553e82),
#      luci-app-ramfree (sbwml 54dc42d). luci-app-autoreboot was REMOVED
#      in v11.5 (user decision 2026-12-07 10:22): its clone block is gone
#      and reverse gates below fail the build if it survives anywhere.
#      Slimming round 2 (2026-12-07 10:47, user decision): ttyd +
#      libwebsockets-full, luci-app-package-manager, usteer, umdns,
#      v2ray-geoip + v2ray-geosite are REMOVED (see Configs header for
#      reasons); reverse gates below fail the build if any survives.
#      (bash was in the original removal list but is RESTORED in v11.5
#      run 5: luci-app-openclash DEPENDS on +bash and 12/25 of its
#      scripts are #!/bin/bash -- see v115-evidence/REPORT.md.)
#   2. Write the new 112m DTS + insert the filogic.mk device definition,
#      with grep verification at every step.
#   3. Verify platform.sh sends the new compatible down the DEFAULT NAND
#      upgrade path (kernel -> kernel volume, rootfs -> rootfs volume),
#      NOT the FIT (fit_do_upgrade) branch.
#   4. Copy the Files-ax3000t-112m/ overlay into the tree files/ and
#      fail-fast on every key file.
#   5. Download the two large binaries at build time (never vendored in
#      git) and verify tarball/.gz SHA256 + extracted size + SHA256 +
#      aarch64 ELF: mihomo v1.19.34, tailscale 1.104.7 static (v4; the
#      24.10 feed ships 1.80.3 and its Go is 1.23, while 1.104.x needs
#      Go 1.27, so the daemon cannot be built from source in this tree
#      -- the official static binary is installed over the feed binary
#      via files/, same pattern). sing-box was REMOVED in v11.5
#      (Clash-only, user decision 2026-12-07): no sing-box binary,
#      panel, config, geo data or cron may ship in this image.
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
# of these packages (openclash 0.47.156, ramfree 26.315.10333),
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

# ---------------------------------------------------------------- 1b. OpenClash content patches (v11.7)
# Patch the pinned clone in package/luci-app-openclash BEFORE
# overwrite_feed_copy, so the fixes propagate to the feed copies too.
# All three patches fail fast on anchor drift (the tree is pinned, so a
# count mismatch means the pinned commit changed under us).
OC_ROOT="package/luci-app-openclash/root"

# (item 6) overwrite/default: align [General] with IPv6 direction A
# (Clash takes over IPv6): IPV6_ENABLE/IPV6_DNS/CHINA_IP6_ROUTE 0 -> 1,
# EN_MODE fake-ip-mix -> fake-ip. The v11.6 baked image has no
# config_overwrite section, so the module is inert until enabled -- this
# only removes the trap (deep audit B§4.4). Anchored sed: ^KEY = 0$
# (commented #KEY lines must not match).
OW_DEF="$OC_ROOT/etc/openclash/overwrite/default"
[ -f "$OW_DEF" ] || { echo "ERROR: OpenClash overwrite/default missing (pinned tree moved?)"; exit 1; }
sed -i 's/^IPV6_ENABLE = 0$/IPV6_ENABLE = 1/' "$OW_DEF"
sed -i 's/^IPV6_DNS = 0$/IPV6_DNS = 1/' "$OW_DEF"
sed -i 's/^CHINA_IP6_ROUTE = 0$/CHINA_IP6_ROUTE = 1/' "$OW_DEF"
sed -i 's/^EN_MODE = fake-ip-mix$/EN_MODE = fake-ip/' "$OW_DEF"
grep -q '^IPV6_ENABLE = 1$' "$OW_DEF" || { echo "ERROR: overwrite/default IPV6_ENABLE not 1 after patch"; exit 1; }
grep -q '^IPV6_DNS = 1$' "$OW_DEF" || { echo "ERROR: overwrite/default IPV6_DNS not 1 after patch"; exit 1; }
grep -q '^CHINA_IP6_ROUTE = 1$' "$OW_DEF" || { echo "ERROR: overwrite/default CHINA_IP6_ROUTE not 1 after patch"; exit 1; }
grep -q '^EN_MODE = fake-ip$' "$OW_DEF" || { echo "ERROR: overwrite/default EN_MODE not fake-ip after patch"; exit 1; }
echo "openclash overwrite/default OK: direction A (IPv6 on, EN_MODE fake-ip)"

# (item 9) default.yaml: drop the `- geosite:fakeip-filter` reference
# (upstream template bug -- Loyalsoldier geosite has no such category;
# fy.yaml never triggers it, so removal only removes a future trap).
DEF_YAML="$OC_ROOT/usr/share/openclash/res/default.yaml"
[ -f "$DEF_YAML" ] || { echo "ERROR: OpenClash default.yaml missing (pinned tree moved?)"; exit 1; }
python3 - "$DEF_YAML" <<'PYEOF' || { echo "ERROR: default.yaml fakeip-filter patch failed"; exit 1; }
import sys
path = sys.argv[1]
src = open(path).read()
needle = '    - geosite:fakeip-filter\n'
assert src.count(needle) == 1, 'fakeip-filter line count != 1 (expected exactly 1)'
open(path, 'w').write(src.replace(needle, ''))
print('default.yaml patch OK')
PYEOF
! grep -q 'geosite:fakeip-filter' "$DEF_YAML" || { echo "ERROR: default.yaml still references geosite:fakeip-filter after patch"; exit 1; }
echo "openclash default.yaml OK: fakeip-filter reference removed"

# (item 10) openclash_geo.sh: GeoSite updates must refuse files over
# 3MB (baked is 4,356,022 B; upstream full is ~10MB) so a panel "update"
# can no longer silently replace the baked version with the full one.
# New elif sits between the min-size check and the success branch, and
# only fires for type=geosite (GeoIP/ASN/MMDB updates are unaffected).
GEO_SH="$OC_ROOT/usr/share/openclash/openclash_geo.sh"
[ -f "$GEO_SH" ] || { echo "ERROR: openclash_geo.sh missing (pinned tree moved?)"; exit 1; }
python3 - "$GEO_SH" <<'PYEOF' || { echo "ERROR: openclash_geo.sh GeoSite size-gate patch failed"; exit 1; }
import sys
path = sys.argv[1]
src = open(path).read()
anchor = '''      elif [ $(du -b "/tmp/$tmpfile" 2>/dev/null | awk '{print $1}' || echo "$min_size") -lt "$min_size" ]; then
         LOG_OUT "【$name】Download Failed: File Size Too Small, Abort Update..."
         rm -rf "/tmp/$tmpfile"
'''
assert src.count(anchor) == 1, 'openclash_geo.sh min-size elif block count != 1'
gate = anchor + '''      elif [ "$type" = "geosite" ] && [ $(du -b "/tmp/$tmpfile" 2>/dev/null | awk '{print $1}' || echo "$min_size") -gt 3145728 ]; then
         LOG_OUT "【$name】Download Failed: GeoSite.dat too large (> 3MB, baked is 4,356,022 B) -- refusing to replace the baked version..."
         rm -rf "/tmp/$tmpfile"
'''
src = src.replace(anchor, gate, 1)
open(path, 'w').write(src)
print('openclash_geo.sh patch OK')
PYEOF
grep -q '3145728' "$GEO_SH" || { echo "ERROR: openclash_geo.sh GeoSite size gate missing after patch"; exit 1; }
echo "openclash_geo.sh OK: GeoSite size gate (3MB) added"

# (item 11) status.js: autoOpenGuide() must respect oc_guide_done (v12.1).
# The new-user guide auto-opens on every UI visit while the core is
# reported missing, and it never checks oc_guide_done (set to '1' by
# Guide.close() when the user clicks Skip) -- so "跳过引导" does not stop
# it (live-proven 2026-12-09: the 2/6 guide reappeared on every UI open
# even after Clash was running). One-line fix, mirroring the bubble
# logic at status.js:3406 which does check oc_guide_done.
# Note: the panel JS is NOT in this repo's Files- tree -- it ships from
# the pinned upstream OpenClash clone, so it is patched here at build
# time, same pattern as items 9/10 above. Fail fast on anchor drift.
STATUS_JS="$OC_ROOT/www/luci-static/resources/openclash/js/status.js"
[ -f "$STATUS_JS" ] || { echo "ERROR: OpenClash status.js missing (pinned tree moved?)"; exit 1; }
python3 - "$STATUS_JS" <<'PYEOF' || { echo "ERROR: status.js autoOpenGuide patch failed"; exit 1; }
import sys
path = sys.argv[1]
src = open(path).read()
anchor = '''    function autoOpenGuide() {
        if (autoGuideChecked || coreMissing !== true || !ConfigFileManager.configListLoaded) return;
        autoGuideChecked = true;
        if (localStorage.getItem('oc_guide_autostart') === '0') return;
        openGuide(ConfigFileManager.configList.length > 0);
    }
'''
assert src.count(anchor) == 1, 'autoOpenGuide anchor count != 1 (expected exactly 1)'
fixed = anchor.replace("        if (localStorage.getItem('oc_guide_autostart') === '0') return;\n",
                       "        if (localStorage.getItem('oc_guide_done') === '1') return;\n        if (localStorage.getItem('oc_guide_autostart') === '0') return;\n", 1)
src = src.replace(anchor, fixed, 1)
open(path, 'w').write(src)
print('status.js patch OK')
PYEOF
grep -q "localStorage.getItem('oc_guide_done') === '1') return;" "$STATUS_JS" || { echo "ERROR: status.js autoOpenGuide patch missing after patch"; exit 1; }
echo "openclash status.js OK: autoOpenGuide respects oc_guide_done (v12.1)"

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

# Autoreboot REMOVED in v11.5 (user decision 2026-12-07 10:22: the LuCI
# "定时重启" page renders empty and the user asked to drop it). Reverse
# gate: the seed .config must not request it (the clone block that used
# to live here is deleted, so a stray CONFIG line would silently ship
# the feed's autoreboot instead of failing loudly).
if grep -q "^CONFIG_PACKAGE_luci-app-autoreboot=y" .config; then echo "ERROR: luci-app-autoreboot must not be requested in v11.5 (removed 2026-12-07)"; exit 1; fi
[ ! -d package/luci-app-autoreboot ] || { echo "ERROR: package/luci-app-autoreboot must not exist in v11.5"; exit 1; }

# Slimming round 2 (2026-12-07 10:47, user decision): ttyd (+
# libwebsockets-full), luci-app-package-manager, usteer, umdns,
# v2ray-geoip + v2ray-geosite are REMOVED from the seed .config. Reverse
# gate: any of them requested must fail the build instead of silently
# shipping the feed package. (v2ray-geoip/geosite were only used by
# sing-box, removed in v11.5; nothing reads /usr/share/v2ray/ now.)
# (bash was in the original list but is RESTORED in v11.5 run 5:
# luci-app-openclash DEPENDS on +bash -- see v115-evidence/REPORT.md.)
for pkg in ttyd luci-app-ttyd luci-i18n-ttyd-zh-cn libwebsockets-full luci-app-package-manager luci-i18n-package-manager-zh-cn usteer umdns v2ray-geoip v2ray-geosite; do
	if grep -q "^CONFIG_PACKAGE_${pkg}=y" .config; then echo "ERROR: ${pkg} must not be requested in v11.5 (removed 2026-12-07 slimming round 2)"; exit 1; fi
done

# Slimming round 2 follow-up (run 47786218677, 2026-12-07): dropping the
# seed CONFIG_PACKAGE_luci=y line was NOT enough -- `make defconfig`
# still re-added luci-app-package-manager and the workflow's
# post-defconfig reverse gate failed the run in ~1 min. True selector,
# verified against upstream immortalwrt/immortalwrt openwrt-24.10:
# default-settings (selected in the seed) has DEPENDS:=+luci, and OpenWrt
# turns a `+dep` into a Kconfig `select`, so default-settings selects the
# `luci` collection, whose LUCI_DEPENDS (+luci-light
# +luci-app-package-manager, immortalwrt/luci openwrt-24.10
# collections/luci/Makefile) selects luci-app-package-manager. A `.config`
# `=n` cannot stop a select, so the select source itself must go.
# Dropping `+luci` here is safe: default-settings only installs
# files/99-default-settings (luci.main.lang=auto via uci, imm_init
# markers, dnsmasq log-facility, /usr/bin/ip symlink, packet steering
# for other targets) -- nothing in it needs the LuCI web UI at runtime,
# and LuCI itself still ships via luci-light + the individually listed
# mods/apps in the seed. The default-settings-chn DEPENDS line
# (+default-settings +@LUCI_LANG_zh_Hans +luci-i18n-base-zh-cn) is
# untouched: it pulls default-settings, not the luci collection.
DS_MK="package/emortal/default-settings/Makefile"
[ -f "$DS_MK" ] || { echo "ERROR: default-settings Makefile missing: $DS_MK"; exit 1; }
grep -q '^  DEPENDS:=+luci$' "$DS_MK" || { echo "ERROR: default-settings DEPENDS moved (expected '  DEPENDS:=+luci') -- re-verify upstream before patching"; exit 1; }
sed -i 's/^  DEPENDS:=+luci$/  DEPENDS:=/' "$DS_MK" || { echo "ERROR: default-settings DEPENDS patch failed"; exit 1; }
grep -q '^  DEPENDS:=$' "$DS_MK" || { echo "ERROR: default-settings DEPENDS patch did not apply"; exit 1; }
grep -q '^  DEPENDS:=+luci$' "$DS_MK" && { echo "ERROR: default-settings still selects luci after patch"; exit 1; }
echo "default-settings OK: +luci dropped from DEPENDS (run 47786218677: stops defconfig re-adding luci-app-package-manager)"

# TOTP second factor (vendored in this repo, Lua LuCI package).
# Same pattern as the AX6000 DiyScript: the repo's package/ dir is not
# the openwrt tree's package/ dir, so copy it in when selected, or make
# defconfig silently drops CONFIG_PACKAGE_luci-app-totp and the build
# ships without TOTP. The package is Lua (luci.mk + luasrc/), so it
# builds natively on ImmortalWrt 24.10; its LUCI_DEPENDS includes
# +luci-compat, which resolves on 24.10 (proven by luci-app-ramfree,
# whose DEPENDS the DiyScript patches the same way and built fine).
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
	# 0.5.0 (v11.5): cached-status panel. The controller must read the
	# cache file, never run `tailscale status --json` live on page load.
	grep -q 'PKG_VERSION:=0.5.0' package/luci-app-tailscale-simple/Makefile || { echo "ERROR: luci-app-tailscale-simple is not 0.5.0 (cached-status panel)"; exit 1; }
	grep -q 'STATUS_CACHE' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing STATUS_CACHE (cached-status panel)"; exit 1; }
	# v11.6: trim() must return a single value (outer parens). Without
	# them gsub returns (string, count) and tonumber(trim(...)) in
	# cache_age() takes the count as the number base -> panel crash
	# whenever /tmp/tailscale-status.ts exists (2026-12-08).
	grep -q 'return ((s or ""):gsub' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple trim() not single-value (v11.6 panel crash fix)"; exit 1; }
	# v11.7: nft_block/unblock must use exact (boundary) matching --
	# plain substring made 100.89.39.3 match an existing .34 and report
	# failure + roll back the state file.
	grep -q 'set_contains' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing set_contains (v11.7 nft exact match)"; exit 1; }
	! grep -q 'out:find(ip, 1, true)' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller still uses plain substring nft match (v11.7)"; exit 1; }
	# v11.7: resource display -- the cache script must write the resource
	# snapshot, the controller must read it, the view must show the section.
	grep -q 'tailscale-resource.json' "$GITHUB_WORKSPACE/Files-ax3000t-112m/usr/bin/tailscale-status-cache" || { echo "ERROR: tailscale-status-cache missing resource snapshot (v11.7)"; exit 1; }
	grep -q 'RESOURCE_CACHE' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing RESOURCE_CACHE (v11.7)"; exit 1; }
	grep -q 'read_resource' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing read_resource (v11.7)"; exit 1; }
	grep -q '资源占用' package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm || { echo "ERROR: tailscale-simple view missing resource section (v11.7)"; exit 1; }
	! grep -q 'io.popen("tailscale status --json' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller still calls tailscale status --json live"; exit 1; }
	grep -q 'admin/machines' package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm || { echo "ERROR: tailscale-simple view missing admin/machines button"; exit 1; }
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
  DEVICE_PACKAGES := kmod-mt7981-firmware mt7981-wo-firmware -luci-app-package-manager -block-mount -kmod-nf-nathelper -kmod-nf-nathelper-extra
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
# v11.5 run 5 (2026-12-07): DEVICE_PACKAGES `-pkg` entries cancel the
# upstream DEFAULT_PACKAGES.tweak selects (include/target.mk forces
# luci-app-package-manager + block-mount + kmod-nf-nathelper(+extra) back
# via Kconfig select no matter what the seed .config says -- run
# 47792058721 failed on exactly this; see v115-evidence/REPORT.md).
# Precedent in the same file: filogic.mk uses `-wpad-openssl` the same way.
grep -q 'DEVICE_PACKAGES := kmod-mt7981-firmware mt7981-wo-firmware -luci-app-package-manager -block-mount -kmod-nf-nathelper -kmod-nf-nathelper-extra' target/linux/mediatek/image/filogic.mk || { echo "ERROR: 112m DEVICE_PACKAGES missing -luci-app-package-manager exclusion"; exit 1; }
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
chmod 755 files/etc/uci-defaults/99-ax3000t-addr files/etc/uci-defaults/99-dns-fallback files/etc/uci-defaults/zz-fix-openclash-keepd files/etc/uci-defaults/zz-openclash-tmpcore files/etc/uci-defaults/99-roaming files/etc/uci-defaults/99-wifi-no-kick files/etc/uci-defaults/99-defaults-off files/etc/uci-defaults/99-tailscale-last-state files/etc/uci-defaults/99-openclash-auth-off files/etc/uci-defaults/99-zram-tune files/etc/uci-defaults/99-openclash-ipv6-a files/root/led-day.sh files/root/led-night.sh files/usr/bin/proxy-switch files/usr/bin/tailscale-status-cache files/usr/bin/resolv-guard files/usr/bin/dns-watchdog files/etc/uci-defaults/99-tailscale-access
# v11.5-clashonly: sing-box is gone (Clash-only). Reverse gates: no
# sing-box file may survive in the overlay, the tree files/ or crontab.
for f in usr/bin/sing-box etc/init.d/sing-box etc/config/sing-box lib/upgrade/keep.d/sing-box usr/lib/lua/luci/controller/sing-box.lua usr/lib/lua/luci/view/sing-box/sing-box.htm etc/sing-box/config.json etc/sing-box/geoip-cn.srs etc/sing-box/geosite-cn.srs etc/sing-box/geosite-nocn.srs etc/sing-box/sub-refresh-cron.lua etc/sing-box/sb-drift-watch.lua etc/uci-defaults/99-warp-handshake-route; do
	[ ! -e "files/$f" ] || { echo "ERROR: sing-box file must not ship in v11.5: $f"; exit 1; }
done
[ ! -L files/etc/rc.d/S99sing-box ] || { echo "ERROR: S99sing-box symlink must not ship in v11.5"; exit 1; }
# v11.5: autoreboot is gone too -- its config must not survive in the
# overlay tree (the Files-ax3000t-112m/etc/config/autoreboot default is
# deleted; the f8q8 clone block above is deleted as well).
[ ! -e "files/etc/config/autoreboot" ] || { echo "ERROR: autoreboot config must not ship in v11.5: etc/config/autoreboot"; exit 1; }
# Slimming round 2 (2026-12-07 10:47): usteer is gone too -- its config
# must not survive in the overlay tree (Files-ax3000t-112m/etc/config/usteer
# is deleted along with the package).
[ ! -e "files/etc/config/usteer" ] || { echo "ERROR: usteer config must not ship in v11.5: etc/config/usteer"; exit 1; }
for f in etc/config/openclash etc/crontabs/root etc/sysupgrade.conf etc/board.d/03_ax3000t_defaults etc/uci-defaults/99-ax3000t-addr etc/uci-defaults/99-dns-fallback etc/uci-defaults/zz-fix-openclash-keepd etc/uci-defaults/zz-openclash-tmpcore etc/uci-defaults/99-roaming etc/uci-defaults/99-wifi-no-kick etc/uci-defaults/99-defaults-off etc/uci-defaults/99-tailscale-last-state etc/uci-defaults/99-openclash-auth-off etc/uci-defaults/99-zram-tune etc/uci-defaults/99-openclash-ipv6-a lib/upgrade/keep.d/luci-app-openclash usr/share/luci/menu.d/luci-mod-system.json root/led-day.sh root/led-night.sh usr/bin/proxy-switch usr/bin/tailscale-status-cache usr/bin/resolv-guard usr/bin/dns-watchdog etc/uci-defaults/99-tailscale-access etc/openclash/GeoSite.dat etc/openclash/GeoIP.dat etc/openclash/Country.mmdb etc/openclash/china_ip_route.ipset etc/openclash/china_ip6_route.ipset; do
	[ -f "files/$f" ] || { echo "ERROR: overlay missing from tree files/: $f"; exit 1; }
done
[ -x files/usr/bin/tailscale-status-cache ] || { echo "ERROR: tailscale-status-cache not executable in tree files/"; exit 1; }
sh -n files/usr/bin/tailscale-status-cache || { echo "ERROR: tailscale-status-cache fails shell syntax check"; exit 1; }
[ -x files/usr/bin/resolv-guard ] || { echo "ERROR: resolv-guard not executable in tree files/"; exit 1; }
sh -n files/usr/bin/resolv-guard || { echo "ERROR: resolv-guard fails shell syntax check"; exit 1; }
[ -x files/usr/bin/dns-watchdog ] || { echo "ERROR: dns-watchdog not executable in tree files/"; exit 1; }
sh -n files/usr/bin/dns-watchdog || { echo "ERROR: dns-watchdog fails shell syntax check"; exit 1; }
sh -n files/etc/uci-defaults/99-openclash-auth-off || { echo "ERROR: 99-openclash-auth-off fails shell syntax check"; exit 1; }
sh -n files/etc/uci-defaults/99-zram-tune || { echo "ERROR: 99-zram-tune fails shell syntax check"; exit 1; }
sh -n files/etc/uci-defaults/99-openclash-ipv6-a || { echo "ERROR: 99-openclash-ipv6-a fails shell syntax check"; exit 1; }
# v11.6 direction A: the baked openclash config must carry the IPv6
# takeover options, and the first-boot hook must force the same values
# (covers kept-settings sysupgrades).
grep -q "option ipv6_enable '1'" files/etc/config/openclash || { echo "ERROR: openclash config missing ipv6_enable '1' (v11.6 direction A)"; exit 1; }
grep -q "option ipv6_dns '1'" files/etc/config/openclash || { echo "ERROR: openclash config missing ipv6_dns '1' (v11.6 direction A)"; exit 1; }
grep -q "option china_ip6_route '1'" files/etc/config/openclash || { echo "ERROR: openclash config missing china_ip6_route '1' (v11.6 direction A)"; exit 1; }
grep -q "openclash.config.ipv6_enable='1'" files/etc/uci-defaults/99-openclash-ipv6-a || { echo "ERROR: 99-openclash-ipv6-a missing ipv6_enable set"; exit 1; }
grep -q "openclash.config.china_ip6_route='1'" files/etc/uci-defaults/99-openclash-ipv6-a || { echo "ERROR: 99-openclash-ipv6-a missing china_ip6_route set"; exit 1; }
# v11.6 zram tuning: the hook must set zstd + 256MB.
grep -q "zram_comp_algo='zstd'" files/etc/uci-defaults/99-zram-tune || { echo "ERROR: 99-zram-tune missing zstd"; exit 1; }
grep -q "zram_size_mb='256'" files/etc/uci-defaults/99-zram-tune || { echo "ERROR: 99-zram-tune missing 256MB"; exit 1; }
# OpenClash authentication OFF by default (v11.5, 2026-12-07 09:18 live
# incident: enabled=1 injects `authentication:` into the runtime config
# and every proxied request comes back 407). The baked config must carry
# an explicit disabled authentication section, and the first-boot hook
# must force it off (covers kept-settings sysupgrades).
grep -A2 "^config authentication" files/etc/config/openclash | grep -q "option enabled '0'" || { echo "ERROR: openclash config missing disabled authentication section"; exit 1; }
grep -q "openclash.@authentication\[0\].enabled='0'" files/etc/uci-defaults/99-openclash-auth-off || { echo "ERROR: 99-openclash-auth-off missing authentication disable"; exit 1; }
for f in etc/openclash/GeoSite.dat etc/openclash/GeoIP.dat etc/openclash/Country.mmdb; do
	[ -s "files/$f" ] || { echo "ERROR: overlay file empty: $f"; exit 1; }
done
# v12.1: GeoSite.dat is the FULL 4,356,022 B version (user's file,
# SHA256 3fee9b84...), proven 2026-12-09 to load geolocation-!cn
# correctly (the 2,173,602 B slim version lacks that category, so
# masque.yaml failed to start with "list geolocation-!cn not found").
# It costs ~2MB more squashfs than the slim version, but it removes
# the dependency on the startup auto-update (which kept overwriting
# the user's file with the 11.7MB upstream full version).
[ "$(wc -c < files/etc/openclash/GeoSite.dat)" -eq 4356022 ] || { echo "ERROR: GeoSite.dat size changed (expected full 4356022)"; exit 1; }
echo "3fee9b84efce1ef142974a18b48b9b12d2cf8ccb8017dd4ec16e3906bcb7da69  files/etc/openclash/GeoSite.dat" | sha256sum -c - || { echo "ERROR: GeoSite.dat SHA256 mismatch (expected full 4.15MB)"; exit 1; }
grep -q "192.168.3.1" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing LAN 192.168.3.1"; exit 1; }
grep -q "192.168.3.1" files/etc/board.d/03_ax3000t_defaults || { echo "ERROR: board.d defaults missing LAN 192.168.3.1"; exit 1; }
# Tailscale last state (2026-12-05): sysupgrade.conf must list the
# tailscale config (carries settings.enabled), and the first-boot
# applier must be present + executable + contain the restore logic.
grep -q "^/etc/config/tailscale$" files/etc/sysupgrade.conf || { echo "ERROR: sysupgrade.conf missing /etc/config/tailscale"; exit 1; }
[ -x files/etc/uci-defaults/99-tailscale-last-state ] || { echo "ERROR: 99-tailscale-last-state not executable in tree files/"; exit 1; }
sh -n files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state fails shell syntax check"; exit 1; }
grep -q "settings.enabled" files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state missing settings.enabled read"; exit 1; }
grep -q "config_get_bool enabled settings enabled 0" files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state default must be 0 (v11.7, Tailscale off by default)"; exit 1; }
grep -q "/etc/init.d/tailscale disable" files/etc/uci-defaults/99-tailscale-last-state || { echo "ERROR: 99-tailscale-last-state missing disable path"; exit 1; }
# v11.8: Tailscale remote access on a fresh flash -- the 2026-12-08
# live fixes (tailscale0 into the lan firewall zone, dropbear no longer
# pinned to an interface) must be baked in, or a clean flash loses
# Tailscale SSH again.
[ -x files/etc/uci-defaults/99-tailscale-access ] || { echo "ERROR: 99-tailscale-access not executable in tree files/"; exit 1; }
sh -n files/etc/uci-defaults/99-tailscale-access || { echo "ERROR: 99-tailscale-access fails shell syntax check"; exit 1; }
grep -q "tailscale0" files/etc/uci-defaults/99-tailscale-access || { echo "ERROR: 99-tailscale-access missing tailscale0 zone add"; exit 1; }
grep -q "firewall.@zone" files/etc/uci-defaults/99-tailscale-access || { echo "ERROR: 99-tailscale-access missing lan zone lookup"; exit 1; }
grep -q "uci delete dropbear.main.Interface" files/etc/uci-defaults/99-tailscale-access || { echo "ERROR: 99-tailscale-access missing dropbear Interface removal"; exit 1; }
# v11.5-clashonly: sing-box is gone, so no sing-box cron line may
# survive in the baked crontab (the drift-watch and sub-refresh lines
# are dead with the binary and its helpers removed).
grep -qi "sing-box" files/etc/crontabs/root && { echo "ERROR: crontab must not contain any sing-box line in v11.5"; exit 1; }
# Tailscale status cache (0.5.0): the cron line must be present, or the
# panel has no cache to read and shows "暂无缓存" forever.
grep -Fq "*/5 * * * * /usr/bin/tailscale-status-cache" files/etc/crontabs/root || { echo "ERROR: crontab missing tailscale-status-cache line (*/5 * * * * /usr/bin/tailscale-status-cache)"; exit 1; }
# v11.7: the DNS guard is /usr/bin/resolv-guard (cron every 5 min), not
# an inline one-liner -- the v11.6 one-liner had a dangling-symlink blind
# spot ([ -L ] is true for a dangling symlink). The guard must restore
# the resolv.conf symlink, never write fixed servers into
# /etc/resolv.conf (the v11.5 fixed-servers form fought Tailscale
# directManager and caused the 2026-12-08 offline incident).
grep -Fq "*/5 * * * * /usr/bin/resolv-guard" files/etc/crontabs/root || { echo "ERROR: crontab missing resolv-guard line (*/5 * * * * /usr/bin/resolv-guard)"; exit 1; }
grep -Fq "ln -sf /tmp/resolv.conf /etc/resolv.conf" files/usr/bin/resolv-guard || { echo "ERROR: resolv-guard missing symlink restore"; exit 1; }
! grep -q "nameserver 223.5.5.5" files/etc/crontabs/root || { echo "ERROR: crontab still writes fixed DNS servers (v11.5 DNS fight form)"; exit 1; }
grep -Fq "[ -e /etc/resolv.conf ]" files/usr/bin/resolv-guard || { echo "ERROR: resolv-guard missing dangling-symlink check ([ -e /etc/resolv.conf ])"; exit 1; }
# v11.8: the dnsmasq upstream watchdog is /usr/bin/dns-watchdog (cron
# every 5 min). It repairs the 2026-12-08 live incident (OpenClash
# stopped without restoring dnsmasq: upstream stuck on the dead
# 127.0.0.1#7874 with noresolv=1, whole network dark) -- but ONLY when
# Clash is NOT running; when Clash IS running, 7874 is correct and it
# must not touch dnsmasq.
grep -Fq "*/5 * * * * /usr/bin/dns-watchdog" files/etc/crontabs/root || { echo "ERROR: crontab missing dns-watchdog line (*/5 * * * * /usr/bin/dns-watchdog)"; exit 1; }
grep -Fq "pidof clash_meta" files/usr/bin/dns-watchdog || { echo "ERROR: dns-watchdog missing Clash-running guard (pidof clash_meta)"; exit 1; }
grep -Fq "127.0.0.1#7874" files/usr/bin/dns-watchdog || { echo "ERROR: dns-watchdog missing dead-DNS detection (127.0.0.1#7874)"; exit 1; }
grep -Fq "noresolv='0'" files/usr/bin/dns-watchdog || { echo "ERROR: dns-watchdog missing noresolv restore (noresolv='0')"; exit 1; }
grep -Fq "223.5.5.5" files/usr/bin/dns-watchdog || { echo "ERROR: dns-watchdog missing fallback upstream 223.5.5.5"; exit 1; }
grep -Fq "223.6.6.6" files/usr/bin/dns-watchdog || { echo "ERROR: dns-watchdog missing fallback upstream 223.6.6.6"; exit 1; }
grep -Fq "/etc/init.d/dnsmasq restart" files/usr/bin/dns-watchdog || { echo "ERROR: dns-watchdog missing dnsmasq restart"; exit 1; }
grep -Fq "dry-run" files/usr/bin/dns-watchdog || { echo "ERROR: dns-watchdog missing dry-run mode"; exit 1; }
# OpenClash v12.0 (2026-12-09): small_flash_memory=1, Geo data in /tmp,
# core runs from /rom in place (EFFECTIVE_CORE, never moved).
# GeoSite.dat (4,356,022 B baked full, v12.1) + GeoIP.dat (16MB) +
# Country.mmdb + ipsets are baked into /rom (squashfs) and moved to /tmp
# (tmpfs) on start by do_run_file() Branch B (small_flash_memory=1), then
# symlinked from /etc -- the 33.6MB overlay cannot hold them. GeoIP.dat
# is baked in because mihomo fatals on startup when it can't download it
# ("can't initial GeoIP", cdn.jsdelivr.net reset by GFW, live-proven
# 2026-12-07 10:00). The 57MB core is NOT copied anywhere: do_run_file()
# picks EFFECTIVE_CORE (a runnable /tmp core first, else the /rom-baked
# core in place) and never moves the core dir (v12.0 fix for the v11.9
# 99% overlay, live-proven 2026-12-09).
grep -q "option small_flash_memory '1'" files/etc/config/openclash || { echo "ERROR: v12.0 baked openclash config must set small_flash_memory '1'"; exit 1; }
grep -q "uci set openclash.config.small_flash_memory='1'" files/etc/uci-defaults/zz-openclash-tmpcore || { echo "ERROR: v12.0 zz-openclash-tmpcore must set small_flash_memory='1'"; exit 1; }
grep -q "small-flash default (v12.0)" files/etc/uci-defaults/zz-openclash-tmpcore || { echo "ERROR: v12.0 zz-openclash-tmpcore missing v12.0 marker"; exit 1; }
# v12.1: the crontab merge must be idempotent (grep before append) and
# cover both DNS-guard jobs, or a kept-settings upgrade wipes them again
# (live-proven 2026-12-09 12:12, v11.9 flash).
grep -Fq "grep -Fq '/usr/bin/resolv-guard' /etc/crontabs/root" files/etc/uci-defaults/zz-openclash-tmpcore || { echo "ERROR: v12.1 zz-openclash-tmpcore missing idempotent resolv-guard merge"; exit 1; }
grep -Fq "grep -Fq '/usr/bin/dns-watchdog' /etc/crontabs/root" files/etc/uci-defaults/zz-openclash-tmpcore || { echo "ERROR: v12.1 zz-openclash-tmpcore missing idempotent dns-watchdog merge"; exit 1; }
# v12.0 gates (blocking): the hook must not contain a real copy
# command from /rom to /tmp, must not carry the old tmpcopy marker,
# and must not set small_flash_memory='0' (v11.9 direct-ROM) or
# overwrite a kept-settings value unconditionally.
# (The hook's cleanup seds mention /tmp/etc/openclash with escaped
# slashes, so they do not trip the unescaped pattern below.)
grep -q "cp -f /rom/etc/openclash" files/etc/uci-defaults/zz-openclash-tmpcore && { echo "ERROR: zz-openclash-tmpcore must not copy /rom files to /tmp"; exit 1; }
grep -q "small-flash core+data in tmp" files/etc/uci-defaults/zz-openclash-tmpcore && { echo "ERROR: zz-openclash-tmpcore still carries the old tmpcopy hook marker"; exit 1; }
grep -q "uci set openclash.config.small_flash_memory='0'" files/etc/uci-defaults/zz-openclash-tmpcore && { echo "ERROR: v12.0 zz-openclash-tmpcore must not set small_flash_memory='0' (v11.9 direct-ROM)"; exit 1; }
# Roaming (2026-12-02): 802.11r/k/v script must be in the image, and the
# factory WiFi must use one shared SSID 'AX3000T' on both bands (802.11r
# requires the same SSID on every radio). usteer was removed in v11.5
# (slimming round 2, 2026-12-07) -- its config is gone and the reverse
# gate above (must-not-ship) is the only usteer check left.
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
# Defaults-off (2026-12-02): openclash autostart OFF.
# v11.7 (2026-12-08): odhcpd is NO LONGER disabled here -- this box is
# now the main router and odhcpd provides LAN IPv6/RA. Reverse gate:
# odhcpd must not be in the disable loop.
# v11.4-clash: miniupnpd/etherwake/nlbwmon were removed from the image,
# so they are no longer listed in 99-defaults-off either.
grep -q "openclash" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off missing openclash"; exit 1; }
grep -q "for svc in .*odhcpd" files/etc/uci-defaults/99-defaults-off && { echo "ERROR: 99-defaults-off must not disable odhcpd in v11.7 (main router, LAN IPv6/RA)"; exit 1; }
! grep -q "^for svc in .*\(miniupnpd\|etherwake\|nlbwmon\)" files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off for-loop must not list removed services (miniupnpd/etherwake/nlbwmon)"; exit 1; }
sh -n files/etc/uci-defaults/99-defaults-off || { echo "ERROR: 99-defaults-off fails shell syntax check"; exit 1; }
# v11.5-clashonly: 99-defaults-off must not reference sing-box in any
# executable line (comments may still explain the removal). The binary,
# its panel and its cron helpers are gone from the image.
grep -v "^#" files/etc/uci-defaults/99-defaults-off | grep -qi "sing-box" && { echo "ERROR: 99-defaults-off must not reference sing-box in v11.5"; exit 1; }
grep -q "ssid='AX3000T'" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing shared SSID AX3000T"; exit 1; }
! grep -q "ssid='2.4G'\|ssid='5G'" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr still has per-band SSID"; exit 1; }
grep -q "ntp.tencent.com" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing NTP ntp.tencent.com"; exit 1; }
grep -q "ntp1.aliyun.com" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing NTP ntp1.aliyun.com"; exit 1; }
grep -q "ntp.ntsc.ac.cn" files/etc/uci-defaults/99-ax3000t-addr || { echo "ERROR: 99-ax3000t-addr missing NTP ntp.ntsc.ac.cn"; exit 1; }
echo "overlay OK: Files-ax3000t-112m/ in tree files/, key files present, LAN 192.168.3.1, no sing-box anywhere"

# ---------------------------------------------------------------- 5. big binaries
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

# v12.0: OpenClash EFFECTIVE_CORE fix (overlay files).
# The two overlay files must be the v11.8-shipped 0.48.002 files plus only
# the planned v11.9 + v12.0 hunks; any other difference means the upstream
# package drifted and the overlay must be rebased, not silently shipped.
[ -f files/etc/init.d/openclash ] || { echo "ERROR: v12.0 overlay init.d/openclash missing"; exit 1; }
[ -x files/etc/init.d/openclash ] || { echo "ERROR: v12.0 overlay init.d/openclash not executable"; exit 1; }
[ -f files/usr/share/openclash/openclash_core.sh ] || { echo "ERROR: v12.0 overlay openclash_core.sh missing"; exit 1; }
[ -x files/usr/share/openclash/openclash_core.sh ] || { echo "ERROR: v12.0 overlay openclash_core.sh not executable"; exit 1; }
sh -n files/etc/init.d/openclash || { echo "ERROR: v12.0 overlay init.d/openclash fails sh -n"; exit 1; }
sh -n files/usr/share/openclash/openclash_core.sh || { echo "ERROR: v12.0 overlay openclash_core.sh fails sh -n"; exit 1; }
# v12.1: the `stat` binary does not exist on the router (exit 127), so
# any stat-based guard is dead and always fires its chmod/chown -- which
# copies the whole 57MB /rom core into the overlay (live-proven
# 2026-12-09, overlay 6% -> 84%). The init must not invoke `stat` at
# all. (Note: grep -c "stat" alone counts 13+ false positives -- words
# like status, check_core_status, conntrack, state -- so the gate
# matches the `stat -c` command invocation specifically.)
[ "$(grep -c "stat -c" files/etc/init.d/openclash || true)" -eq 0 ] || { echo "ERROR: v12.1 init must not invoke the stat command (stat binary missing on router; stat-based guards are dead)"; exit 1; }
# v12.0 EFFECTIVE_CORE gates (blocking): the init must pick the core without
# moving it -- prefer a runnable /tmp core (panel-updated), else the /rom
# core in place. Both core mv's must be gone, and meta_core_path must never
# be forced unconditionally to either location.
grep -q 'EFFECTIVE_CORE=' files/etc/init.d/openclash || { echo "ERROR: v12.0 init missing EFFECTIVE_CORE selection"; exit 1; }
grep -q 'EFFECTIVE_CORE="/tmp/etc/openclash/core/clash_meta"' files/etc/init.d/openclash || { echo "ERROR: v12.0 init must prefer the runnable /tmp core (panel-updated)"; exit 1; }
grep -q 'EFFECTIVE_CORE="/etc/openclash/core/clash_meta"' files/etc/init.d/openclash || { echo "ERROR: v12.0 init missing /rom core fallback in EFFECTIVE_CORE"; exit 1; }
! grep -q 'mv "/tmp/etc/openclash/core"' files/etc/init.d/openclash || { echo "ERROR: v12.0 init still has /tmp->/etc core mv (rewrites 57MB into overlay)"; exit 1; }
! grep -q 'mv "/etc/openclash/core/"' files/etc/init.d/openclash || { echo "ERROR: v12.0 init still has /etc->/tmp core mv"; exit 1; }
! grep -q 'meta_core_path="/etc/openclash/core/clash_meta"' files/etc/init.d/openclash || { echo "ERROR: v12.0 init must not force meta_core_path to /etc unconditionally (kills panel core updates)"; exit 1; }
! grep -q 'meta_core_path="/tmp/etc/openclash/core/clash_meta"' files/etc/init.d/openclash || { echo "ERROR: v12.0 init must not force meta_core_path to /tmp unconditionally"; exit 1; }
grep -q '/rom/etc/openclash/core/clash_meta -v' files/etc/init.d/openclash || { echo "ERROR: v12.0 init missing /rom insurance"; exit 1; }
# v12.1 chmod gates: every chmod 4755 on the core must be preceded by a
# stat-free perms check (ls -L parse on the same line); a bare chmod on
# a /rom file copies the whole 57MB core into the overlay even when the
# perms are already right.
[ -z "$(grep 'chmod 4755' files/etc/init.d/openclash | grep -v 'ls -L -l' || true)" ] || { echo "ERROR: v12.1 init has chmod 4755 without stat-free perms guard (ls -L)"; exit 1; }
# v12.0 sh: out of range gates: the six uci options missing from the baked
# config must be read with || echo 0, else busybox ash reports [ "" -eq 1 ]
# as "sh: out of range" (exactly the 6 errors on the 2026-12-09 restart).
for _opt in geo_auto_update geosite_auto_update geoip_auto_update geoasn_auto_update chnr_auto_update auto_restart; do
   grep -q "uci_get_config \"$_opt\" || echo 0" files/etc/init.d/openclash || { echo "ERROR: v12.0 init missing || echo 0 guard for $_opt (sh: out of range)"; exit 1; }
done
grep -q 'version_is_newer() {' files/usr/share/openclash/openclash_core.sh || { echo "ERROR: v12.0 core.sh missing version_is_newer"; exit 1; }
grep -q 'version_is_newer "$CORE_LV" "$CORE_CV"' files/usr/share/openclash/openclash_core.sh || { echo "ERROR: v12.0 core.sh missing version_is_newer call"; exit 1; }
! grep -q 'CORE_CV" != "$CORE_LV' files/usr/share/openclash/openclash_core.sh || { echo "ERROR: v12.0 core.sh still has old version comparison"; exit 1; }
# v12.1: no chown on the core at all. The firmware-baked core is already
# root:root; any chown on the /rom lower-layer file copies the whole
# 57MB core into the overlay (the v12.0 line-900 root cause).
! grep -q 'chown root:root' files/etc/init.d/openclash || { echo "ERROR: v12.1 init must not chown the core (copy-up); the baked core is already root:root"; exit 1; }
# Drift gate: overlay vs upstream package source must differ only by the
# planned hunks. v11.9 measured 18 changed lines (init) / 15 (core.sh)
# against the v11.8-shipped files; v12.0 adds 64 changed lines vs v11.9,
# so the init bound is 18 + 64 + 8 margin = 90. v12.1 changes the init
# by +17/-10 lines vs v12.0 (stat removal), so the bound stays 90.
# core.sh is unchanged in v12.0 and v12.1, bound stays 30. Any extra
# difference fails the build.
[ -f "$OC_ROOT/etc/init.d/openclash" ] || { echo "ERROR: upstream openclash init missing ($OC_ROOT)"; exit 1; }
[ -f "$OC_ROOT/usr/share/openclash/openclash_core.sh" ] || { echo "ERROR: upstream openclash_core.sh missing ($OC_ROOT)"; exit 1; }
INIT_DIFF_LINES="$(diff -U0 "$OC_ROOT/etc/init.d/openclash" files/etc/init.d/openclash | grep -c '^[+-][^+-]' || true)"
[ "$INIT_DIFF_LINES" -le 90 ] || { echo "ERROR: v12.0 init drifted from upstream ($INIT_DIFF_LINES changed lines, max 90)"; exit 1; }
CORE_DIFF_LINES="$(diff -U0 "$OC_ROOT/usr/share/openclash/openclash_core.sh" files/usr/share/openclash/openclash_core.sh | grep -c '^[+-][^+-]' || true)"
[ "$CORE_DIFF_LINES" -le 30 ] || { echo "ERROR: v12.0 core.sh drifted from upstream ($CORE_DIFF_LINES changed lines, max 30)"; exit 1; }
echo "v12.0 openclash overlay OK: init + core.sh syntax/guards/drift gates passed"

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

# ---------------------------------------------------------------- 5b. tailscale init: TS_ACCEPT_DNS=false REMOVED (v11.7)
# CORRECTION (2026-12-08, v11.6 deep audit + live ubus evidence):
# TS_ACCEPT_DNS is a containerboot-only variable (Tailscale's official
# container launcher). tailscaled does NOT read it -- the 1.104.7 binary
# contains 0 occurrences of the string (vs 2 for TS_DEBUG_FIREWALL_MODE,
# which it does read), and this image has no containerboot binary.
# AcceptDNS is a pref stored in tailscaled.state, writable only via
# `tailscale up/set` over IPC. The v11.6 patch that added
# `procd_set_param env TS_ACCEPT_DNS=false` to the feed init therefore
# did nothing for the DNS fight -- and it actively broke the daemon:
# procd keeps only the LAST `procd_set_param env` line, so the new line
# clobbered TS_DEBUG_FIREWALL_MODE, tailscaled fell back to iptables
# mode, could not exec `iptables` (not installed), and crash-looped
# (live-proven 2026-12-08 13:42-13:47, fixed by hand on the router).
# The correct fix is `tailscale set --accept-dns=false` after login
# (writes the pref into tailscaled.state; the panel login already passes
# --accept-dns=false). This block therefore does NOT patch the init;
# it only gates: the feed init must carry TS_DEBUG_FIREWALL_MODE and
# must NOT contain TS_ACCEPT_DNS, so a future re-add fails loudly.
TS_INIT="feeds/packages/net/tailscale/files/tailscale.init"
[ -f "$TS_INIT" ] || { echo "ERROR: tailscale init missing: $TS_INIT (feed layout moved?)"; exit 1; }
grep -q 'procd_set_param env TS_DEBUG_FIREWALL_MODE=' "$TS_INIT" || { echo "ERROR: tailscale init anchor moved (expected procd_set_param env TS_DEBUG_FIREWALL_MODE=) -- re-verify the feed init before patching"; exit 1; }
! grep -q 'TS_ACCEPT_DNS' "$TS_INIT" || { echo "ERROR: TS_ACCEPT_DNS must not appear in tailscale init (v11.7: containerboot-only var, clobbers TS_DEBUG_FIREWALL_MODE and crash-loops the daemon)"; exit 1; }
echo "tailscale init OK: TS_DEBUG_FIREWALL_MODE intact, no TS_ACCEPT_DNS (v11.7 correction)"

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
