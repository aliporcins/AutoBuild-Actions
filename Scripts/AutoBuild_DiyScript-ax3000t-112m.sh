#!/bin/bash
# AutoBuild DiyScript -- Xiaomi Mi Router AX3000T (112M UBI, NMBM layout)
# CLEAN BUILD v12.12-clean (2026-12-13). Based on v12.11-clean
# (run 48973193498 verified PASS 12/0, flashed). ONLY changes:
# ADD scheduled reboot UI (luci-app-autoreboot, f8q8 pinned source,
# section 1e; default OFF incl. init enable-test fix + weekday),
# ttyd web terminal (feed; default OFF via 5c config patch, @lan,
# /bin/login) and Wake-on-LAN (etherwake + luci-app-wol, feed).
# OpenClash retained unchanged. Reverse gates no longer ban
# autoreboot/ttyd (user-approved additions).
# CLEAN BUILD v12.10-clean (2026-12-12). Based on v12.9-clean (same
# branch, run 48877395248 verified PASS 26/0, flashed). ONLY change:
# ADD sing-box-tiny 1.12.25 + luci-app-homeproxy (+ zh-cn i18n)
# alongside OpenClash, both default OFF, for memory comparison and
# sing-box+Tailscale coexistence trial. Tiny variant: Clash API +
# gVisor TUN + QUIC + uTLS + WireGuard by default; no embedded
# Tailscale endpoint. keep.d narrowed (config only). Gates in
# sections 4 (keep.d exact) and 5b (seed symbols, feed Makefiles,
# default-off configs).
# CLEAN BUILD v12.9-clean (2026-12-12). Based on v12.8-clean (same
# branch build/ax3000t-112m-20261211-v12.7-clean, run 48806565268
# verified PASS 28/0, flashed and running; v12.9 is pushed on the
# SAME branch to keep the Actions cache warm), plus the
# user-approved v12.9 fixes for the three v12.8 flash-day issues:
#   0a. OpenClash keep.d narrowed: upstream uci-defaults wrote
#      /etc/openclash/ (whole dir) into keep.d, so a keep-config
#      sysupgrade backed up + restored clash_meta+Geo (~85MB) into
#      overlay and the restored core Bus-errored. Now keep.d lists
#      only user data (config/custom/history/overwrite/
#      rule_provider/proxy_provider dirs, china ipsets, root
#      *.yaml/*.yml); core/ + Geo are excluded. Patched at the
#      generation source (OpenClash uci-defaults, section 1b) AND
#      shipped narrowed in the image overlay (Files lib/upgrade/
#      keep.d/luci-app-openclash, gated in section 4).
#   0b. OpenClash overlay guard is SHA256-based (was size-only, so a
#      same-size damaged core survived): same SHA -> delete copy,
#      different SHA + -v fails -> delete, different SHA + runs ->
#      keep user core; Geo same SHA -> delete copy.
#   0c. Panel 0.5.0-r5: login guard lets logged-out state through
#      (BackendState=NeedsLogin/"Logged out" overrides stale state
#      Config / last-IP evidence and allows `tailscale up`).
# v12.8 changes (historical, carried over):
#   1. Panel 0.5.0-r4: login tri-state (logged in / NeedsLogin /
#      stopped; stopped never shows unlogged, stale auth link or the
#      login button), last-IP persistence, login guard (existing
#      login state -> start service only, never `tailscale up`),
#      --accept-routes, up_in_progress pure-Lua /proc argv parse
#      (pgrep self-match fix), cache/resource readable while stopped
#      with staleness marks, firewall row by live rule while stopped.
#   2. Cache writer hardened: mkdir lock, unique PID tmp files,
#      `timeout 20` on tailscale queries (manual refresh, no cron).
#   3. uci-defaults extended (still exactly 1 script): applies
#      tailscale.settings.enabled to rc.d at boot, OpenClash overlay
#      guard (broken upper clash_meta / duplicate Geo cleanup),
#      logger on every action, non-zero exit when no lan zone.
#   4. Panel keep.d: /etc/tailscale-lan-blocked +
#      /etc/tailscale-simple-last-state survive sysupgrade.
#   No component version or default changes vs v12.7.
# v12.7-clean changes (historical, carried over):
#   1. Tailscale 1.106.4 (same version as v12.6) is now SELF-BUILT as
#      a single multicall binary (ts_include_cli + feature-omit tags
#      + strip) instead of the official two static binaries
#      (41MB daemon + 32MB CLI = 73MB image, 4MB overlay free).
#      The build downloads Go 1.27.4 (go.mod requirement; feed Go
#      1.23 cannot build it) + the Tailscale v1.106.4 source and
#      cross-compiles in the runner; neither enters the firmware.
#      No UPX (known segfault bug with packed tailscaled).
#   2. First-boot uci-defaults (user-approved): tailscale0 added to
#      the LAN firewall zone via `device`, dropbear Interface
#      restriction removed (listen on all interfaces). Both were
#      live-proven fixes on 2026-12-11; baking them in means SSH via
#      Tailscale works right after login, no manual firewall step.
#   3. Tailscale panel 0.5.0-r3: firewall-allowance detection (reads
#      the live nft fw4 input chain), stale auto-refresh wording
#      removed (no cron, manual refresh), login link prominent.
#   Still NO cron, NO hooks beyond the uci-defaults above, and no
#   other component changes.
#
# Built from pristine ImmortalWrt 24.10 source. NOT based on v12.1: no
# reused Files overlay, no rc.local hooks, no
# /tmp symlink scheme, no vendored packages, no content patches except
# the user-requested fixes below (OpenClash guide auto-open; first-boot
# defaults in config_generate).
#
# What this script does (and nothing else):
#   1. Clone official OpenClash v0.48.002 (vernesong/OpenClash release
#      tag, unmodified) into package/, overwrite the luci feed's older
#      0.47.156 copy, and apply the user-requested status.js fix
#      (autoOpenGuide() returns immediately -- no auto guide popup).
#      Tailscale daemon is 1.106.4 self-built as a single multicall
#      binary in the runner (see 4b -- the 24.10 feed ships 1.80.3
#      and its Go 1.23 cannot build 1.106.4); its LuCI panel
#      (luci-app-tailscale-simple 0.5.0, see 1c) is the hand-written
#      minimal panel vendored in this repo's package/ dir, because
#      no official 24.10 feed ships any Tailscale LuCI panel.
#   1c. Vendor the hand-written minimal Tailscale LuCI panel
#      (luci-app-tailscale-simple 0.5.0, repo package/) into the
#      openwrt tree's package/ dir.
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
#      database files + 1 uci-defaults first-boot script, all real
#      files in /rom) into the tree files/, download the mihomo core
#      (clash_meta v1.19.34) at build time from the
#      ax3000t-112m-clean-assets release (too large to vendor in git
#      via the API), self-build the Tailscale 1.106.4 multicall
#      binary (see 4b), and verify size + SHA256 + exec bit, and
#      verify there are NO rc.local, NO init scripts and no other
#      uci-defaults anywhere in the overlay (no hooks, no /tmp).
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

echo "=== AX3000T-112m clean DiyScript start (v12.12-clean) ==="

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
# ---------------------------------------------------------------- 1b2. OpenClash keep.d narrowing (v12.9-clean)
# Upstream OpenClash uci-defaults (root/etc/uci-defaults/luci-openclash)
# writes keep.d/luci-app-openclash containing ONLY "/etc/openclash/"
# at first boot -- the whole directory. sysupgrade's
# list_static_conffiles runs `find $(cat keep.d/*) -type f`, so a
# directory entry recurses everything: clash_meta (57MB) + Geo
# (~28MB) get tarred into the config backup and restored into the
# new overlay, where the restored core was damaged (Bus error) on
# the v12.8 flash and overlay filled. Shipping a narrowed keep.d in
# the image alone is NOT enough: this uci-defaults script runs on
# first boot after every sysupgrade and would overwrite it back to
# the whole directory. Patch the generation source to write the
# narrowed user-data list instead (same list as the image overlay
# file Files-ax3000t-112m/lib/upgrade/keep.d/luci-app-openclash,
# gated in section 4). Excluded: core/ (baked mihomo), Geo
# Country.mmdb/GeoIP.dat/GeoSite.dat (+ ASN/Model downloads),
# cache.db + clash symlink (runtime, recreated on start).
# Root *.yaml/*.yml: list_static_conffiles word-splits keep.d lines
# unquoted, so the glob expands against the live filesystem at
# backup time; no match -> literal path, find errors to /dev/null
# and the other entries still list (fixture-verified).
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
grep -qx '/etc/openclash/config/' "$OC_UCI_DEFAULTS" || { echo "ERROR: keep.d narrowing missing config/ after patch"; exit 1; }
if grep -qx '/etc/openclash/' "$OC_UCI_DEFAULTS"; then echo "ERROR: keep.d still whole-directory /etc/openclash/ after patch"; exit 1; fi
echo "openclash keep.d OK: narrowed to user data (no core/, no Geo) at generation source"
# Feed sync MUST come AFTER the patches (run 48325685258 lesson): the build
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
	grep -qx '/etc/openclash/config/' "$d/root/etc/uci-defaults/luci-openclash" || { echo "ERROR: keep.d narrowing missing in feed copy $d (build would ship whole-dir keep.d)"; exit 1; }
	if grep -qx '/etc/openclash/' "$d/root/etc/uci-defaults/luci-openclash"; then echo "ERROR: keep.d whole-directory line still in feed copy $d"; exit 1; fi
done
[ "$FEED_FIXED" -ge 1 ] || { echo "ERROR: no feed copy of luci-app-openclash found after overwrite (build path unknown)"; exit 1; }
echo "feed openclash OK: guide fix + keep.d narrowing present in package/ + all $FEED_FIXED feed copie(s)"

# ---------------------------------------------------------------- 1c. Tailscale LuCI panel: hand-written minimal panel (v12.4-clean, user-requested; v12.5-clean bundles the cache writer)
# v12.3-clean shipped the community app (Tokisaki-Galaxy
# luci-app-tailscale-community v4.5.2). v12.4 replaces it with the
# hand-written minimal panel (luci-app-tailscale-simple 0.5.0, the
# user-chosen panel from the v11.x line, newest copy from the v11.9
# tree: ax3000t-v116/package/luci-app-tailscale-simple, 2026-12-08,
# 591-line controller with the v11.6 trim crash fix and v11.7 nft
# exact-match + resource display). The panel source is committed in
# THIS repo at package/luci-app-tailscale-simple/ (same pattern as
# v11.x): copy it into the openwrt tree's package/ dir when selected,
# or defconfig silently drops CONFIG_PACKAGE_luci-app-tailscale-simple
# and the build ships without the panel. No official 24.10 feed ships
# any Tailscale LuCI panel (verified 404 on immortalwrt-24.10 and
# openwrt-24.10 luci feeds, 2026-12-09).
# NOTE (cache dependency, 2026-12-10; FIXED in v12.5-clean): 0.5.0 is
# a CACHED-status panel -- the controller reads /tmp/tailscale-status.json
# etc., written by /usr/bin/tailscale-status-cache. v12.4-clean shipped
# NO cache writer and NO cron (clean build: no hooks), so the node list /
# subnet-route approval / resource sections stayed empty until a cache
# file existed. v12.5-clean bundles the writer INSIDE the panel package
# (root/usr/bin/tailscale-status-cache, installed 0755 by the package
# Makefile; v11.x original plus the v12.8 r4 hardening -- mkdir lock,
# unique PID tmp files, timeout 20 on queries -- SHA256-gated below).
# Still NO cron -- the cache refreshes only when the panel's manual
# "refresh status" action runs it. What works
# live: daemon start/stop/restart, login (auth link), Tailscale IP,
# tailscaled version. The panel itself never crashes on a missing cache.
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
	# v11.7: resource display -- the controller must read the resource
	# snapshot and the view must show the section. (The cache WRITER
	# lives in the v11.x Files overlay and is NOT part of this clean
	# build -- see NOTE above; only the read side is gated here.)
	grep -q 'RESOURCE_CACHE' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing RESOURCE_CACHE (v11.7)"; exit 1; }
	grep -q 'read_resource' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing read_resource (v11.7)"; exit 1; }
	grep -q '资源占用' package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm || { echo "ERROR: tailscale-simple view missing resource section (v11.7)"; exit 1; }
	! grep -q 'io.popen("tailscale status --json' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller still calls tailscale status --json live"; exit 1; }
	grep -q 'admin/machines' package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm || { echo "ERROR: tailscale-simple view missing admin/machines button"; exit 1; }
	# Subnet is Tongda: LAN_ROUTE must be 192.168.3.0/24 (2026-12-05
	# fix, landed in 0.5.0). Reject any copy still carrying the old
	# Wuhan 192.168.2.0/24.
	grep -q 'local LAN_ROUTE = "192.168.3.0/24"' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple LAN_ROUTE is not 192.168.3.0/24"; exit 1; }
	! grep -q '192.168.2.0/24' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller still references old 192.168.2.0/24 subnet"; exit 1; }
	# The panel must not ship its own /etc/config/tailscale (would
	# conflict with the feed daemon's config).
	[ ! -e package/luci-app-tailscale-simple/root/etc/config/tailscale ] || { echo "ERROR: tailscale-simple ships its own /etc/config/tailscale (would conflict with the feed daemon's config)"; exit 1; }
	# v12.5-clean: the panel package bundles the cache writer
	# (root/usr/bin/tailscale-status-cache), v11.x original plus the
	# v12.8 r4 hardening (lock/unique tmp/timeout); the older v11.5
	# copy WITHOUT the resource snapshot must NOT be used -- the
	# panel's resource section reads /tmp/tailscale-resource.json.
	[ -f package/luci-app-tailscale-simple/root/usr/bin/tailscale-status-cache ] || { echo "ERROR: tailscale-simple missing bundled cache writer root/usr/bin/tailscale-status-cache (v12.5)"; exit 1; }
	[ -x package/luci-app-tailscale-simple/root/usr/bin/tailscale-status-cache ] || { echo "ERROR: bundled tailscale-status-cache is not executable (must install 0755)"; exit 1; }
	echo "31b38281d051c99f73b997866ccc4d370ee700110095d841f68fba824d55982d  package/luci-app-tailscale-simple/root/usr/bin/tailscale-status-cache" | sha256sum -c - || { echo "ERROR: bundled tailscale-status-cache SHA256 mismatch (must be the v12.8 r4 hardened writer)"; exit 1; }
	grep -q 'tailscale-status-cache.lock' package/luci-app-tailscale-simple/root/usr/bin/tailscale-status-cache || { echo "ERROR: bundled tailscale-status-cache missing mkdir lock (v12.8)"; exit 1; }
	grep -q 'timeout 20' package/luci-app-tailscale-simple/root/usr/bin/tailscale-status-cache || { echo "ERROR: bundled tailscale-status-cache missing timeout 20 queries (v12.8)"; exit 1; }
	! grep -q 'cron job runs this script' package/luci-app-tailscale-simple/root/usr/bin/tailscale-status-cache || { echo "ERROR: bundled tailscale-status-cache still claims a cron job (manual refresh only, v12.8)"; exit 1; }
	grep -q 'tailscale-resource.json' package/luci-app-tailscale-simple/root/usr/bin/tailscale-status-cache || { echo "ERROR: bundled tailscale-status-cache missing resource snapshot (v11.7 -- old v11.5 copy?)"; exit 1; }
	sh -n package/luci-app-tailscale-simple/root/usr/bin/tailscale-status-cache || { echo "ERROR: bundled tailscale-status-cache fails shell syntax check"; exit 1; }
	# The Makefile must install the writer explicitly to /usr/bin with
	# mode 0755 (INSTALL_BIN), and the panel's manual refresh action
	# must call exactly that path.
	grep -q 'PKG_RELEASE:=6' package/luci-app-tailscale-simple/Makefile || { echo "ERROR: tailscale-simple PKG_RELEASE is not 6 (v12.11 panel r6)"; exit 1; }
	# v12.9 r5: login guard must let logged-out state through
	# (BackendState=NeedsLogin/"Logged out" overrides stale evidence).
	grep -q 'backend_logged_out' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing backend_logged_out (v12.9 r5)"; exit 1; }
	grep -q '"Logged out"' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing Logged out state (v12.9 r5)"; exit 1; }
	# v12.8 r4: login tri-state + login guard + last-IP persistence +
	# --accept-routes; up_in_progress must parse /proc argv in Lua,
	# never pgrep -f (self-match); stopped state must not offer login.
	grep -q 'login_state' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing login_state tri-state (v12.8 r4)"; exit 1; }
	grep -q 'has_login_state' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing has_login_state login guard (v12.8 r4)"; exit 1; }
	grep -q 'tailscale-simple-last-state' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing last-state persistence (v12.8 r4)"; exit 1; }
	grep -q -- '--accept-routes' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple up command missing --accept-routes (v12.8 r4)"; exit 1; }
	grep -q -- '--accept-routes' package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm || { echo "ERROR: tailscale-simple view SSH hint missing --accept-routes (v12.8 r4)"; exit 1; }
	! grep -q "pgrep -f" package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller still uses pgrep -f (self-match, v12.8 r4)"; exit 1; }
	grep -q '服务未运行（上次已登录' package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm || { echo "ERROR: tailscale-simple view missing stopped-state wording (v12.8 r4)"; exit 1; }
	# v12.8: keep.d must preserve the LAN-blocked list and last IP
	# across sysupgrade (audit blocker 5).
	[ -f package/luci-app-tailscale-simple/root/lib/upgrade/keep.d/luci-app-tailscale-simple ] || { echo "ERROR: tailscale-simple missing keep.d entry (v12.8)"; exit 1; }
	grep -qx '/etc/tailscale-lan-blocked' package/luci-app-tailscale-simple/root/lib/upgrade/keep.d/luci-app-tailscale-simple || { echo "ERROR: keep.d missing /etc/tailscale-lan-blocked (v12.8)"; exit 1; }
	grep -qx '/etc/tailscale-simple-last-state' package/luci-app-tailscale-simple/root/lib/upgrade/keep.d/luci-app-tailscale-simple || { echo "ERROR: keep.d missing /etc/tailscale-simple-last-state (v12.8)"; exit 1; }
	# v12.7: firewall-allowance detection must read the LIVE nft fw4
	# input chain (not UCI intent) and the view must show the result;
	# stale auto-refresh wording must be gone from the view.
	grep -q 'firewall_allowed' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller missing firewall_allowed (v12.7)"; exit 1; }
	grep -q 'nft list chain inet fw4 input' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple firewall check does not read the live nft input chain (v12.7)"; exit 1; }
	grep -q '防火墙放行' package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm || { echo "ERROR: tailscale-simple view missing firewall-allowance row (v12.7)"; exit 1; }
	! grep -q '自动更新' package/luci-app-tailscale-simple/luasrc/view/tailscale-simple/overview.htm || { echo "ERROR: tailscale-simple view still claims auto-refresh (no cron in clean build, v12.7)"; exit 1; }
	grep -q 'INSTALL_BIN.*tailscale-status-cache.*usr/bin/tailscale-status-cache' package/luci-app-tailscale-simple/Makefile || { echo "ERROR: tailscale-simple Makefile does not INSTALL_BIN the cache writer to /usr/bin (v12.5)"; exit 1; }
	grep -q 'sys.call("/usr/bin/tailscale-status-cache' package/luci-app-tailscale-simple/luasrc/controller/tailscale-simple.lua || { echo "ERROR: tailscale-simple controller refresh action does not call /usr/bin/tailscale-status-cache (path must match the install path)"; exit 1; }
	# No feed copy may exist (24.10 feeds ship no tailscale panel);
	# a feed copy would make the build compile the wrong tree.
	if [ -n "$(find feeds -type d -name luci-app-tailscale-simple 2>/dev/null || true)" ]; then
		echo "ERROR: a feed copy of luci-app-tailscale-simple exists -- stop rather than build a mixed tree"
		exit 1
	fi
	echo "tailscale UI OK: hand-written luci-app-tailscale-simple 0.5.0-r6 (repo package/, LAN 192.168.3.0/24, firewall detection, login tri-state + guard + logged-out pass, keep.d), package/ only, no feed copy"
fi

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

# ---------------------------------------------------------------- 1e. Scheduled reboot UI (v12.12-clean, user-approved)
# luci-app-autoreboot is NOT in the 24.10 feeds; vendor the f8q8
# source pinned to its only commit (same lineage as the generic
# DiyScript block; Wenjw28 source is 404). Default OFF is enforced
# three ways: shipped config enable='0', an init enable-test fix
# (upstream `if [ $enable ]` is TRUE for enable=0, so the stock
# init writes a daily reboot cron line even when disabled -- the
# generic block's sed alone never actually disabled it), and gates
# below. Weekday support added (upstream only had hour/minute):
# config week='*' (daily) or 0-6, UI ListValue, cron dow field.
# While disabled the init only strips reboot cron lines; other
# crontab lines (HomeProxy 02:00 update) are untouched.
grep -q "^CONFIG_PACKAGE_luci-app-autoreboot=y" .config || { echo "ERROR: .config missing CONFIG_PACKAGE_luci-app-autoreboot=y (v12.12)"; exit 1; }
git clone -q https://github.com/f8q8/luci-app-autoreboot /tmp/autoreboot-src || { echo "ERROR: autoreboot clone failed"; exit 1; }
git -C /tmp/autoreboot-src checkout -q d211e5681093967015bf87167fd54a09f0727f3e || { echo "ERROR: autoreboot checkout pinned commit failed"; exit 1; }
[ "$(git -C /tmp/autoreboot-src rev-parse HEAD)" = "d211e5681093967015bf87167fd54a09f0727f3e" ] || { echo "ERROR: autoreboot HEAD is not the pinned commit"; exit 1; }
cp -a /tmp/autoreboot-src package/luci-app-autoreboot
rm -rf package/luci-app-autoreboot/.git
[ "$(find package/luci-app-autoreboot/files -type f | wc -l)" -eq 4 ] || { echo "ERROR: autoreboot files/ layout changed (expected exactly 4 files)"; exit 1; }
for f in root/etc/config/autoreboot root/etc/init.d/autoreboot root/usr/lib/lua/luci/controller/autoreboot.lua root/usr/lib/lua/luci/model/cbi/autoreboot.lua; do
	[ -f "package/luci-app-autoreboot/files/$f" ] || { echo "ERROR: autoreboot file missing: files/$f"; exit 1; }
done
chmod 755 package/luci-app-autoreboot/files/root/etc/init.d/autoreboot
python3 - <<'PYEOF' || { echo "ERROR: autoreboot patch failed"; exit 1; }
def patch(path, pairs):
    src = open(path).read()
    for old, new in pairs:
        assert src.count(old) == 1, '%s anchor count %d: %r' % (path, src.count(old), old[:60])
        src = src.replace(old, new)
    open(path, 'w').write(src)
    print('patched', path)
B = 'package/luci-app-autoreboot/'
patch(B + 'files/root/etc/config/autoreboot', [
    ("option enable '1'", "option enable '0'"),
    ("\toption hour '5'\n", "\toption hour '5'\n\toption week '*'\n"),
])
patch(B + 'files/root/etc/init.d/autoreboot', [
    ("\tif [ $enable ]; then\n", "\tif [ \"$enable\" = \"1\" ]; then\n"),
    ("\t\tconfig_get hour $1 hour\n",
     "\t\tconfig_get hour $1 hour\n\t\tconfig_get week $1 week\n\t\t[ -n \"$week\" ] || week='*'\n"),
    ('echo "$minute $hour * * * reboot &"',
     'echo "$minute $hour * * $week reboot &"'),
])
patch(B + 'files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua', [
    ('translate("配置定时重启。")', 'translate("小米 AX3000T 定时重启插件。")'),
    ('hour = s:option(Value, "hour", translate("时"))\n',
     'hour = s:option(Value, "hour", translate("时"))\n'
     'week = s:option(ListValue, "week", translate("星期"))\n'
     'week:value("*", translate("每天"))\n'
     'week:value("1", translate("星期一"))\n'
     'week:value("2", translate("星期二"))\n'
     'week:value("3", translate("星期三"))\n'
     'week:value("4", translate("星期四"))\n'
     'week:value("5", translate("星期五"))\n'
     'week:value("6", translate("星期六"))\n'
     'week:value("0", translate("星期日"))\n'
     'week.default = "*"\n'),
])
patch(B + 'Makefile', [
    ("\tPKGARCH:=all\n", "\tDEPENDS:=+luci-base +luci-compat\n\tPKGARCH:=all\n"),
    ("define Build/Prepare\n",
     "define Package/luci-app-autoreboot/conffiles\n/etc/config/autoreboot\nendef\n\ndefine Build/Prepare\n"),
])
print('autoreboot patches OK')
PYEOF
grep -q "option enable '0'" package/luci-app-autoreboot/files/root/etc/config/autoreboot || { echo "ERROR: autoreboot default enable=0 missing (v12.12)"; exit 1; }
if grep -q "option enable '1'" package/luci-app-autoreboot/files/root/etc/config/autoreboot; then echo "ERROR: autoreboot config still enable=1 (v12.12)"; exit 1; fi
grep -q "option week '\*'" package/luci-app-autoreboot/files/root/etc/config/autoreboot || { echo "ERROR: autoreboot default week missing (v12.12)"; exit 1; }
grep -qF 'if [ "$enable" = "1" ]; then' package/luci-app-autoreboot/files/root/etc/init.d/autoreboot || { echo "ERROR: autoreboot init enable-test fix missing (v12.12)"; exit 1; }
if grep -qF 'if [ $enable ]; then' package/luci-app-autoreboot/files/root/etc/init.d/autoreboot; then echo "ERROR: autoreboot init still has always-true enable test (v12.12)"; exit 1; fi
grep -qF '$minute $hour * * $week reboot' package/luci-app-autoreboot/files/root/etc/init.d/autoreboot || { echo "ERROR: autoreboot cron weekday field missing (v12.12)"; exit 1; }
sh -n package/luci-app-autoreboot/files/root/etc/init.d/autoreboot || { echo "ERROR: autoreboot init fails shell syntax check (v12.12)"; exit 1; }
grep -q 'ListValue, "week"' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua || { echo "ERROR: autoreboot UI weekday option missing (v12.12)"; exit 1; }
grep -q '小米 AX3000T 定时重启插件' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/model/cbi/autoreboot.lua || { echo "ERROR: autoreboot description fix missing (v12.12)"; exit 1; }
grep -q '_("定时重启")' package/luci-app-autoreboot/files/root/usr/lib/lua/luci/controller/autoreboot.lua || { echo "ERROR: autoreboot menu name missing (v12.12)"; exit 1; }
grep -q "DEPENDS:=+luci-base +luci-compat" package/luci-app-autoreboot/Makefile || { echo "ERROR: autoreboot DEPENDS missing (v12.12)"; exit 1; }
grep -qx '/etc/config/autoreboot' package/luci-app-autoreboot/Makefile || { echo "ERROR: autoreboot conffiles missing (v12.12 keep.d)"; exit 1; }
grep -q 'call BuildPackage' package/luci-app-autoreboot/Makefile || { echo "ERROR: autoreboot BuildPackage line missing (v12.12)"; exit 1; }
echo "autoreboot OK: f8q8 pinned d211e56, default OFF (config+init fix), weekday UI, conffiles keep.d (v12.12)"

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
# The overlay carries EXACTLY 3 real files under etc/openclash, all
# baked into /rom:
#   etc/openclash/GeoSite.dat, GeoIP.dat, Country.mmdb (Geo databases)
# (v12.7-clean and later also bake the self-built Tailscale 1.106.4 multicall
# binary at usr/sbin/tailscaled + tailscale symlink -- see 4b below;
# outside etc/openclash, so the 3-file gate below is unaffected. The
# overlay additionally carries etc/uci-defaults/99-tailscale-firstboot,
# gated separately below.)
# The mihomo core (clash_meta v1.19.34, 57,344,126 B) is NOT vendored in
# git -- the GitHub blobs API rejects a 57MB blob (HTTP 422, too large),
# and git-over-HTTPS push is unavailable in this environment. Instead it
# is downloaded at build time from the release asset
# https://github.com/aliporcins/AutoBuild-Actions/releases/download/ax3000t-112m-clean-assets/clash_meta
# and verified (size + SHA256 + ELF + version string) below, then placed
# at files/etc/openclash/core/clash_meta so it is baked into /rom the
# same way. OpenClash reads all 4 directly from /rom at startup -- no
# download, no /tmp, no symlinks. The overlay's only boot-time item is
# the single uci-defaults first-boot script gated below (firewall
# device + dropbear + boot-state + OpenClash overlay guard): NO
# rc.local, NO init scripts, nothing copies anything to /tmp, nothing
# creates symlinks. (The old /tmp symlink scheme and its hooks are gone
# by design.)
mkdir -p files/etc/openclash/core
cp -a "$GITHUB_WORKSPACE/Files-ax3000t-112m/." files/
# The overlay must contain ONLY the 3 Geo files -- fail loudly if
# anything else (a hook, a script, a config) sneaks in.
OVERLAY_COUNT=$(find files/etc/openclash -type f | wc -l)
[ "$OVERLAY_COUNT" -eq 3 ] || { echo "ERROR: overlay must contain exactly 3 files under etc/openclash, found $OVERLAY_COUNT"; find files/etc/openclash -type f; exit 1; }
# v12.7-clean: exactly ONE uci-defaults script ships (user-approved
# first-boot defaults: tailscale0 -> LAN zone via device, dropbear
# listen on all interfaces; v12.8 adds boot-state persistence, the
# OpenClash overlay guard and logger/non-zero-exit on failure).
# Anything else in uci-defaults fails.
[ -f files/etc/uci-defaults/99-tailscale-firstboot ] || { echo "ERROR: uci-defaults 99-tailscale-firstboot missing from overlay (v12.8)"; exit 1; }
[ "$(find files/etc/uci-defaults -type f | wc -l)" -eq 1 ] || { echo "ERROR: overlay must contain exactly 1 uci-defaults script"; find files/etc/uci-defaults -type f; exit 1; }
[ -x files/etc/uci-defaults/99-tailscale-firstboot ] || { echo "ERROR: uci-defaults 99-tailscale-firstboot not executable"; exit 1; }
sh -n files/etc/uci-defaults/99-tailscale-firstboot || { echo "ERROR: uci-defaults 99-tailscale-firstboot fails shell syntax check"; exit 1; }
grep -q 'add_list "firewall.@zone\[$i\].device=tailscale0"' files/etc/uci-defaults/99-tailscale-firstboot || { echo "ERROR: uci-defaults missing tailscale0 device add_list (v12.8)"; exit 1; }
grep -q 'delete dropbear.@dropbear\[0\].Interface' files/etc/uci-defaults/99-tailscale-firstboot || { echo "ERROR: uci-defaults missing dropbear Interface delete (v12.8)"; exit 1; }
# v12.8: boot-state persistence (settings.enabled), OpenClash overlay
# guard (clash_meta), logger on actions, non-zero exit on failure.
grep -q 'tailscale.settings.enabled' files/etc/uci-defaults/99-tailscale-firstboot || { echo "ERROR: uci-defaults missing settings.enabled boot-state handling (v12.8)"; exit 1; }
grep -q 'clash_meta' files/etc/uci-defaults/99-tailscale-firstboot || { echo "ERROR: uci-defaults missing OpenClash overlay guard (clash_meta, v12.8)"; exit 1; }
grep -q 'logger -t tailscale-firstboot' files/etc/uci-defaults/99-tailscale-firstboot || { echo "ERROR: uci-defaults missing logger calls (v12.8)"; exit 1; }
grep -q 'exit "$rc"' files/etc/uci-defaults/99-tailscale-firstboot || { echo "ERROR: uci-defaults missing non-zero exit path (v12.8)"; exit 1; }
# v12.9: image keep.d for OpenClash must be the narrowed user-data
# list, byte-identical to the list the patched uci-defaults writes
# (section 1b2). Whole-directory /etc/openclash/ here would back up
# clash_meta+Geo (~85MB) on the next sysupgrade.
[ -f files/lib/upgrade/keep.d/luci-app-openclash ] || { echo "ERROR: overlay missing lib/upgrade/keep.d/luci-app-openclash (v12.9)"; exit 1; }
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
diff -u /tmp/keepd-openclash-expected files/lib/upgrade/keep.d/luci-app-openclash || { echo "ERROR: overlay keep.d/luci-app-openclash differs from narrowed list (v12.9)"; exit 1; }
if grep -qx '/etc/openclash/' files/lib/upgrade/keep.d/luci-app-openclash; then echo "ERROR: overlay keep.d still whole-directory (v12.9)"; exit 1; fi
if grep -q 'core/clash_meta\|Country.mmdb\|GeoIP.dat\|GeoSite.dat' files/lib/upgrade/keep.d/luci-app-openclash; then echo "ERROR: overlay keep.d must not list core/Geo (v12.9)"; exit 1; fi
echo "overlay keep.d OK: luci-app-openclash narrowed (user data only, no core/Geo)"
# v12.10: image keep.d for HomeProxy + sing-box must be the narrowed
# config-only lists. HomeProxy's package conffiles also list
# /etc/homeproxy/ruleset/ (downloaded .srs rule-sets, re-downloadable,
# can be MBs) -- deliberately NOT in keep.d (v12.8 whole-dir lesson).
# sing-box conffiles list /etc/sing-box/ whole-dir -- narrowed here to
# the config file only.
[ -f files/lib/upgrade/keep.d/luci-app-homeproxy ] || { echo "ERROR: overlay missing lib/upgrade/keep.d/luci-app-homeproxy (v12.10)"; exit 1; }
cat > /tmp/keepd-homeproxy-expected <<'KEEPEOF'
/etc/config/homeproxy
/etc/homeproxy/certs/
/etc/homeproxy/resources/direct_list.txt
/etc/homeproxy/resources/proxy_list.txt
KEEPEOF
diff -u /tmp/keepd-homeproxy-expected files/lib/upgrade/keep.d/luci-app-homeproxy || { echo "ERROR: overlay keep.d/luci-app-homeproxy differs from narrowed list (v12.10)"; exit 1; }
if grep -q 'ruleset' files/lib/upgrade/keep.d/luci-app-homeproxy; then echo "ERROR: overlay keep.d/luci-app-homeproxy must not list ruleset/ (v12.10)"; exit 1; fi
[ -f files/lib/upgrade/keep.d/sing-box ] || { echo "ERROR: overlay missing lib/upgrade/keep.d/sing-box (v12.10)"; exit 1; }
cat > /tmp/keepd-singbox-expected <<'KEEPEOF'
/etc/config/sing-box
/etc/sing-box/config.json
KEEPEOF
diff -u /tmp/keepd-singbox-expected files/lib/upgrade/keep.d/sing-box || { echo "ERROR: overlay keep.d/sing-box differs from narrowed list (v12.10)"; exit 1; }
if grep -qx '/etc/sing-box/' files/lib/upgrade/keep.d/sing-box; then echo "ERROR: overlay keep.d/sing-box whole-directory (v12.10)"; exit 1; fi
echo "overlay keep.d OK: luci-app-homeproxy + sing-box narrowed (config only, no rulesets)"
# v12.12: image keep.d for autoreboot/ttyd/etherwake must be the
# config-file-only lists (whole-dir would back up junk on sysupgrade,
# v12.8 lesson). Package conffiles generate matching keep.d entries;
# the overlay copies pin the exact content.
for kd in luci-app-autoreboot:/etc/config/autoreboot ttyd:/etc/config/ttyd etherwake:/etc/config/etherwake; do
	kd_name="${kd%%:*}"; kd_path="${kd#*:}"
	[ -f "files/lib/upgrade/keep.d/$kd_name" ] || { echo "ERROR: overlay missing lib/upgrade/keep.d/$kd_name (v12.12)"; exit 1; }
	[ "$(cat "files/lib/upgrade/keep.d/$kd_name")" = "$kd_path" ] || { echo "ERROR: overlay keep.d/$kd_name is not exactly $kd_path (v12.12)"; cat "files/lib/upgrade/keep.d/$kd_name"; exit 1; }
done
echo "overlay keep.d OK: luci-app-autoreboot + ttyd + etherwake config-only (v12.12)"
# v12.9: overlay guard must be SHA-based, not size-only.
grep -q 'SHA256 identical to rom' files/etc/uci-defaults/99-tailscale-firstboot || { echo "ERROR: uci-defaults overlay guard not SHA-based (v12.9)"; exit 1; }
if grep -q 'same size as rom' files/etc/uci-defaults/99-tailscale-firstboot; then echo "ERROR: uci-defaults still size-only guard (v12.9)"; exit 1; fi
[ ! -e files/etc/rc.local ] || { echo "ERROR: rc.local must not ship in v12.9-clean (no hooks)"; exit 1; }
[ ! -e files/etc/init.d ] || { echo "ERROR: init.d must not ship in v12.9-clean (no custom init)"; exit 1; }
[ ! -e files/etc/config ] || { echo "ERROR: etc/config must not ship in v12.9-clean (no baked configs)"; exit 1; }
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
echo "overlay OK: 4 real files in /rom (GeoSite 4356022 + GeoIP 16546071 + Country.mmdb 7650367 + clash_meta v1.19.34 57344126, all SHA256 verified) + 1 uci-defaults first-boot script (v12.8: firewall + dropbear + boot-state + overlay guard)"
# 4b. Tailscale 1.106.4 self-built multicall binary (v12.7-clean, unchanged in v12.8).
# v12.6 shipped the official static binaries (tailscaled 41,497,793 B
# + real CLI 32,075,908 B): image 73MB, overlay only 4MB free. The
# official distribution is two unstripped binaries with no CLI
# dispatch in the daemon. Building from source the OpenWrt way --
# ts_include_cli (CLI embedded in tailscaled, `tailscale` is a
# symlink dispatching on argv[0]) + feature-omit tags + strip --
# yields ONE ~25MB binary (locally test-built 2026-12-11 before this
# change was pushed; size gate below fails the build if the tags do
# not take effect). Same Tailscale version as v12.6 (1.106.4, tag
# commit 495fc46e0376ace00c2c941cafd9d43a7be01e73), only the
# packaging changes. No UPX (known segfault bug with packed
# tailscaled; squashfs compresses the binary anyway).
# The 24.10 feed Go is 1.23 and 1.106.4 go.mod requires Go 1.27.4,
# so download the official Go 1.27.4 toolchain (SHA256 verified,
# go.dev) into a temp dir and compile with it. Go + Tailscale source
# are build-time only and never enter the firmware. The feed package
# still provides /etc/init.d/tailscale + /etc/config/tailscale; the
# files/ overlay binary wins over the feed binary at image build.
# Omit tags (each verified present in the v1.106.4 feature registry
# feature/featuretags/featuretags.go on 2026-12-11; the gate loop
# below re-verifies against the cloned source so a future tag rename
# fails loudly instead of silently building a fat binary):
#   aws (AWS integration), bird (BGP), tap (L2 ethernet),
#   kube (Kubernetes), taildrop (file sending), tpm (TPM),
#   webclient (web UI), systray (Linux tray).
# Kept deliberately: osrouter, advertiseroutes, useroutes, ssh, dns
# (MagicDNS), nattraversal -- subnet routing, accept-routes, Tailscale
# SSH and MagicDNS must keep working.
mkdir -p files/usr/sbin
TS_TAGS="ts_include_cli,ts_omit_aws,ts_omit_bird,ts_omit_tap,ts_omit_kube,ts_omit_taildrop,ts_omit_tpm,ts_omit_webclient,ts_omit_systray"
# Work dir inside the tree, not /tmp: Go build temp needs more room
# than a small tmpfs /tmp offers (local test build hit ENOSPC there).
TS_WORK="$(mktemp -d "$PWD/.tsbuild.XXXXXX")"
mkdir -p "$TS_WORK/tmp"
TS_OUT="$PWD/files/usr/sbin/tailscaled"
curl -fsSL -o "$TS_WORK/go1.27.4.linux-amd64.tar.gz" https://go.dev/dl/go1.27.4.linux-amd64.tar.gz || { echo "ERROR: Go 1.27.4 download failed"; exit 1; }
echo "7226736c2339719cda28fbf3a54d71aa63bcefe376e98cef00034268dab24840  $TS_WORK/go1.27.4.linux-amd64.tar.gz" | sha256sum -c - || { echo "ERROR: Go 1.27.4 tarball SHA256 mismatch"; exit 1; }
tar -xzf "$TS_WORK/go1.27.4.linux-amd64.tar.gz" -C "$TS_WORK" || { echo "ERROR: Go 1.27.4 extract failed"; exit 1; }
"$TS_WORK/go/bin/go" version | grep -q "go1.27.4" || { echo "ERROR: downloaded Go is not 1.27.4"; exit 1; }
git clone -q --depth 1 --branch v1.106.4 https://github.com/tailscale/tailscale.git "$TS_WORK/tailscale-src" || { echo "ERROR: Tailscale v1.106.4 source clone failed"; exit 1; }
[ "$(git -C "$TS_WORK/tailscale-src" rev-parse HEAD)" = "495fc46e0376ace00c2c941cafd9d43a7be01e73" ] || { echo "ERROR: Tailscale source HEAD is not the v1.106.4 tag commit"; exit 1; }
grep -q "^go 1.27.4$" "$TS_WORK/tailscale-src/go.mod" || { echo "ERROR: Tailscale go.mod does not require go 1.27.4 as expected"; exit 1; }
for tag in ts_include_cli ts_omit_aws ts_omit_bird ts_omit_tap ts_omit_kube ts_omit_taildrop ts_omit_tpm ts_omit_webclient ts_omit_systray; do
	grep -rqw --include='*.go' "$tag" "$TS_WORK/tailscale-src" || { echo "ERROR: build tag $tag not found in Tailscale v1.106.4 source (renamed?)"; exit 1; }
done
echo "tailscale build tags OK: $TS_TAGS (all verified in v1.106.4 source)"
(cd "$TS_WORK/tailscale-src" && PATH="$TS_WORK/go/bin:$PATH" GOTOOLCHAIN=local TMPDIR="$TS_WORK/tmp" GOTMPDIR="$TS_WORK/tmp" GOPATH="$TS_WORK/gopath" GOCACHE="$TS_WORK/gocache" CGO_ENABLED=0 GOOS=linux GOARCH=arm64 TAGS="$TS_TAGS" ./build_dist.sh --strip -o "$TS_OUT" ./cmd/tailscaled) || { echo "ERROR: Tailscale multicall build failed"; exit 1; }
# Go module cache files/dirs are read-only (0444/0555); plain rm -rf
# fails with Permission denied and kills the step (run 48740228109).
chmod -R u+w "$TS_WORK" 2>/dev/null || true
rm -rf "$TS_WORK"
chmod 755 files/usr/sbin/tailscaled
ln -sf tailscaled files/usr/sbin/tailscale
[ -x files/usr/sbin/tailscaled ] || { echo "ERROR: tailscaled not executable in tree files/"; exit 1; }
[ -L files/usr/sbin/tailscale ] || { echo "ERROR: tailscale must be a symlink to the multicall tailscaled (ts_include_cli)"; exit 1; }
[ "$(readlink files/usr/sbin/tailscale)" = "tailscaled" ] || { echo "ERROR: tailscale symlink does not point at tailscaled"; exit 1; }
TS_SIZE="$(stat -c%s files/usr/sbin/tailscaled)"
echo "tailscaled multicall size: $TS_SIZE bytes"
# Size gate: official daemon alone was 41,497,793 B. A multicall build
# with working omit tags is ~25MB. Above 35MB means the tags did not
# take effect -- fail rather than ship another 73MB image. Below 10MB
# would mean something essential was stripped -- also fail.
[ "$TS_SIZE" -le 35000000 ] || { echo "ERROR: tailscaled multicall too large ($TS_SIZE > 35000000, omit tags ineffective?)"; exit 1; }
[ "$TS_SIZE" -ge 10000000 ] || { echo "ERROR: tailscaled multicall suspiciously small ($TS_SIZE < 10000000)"; exit 1; }
grep -aq "1.106.4" files/usr/sbin/tailscaled || { echo "ERROR: tailscaled version string mismatch (expected 1.106.4)"; exit 1; }
if command -v file >/dev/null 2>&1; then
	file files/usr/sbin/tailscaled | grep -q "ARM aarch64" || { echo "ERROR: tailscaled is not ARM aarch64 ELF"; exit 1; }
fi
echo "tailscaled OK: 1.106.4 self-built multicall $TS_SIZE B, aarch64, ts_include_cli + omit tags + strip, tailscale -> tailscaled symlink"
# Tailscale init gate (v11.7 correction, carried into v12.8-clean):
# TS_ACCEPT_DNS is a containerboot-only variable (Tailscale's official
# container launcher). tailscaled does NOT read it -- and procd keeps
# only the LAST `procd_set_param env` line, so adding it clobbers
# TS_DEBUG_FIREWALL_MODE, tailscaled falls back to iptables mode,
# cannot exec `iptables` (not installed), and crash-loops (live-proven
# 2026-12-08). This block does NOT patch the init; it only gates: the
# feed init must carry TS_DEBUG_FIREWALL_MODE and must NOT contain
# TS_ACCEPT_DNS, so a future re-add fails loudly.
TS_INIT="feeds/packages/net/tailscale/files/tailscale.init"
[ -f "$TS_INIT" ] || { echo "ERROR: tailscale init missing: $TS_INIT (feed layout moved?)"; exit 1; }
grep -q 'procd_set_param env TS_DEBUG_FIREWALL_MODE=' "$TS_INIT" || { echo "ERROR: tailscale init anchor moved (expected procd_set_param env TS_DEBUG_FIREWALL_MODE=) -- re-verify the feed init before patching"; exit 1; }
! grep -q 'TS_ACCEPT_DNS' "$TS_INIT" || { echo "ERROR: TS_ACCEPT_DNS must not appear in tailscale init (v11.7: containerboot-only var, clobbers TS_DEBUG_FIREWALL_MODE and crash-loops the daemon)"; exit 1; }
echo "tailscale init OK: TS_DEBUG_FIREWALL_MODE intact, no TS_ACCEPT_DNS (v11.7 correction)"

# ---------------------------------------------------------------- 5. reverse gates (removed packages must not be selected)
# Fail the build if any of these is selected in the input .config.
for pkg in luci-app-passwall passwall daed luci-app-daed adguardhome luci-app-adguardhome luci-app-ramfree luci-app-tailscale-community luci-i18n-tailscale-community-zh-cn luci-app-totp usteer umdns v2ray-geoip v2ray-geosite cloudflared luci-app-cloudflared miniupnpd-nftables luci-app-upnp nlbwmon luci-app-nlbwmon; do
	if grep -q "^CONFIG_PACKAGE_${pkg}=y" .config; then echo "ERROR: ${pkg} must not ship in v12.12-clean"; exit 1; fi
done
echo "reverse gates OK: none of the removed packages selected"

# ---------------------------------------------------------------- 5b. sing-box-tiny + HomeProxy (v12.10-clean)
# Seed symbols must be present pre-defconfig (workflow re-gates them
# post-defconfig); the FULL sing-box package must NOT be selected
# (tiny PROVIDES sing-box for HomeProxy's dep and CONFLICTS full).
for pkg in sing-box-tiny luci-app-homeproxy luci-i18n-homeproxy-zh-cn ucode-mod-digest; do
	grep -q "^CONFIG_PACKAGE_${pkg}=y" .config || { echo "ERROR: .config missing CONFIG_PACKAGE_${pkg}=y (v12.10)"; exit 1; }
done
if grep -q "^CONFIG_PACKAGE_sing-box=y" .config; then echo "ERROR: full sing-box selected in seed (v12.10 ships sing-box-tiny only)"; exit 1; fi
for tag in CLASH_API GVISOR QUIC UTLS WIREGUARD; do
	grep -q "^CONFIG_SING_BOX_TINY_BUILD_${tag}=y" .config || { echo "ERROR: .config missing CONFIG_SING_BOX_TINY_BUILD_${tag}=y (v12.10)"; exit 1; }
done
if grep -q "^CONFIG_SING_BOX_TINY_BUILD_TAILSCALE=y" .config; then echo "ERROR: embedded Tailscale endpoint must not build (v12.10)"; exit 1; fi
# Feed packages must exist with the expected shape (fail fast on feed
# moves instead of shipping a silently different sing-box).
SB_MK="feeds/packages/net/sing-box/Makefile"
[ -f "$SB_MK" ] || { echo "ERROR: sing-box Makefile missing: $SB_MK (feed layout moved?)"; exit 1; }
grep -q 'PKG_NAME:=sing-box' "$SB_MK" || { echo "ERROR: sing-box feed Makefile does not look like sing-box"; exit 1; }
grep -q 'define Package/sing-box-tiny' "$SB_MK" || { echo "ERROR: sing-box-tiny variant missing from feed Makefile (v12.10)"; exit 1; }
grep -q 'PROVIDES:=sing-box' "$SB_MK" || { echo "ERROR: sing-box-tiny no longer PROVIDES sing-box (HomeProxy dep would pull full)"; exit 1; }
echo "sing-box feed version: $(grep -m1 '^PKG_VERSION:=' "$SB_MK")"
# v12.11: narrow sing-box conffiles at the generation source. The
# feed conffiles list /etc/sing-box/ whole-dir, so the package
# keep.d/sing-box-tiny backs up the whole directory on sysupgrade
# (v12.10 observation; v12.8 whole-dir lesson). Patch to the config
# file only, matching the image keep.d/sing-box list (section 4).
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
grep -qx '/etc/sing-box/config.json' "$SB_MK" || { echo "ERROR: sing-box conffiles narrowing missing after patch (v12.11)"; exit 1; }
if grep -qx '/etc/sing-box/' "$SB_MK"; then echo "ERROR: sing-box conffiles still whole-directory /etc/sing-box/ after patch (v12.11)"; exit 1; fi
echo "sing-box conffiles OK: narrowed to config only at generation source (v12.11)"
# Default OFF: feed sing-box config ships enabled '0'.
grep -q "option enabled '0'" feeds/packages/net/sing-box/files/sing-box.conf || { echo "ERROR: sing-box default config is not enabled=0 (v12.10 default-off)"; exit 1; }
HP_MK="feeds/luci/applications/luci-app-homeproxy/Makefile"
[ -f "$HP_MK" ] || { echo "ERROR: luci-app-homeproxy Makefile missing: $HP_MK (feed layout moved?)"; exit 1; }
grep -q '+sing-box' "$HP_MK" || { echo "ERROR: luci-app-homeproxy no longer depends on +sing-box"; exit 1; }
# Default OFF: HomeProxy ships main_node 'nil' (start_service no-ops)
# and server enabled '0'.
grep -q "option main_node 'nil'" feeds/luci/applications/luci-app-homeproxy/root/etc/config/homeproxy || { echo "ERROR: homeproxy default main_node is not nil (v12.10 default-off)"; exit 1; }
echo "sing-box-tiny + homeproxy OK: seed symbols present, full sing-box absent, no embedded Tailscale, both default OFF (v12.10)"

# ---------------------------------------------------------------- 5c. ttyd web terminal + Wake-on-LAN (v12.12-clean)
# Seed symbols must be present pre-defconfig (workflow re-gates
# post-defconfig). ttyd feed default is ENABLED (config ships no
# enable option and the init validates enable:bool:1), so patch the
# feed default config to enable '0' here; interface stays '@lan'
# (LAN device only, never WAN) and command stays '/bin/login'
# (root password required, no passwordless shell). User enables it
# in LuCI Services -> Terminal.
for pkg in ttyd luci-app-ttyd luci-i18n-ttyd-zh-cn etherwake luci-app-wol luci-i18n-wol-zh-cn; do
	grep -q "^CONFIG_PACKAGE_${pkg}=y" .config || { echo "ERROR: .config missing CONFIG_PACKAGE_${pkg}=y (v12.12)"; exit 1; }
done
TTYD_MK="feeds/packages/utils/ttyd/Makefile"
[ -f "$TTYD_MK" ] || { echo "ERROR: ttyd Makefile missing: $TTYD_MK (feed layout moved?)"; exit 1; }
grep -q 'PKG_NAME:=ttyd' "$TTYD_MK" || { echo "ERROR: ttyd feed Makefile does not look like ttyd"; exit 1; }
grep -qx '/etc/config/ttyd' "$TTYD_MK" || { echo "ERROR: ttyd conffiles missing /etc/config/ttyd (v12.12 keep.d)"; exit 1; }
echo "ttyd feed version: $(grep -m1 '^PKG_VERSION:=' "$TTYD_MK")"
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
grep -q "option enable '0'" "$TTYD_CONF" || { echo "ERROR: ttyd default enable=0 missing after patch (v12.12)"; exit 1; }
grep -q "option interface '@lan'" "$TTYD_CONF" || { echo "ERROR: ttyd interface is not @lan (v12.12 LAN-only)"; exit 1; }
grep -q "option command '/bin/login'" "$TTYD_CONF" || { echo "ERROR: ttyd command is not /bin/login (v12.12 password login)"; exit 1; }
TTYD_INIT="feeds/packages/utils/ttyd/files/ttyd.init"
grep -q "'enable:bool:1'" "$TTYD_INIT" || { echo "ERROR: ttyd init enable default anchor moved (re-verify default-off logic)"; exit 1; }
grep -q '\[ "$enable" = 0 \] && return 1' "$TTYD_INIT" || { echo "ERROR: ttyd init does not honor enable=0 (v12.12)"; exit 1; }
EW_MK="feeds/packages/net/etherwake/Makefile"
[ -f "$EW_MK" ] || { echo "ERROR: etherwake Makefile missing: $EW_MK (feed layout moved?)"; exit 1; }
grep -q 'PKG_NAME:=etherwake' "$EW_MK" || { echo "ERROR: etherwake feed Makefile does not look like etherwake"; exit 1; }
grep -qx '/etc/config/etherwake' "$EW_MK" || { echo "ERROR: etherwake conffiles missing /etc/config/etherwake (v12.12 keep.d)"; exit 1; }
[ -f feeds/luci/applications/luci-app-ttyd/Makefile ] || { echo "ERROR: luci-app-ttyd missing from luci feed (v12.12)"; exit 1; }
[ -f feeds/luci/applications/luci-app-wol/Makefile ] || { echo "ERROR: luci-app-wol missing from luci feed (v12.12)"; exit 1; }
echo "ttyd + wol OK: seed symbols present, ttyd default OFF @lan /bin/login, etherwake conffiles (v12.12)"

# Tailscale feed package (init script + config) is still required --
# the daemon binary itself is self-built (see 4b), but without the
# feed package there is no init or
# config. Fail fast if the feed does not provide it, so a silent feed
# move never ships an image without Tailscale.
[ -d package/feeds/packages/tailscale ] || { echo "ERROR: tailscale missing from packages feed (feed layout moved?)"; exit 1; }
grep -q 'PKG_NAME:=tailscale' package/feeds/packages/tailscale/Makefile || { echo "ERROR: tailscale feed Makefile does not look like tailscale"; exit 1; }
echo "tailscale OK: official packages feed provides the daemon"

echo "=== AX3000T-112m clean DiyScript done: autoreboot (default OFF) + ttyd (default OFF, @lan) + wol (v12.12) + sing-box-tiny + homeproxy (default OFF, v12.10) + openclash 0.48.002 + guide fix + keep.d narrowed + tailscale-simple 0.5.0-r6 (cache writer bundled+hardened, manual refresh, firewall detection, login tri-state + guard + logged-out pass, stopped-state UI收拢, keep.d) + tailscale 1.106.4 self-built multicall + uci-defaults first-boot (firewall device + dropbear + boot-state + SHA overlay guard) + defaults 192.168.3.1/AX3000T + DTS + filogic.mk + platform.sh + 4 baked files + reverse gates ==="
