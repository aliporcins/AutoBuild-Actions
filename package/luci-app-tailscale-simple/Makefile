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
# inet ts_lan_filter 拦截被禁 IP 到 192.168.3.0/24 的流量，状态文件
# /etc/tailscale-lan-blocked）；init 脚本开机按状态文件重建规则。
# 0.4.1 (2026-12-04)：启动/重启动作也加轮询等待（修「启动失败」
# 误报，同款漏网）；进度条改 0%→100% 注满式。
# 0.4.2 (2026-12-04)：修「点启动/停止均无效果」——JS 原先把全部按钮
# （含当前点的那个）都禁用，被禁用的 submit 按钮其 name/value 不会
# 被提交，服务端收不到 action 参数就什么都不做；现只禁用其他按钮。
# 0.4.3 (2026-12-04)：子网路由显示批准状态（读 Self.AllowedIPs，有
# 192.168.3.0/24 即绿色「✓ 已批准并生效」）；状态区加 Tailscale 版本
# 号（tailscale version 首行）；操作区加「刷新状态」按钮。
# 0.5.0 (2026-12-07，v11.5；用户 2026-12-07 08:03 批准)：修 UI 加载慢
# ——页面不再实时调 `tailscale status`（3000T 实测 8.31 秒），改读
# /usr/bin/tailscale-status-cache 每 5 分钟刷新的 /tmp 缓存；「刷新
# 状态」改成 POST 立即重查；加「去官网管理设备」按钮
# （https://login.tailscale.com/admin/machines）。
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-tailscale-simple
PKG_VERSION:=0.5.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT
PKG_MAINTAINER:=handwritten

LUCI_TITLE:=LuCI Tailscale 面板（手写）
LUCI_DEPENDS:=+luci-base +tailscale
LUCI_PKGARCH:=all

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt-Luci
$(eval $(call BuildPackage,$(PKG_NAME)))
