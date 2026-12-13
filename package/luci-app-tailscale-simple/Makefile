# luci-app-tailscale-simple -- AX6000/3000T 手写 Tailscale 面板（Lua LuCI）
# 2026-12-03 用户定：手写一个极简面板。不用 Lean 老包（来源不受信），
# 不用 ucode 版 luci-app-tailscale-community（24.10 的 Lua LuCI 认不了）。
# 只做四件事：状态显示、启停、登录授权链接、子网路由显示。
# 0.2.0 (2026-12-04, 3000T v4)：按钮状态联动、新增重启按钮、标题去
# 掉「极简」、节点列表改 HTML 表格、连接信息改「最后在线」、藏 Health
# check 噪音行、服务状态加绿/灰点、子网路由加 Tailscale 后台跳转链接、
# 授权链接仅未登录时显示。
# 0.3.0 (2026-12-04)：停止动作加轮询等待（修「停止失败」误报）、
# 进度条（点启停时显示动画并禁用按钮防重复点）。
# 0.4.0 (2026-12-04)：节点表加「允许访问局域网」勾选（nft 表
# inet ts_lan_filter 拦截被禁 IP 到 192.168.2.0/24 的流量，状态文件
# /etc/tailscale-lan-blocked）；init 脚本开机按状态文件重建规则。
# 0.4.1 (2026-12-04)：启动/重启动作也加轮询等待（修「启动失败」
# 误报，同款漏网）；进度条改 0%→100% 注满式。
# 0.4.2 (2026-12-04)：修「点启动/停止均无效果」——JS 原先把全部按钮
# （含当前点的那个）都禁用，被禁用的 submit 按钮其 name/value 不会
# 被提交，服务端收不到 action 参数就什么都不做；现只禁用其他按钮。
# 0.4.3 (2026-12-04)：子网路由显示批准状态（读 Self.AllowedIPs，有
# 192.168.2.0/24 即绿色「✓ 已批准并生效」）；状态区加 Tailscale 版本
# 号（tailscale version 首行）；操作区加「刷新状态」按钮。
# 0.5.0 (2026-12-07，v11.5；用户 2026-12-07 08:03 批准)：修 UI 加载慢
# ——页面不再实时调 `tailscale status`（3000T 实测 8.31 秒），改读
# /usr/bin/tailscale-status-cache 手动刷新写入的 /tmp 缓存；「刷新
# 状态」改成 POST 立即重查；加「去官网管理设备」按钮
# （https://login.tailscale.com/admin/machines）。
# 0.5.0-r2 (2026-12-10，v12.5-clean)：包内新增 root/usr/bin/
# tailscale-status-cache（v11.x 原件，SHA256 0cf0ee5a0069fd7586c1005d3a0d34ca28a91ae91fc9a899e2e346719646a05e，
# 未改一字），手动「刷新状态」可用；仍无 cron、无钩子。PKG_RELEASE
# 1→2（仅打包变更，面板代码仍是 0.5.0）。
# 0.5.0-r3 (2026-12-11，v12.7-clean)：面板加防火墙放行检测（读 nft
# 实际生效规则）、修正过时文案（无 cron、手动刷新）、未登录授权
# 链接更醒目。PKG_RELEASE 2→3。
# 0.5.0-r4 (2026-12-11，v12.8-clean)：登录三态（已登录/未登录/
# 服务未运行，停机不报未登录、不挂旧授权链接、不给一键登录）、
# 上次 IP 持久化、login 防呆（已有登录态不跑 tailscale up）、
# up 补 --accept-routes、up_in_progress 纯 Lua 遍历 /proc 修
# pgrep 自匹配、停机也读缓存/资源并标过期、防火墙行停机按实际
# 规则显示；缓存脚本加锁+唯一 tmp+timeout（手动刷新，无 cron）；
# 新增 keep.d 保留局域网拦截名单与上次 IP。PKG_RELEASE 3→4。
# 0.5.0-r5 (2026-12-12，v12.9-clean)：login 防呆放行登出态——缓存
# BackendState=NeedsLogin 或 "Logged out" 时压过 state Config/上次
# IP 陈旧证据，放行 tailscale up。PKG_RELEASE 4→5。
# AX6000 v9 同步注记（2026-12-13）：本包由 3000T 0.5.0-r6 移植，LAN
# 网段 192.168.3.0/24→192.168.2.0/24；up 不带 --accept-routes（AP 与
# 主路由同网段，接受子网路由有冲突风险；3000T r4 起带，6000 不带）；
# 资源行 clash_meta RSS 改 sing-box RSS（v9 去 OpenClash）。版本号与
# 3000T 同步保持 0.5.0-r6。
# 0.5.0-r6 (2026-12-12，v12.11-clean)：停机态 UI 收拢——停机只
# 显示未运行+上次 IP（合并一行）+启动按钮+系统内存，隐藏缓存的
# 已连接节点/子网路由/状态缓存行、tailscaled 内存行、登录授权
# 说明行；运行态/未登录态不变。PKG_RELEASE 5→6。
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-tailscale-simple
PKG_VERSION:=0.5.0
PKG_RELEASE:=6
PKG_LICENSE:=MIT
PKG_MAINTAINER:=handwritten

LUCI_TITLE:=LuCI Tailscale 面板（手写）
LUCI_DEPENDS:=+luci-base +tailscale
LUCI_PKGARCH:=all

include $(TOPDIR)/feeds/luci/luci.mk

# v12.8-clean (r4; install section added in v12.5-clean): explicit install section. This OVERRIDES luci.mk's
# default Package/$(PKG_NAME)/install (a later define wins in make),
# so it replicates the default verbatim for this package (luasrc +
# root/ copy, cp -pR preserves modes) and adds ONE explicit step:
# install the bundled cache writer to /usr/bin with mode 0755.
# The root/ copy above would also carry it (root/usr/bin/ is part of
# the tree), but the explicit INSTALL_BIN guarantees the mode even if
# the copy ever lost it. No cron, no hooks -- the panel's manual
# "refresh status" action runs this script. The root/ copy also
# carries lib/upgrade/keep.d/luci-app-tailscale-simple (r4).
define Package/$(PKG_NAME)/install
	$(INSTALL_DIR) $(1)$(LUCI_LIBRARYDIR)
	cp -pR $(PKG_BUILD_DIR)/luasrc/* $(1)$(LUCI_LIBRARYDIR)/
	$(FIND) $(1)$(LUCI_LIBRARYDIR)/ -type f -name '*.luadoc' | $(XARGS) rm
	$(if $(CONFIG_LUCI_SRCDIET),$(call SrcDiet,$(1)$(LUCI_LIBRARYDIR)/),true)
	$(call SubstituteVersion,$(1)$(LUCI_LIBRARYDIR)/)
	$(INSTALL_DIR) $(1)/
	cp -pR $(PKG_BUILD_DIR)/root/* $(1)/
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/root/usr/bin/tailscale-status-cache $(1)/usr/bin/tailscale-status-cache
endef

# call BuildPackage - OpenWrt-Luci
$(eval $(call BuildPackage,$(PKG_NAME)))
