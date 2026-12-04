# luci-app-tailscale-simple -- 3000T 手写 Tailscale 面板（Lua LuCI）
# 2026-12-03 用户定：手写一个极简面板。不用 Lean 老包（来源不受信），
# 不用 ucode 版 luci-app-tailscale-community（24.10 的 Lua LuCI 认不了）。
# 只做四件事：状态显示、启停、登录授权链接、子网路由显示。
# 0.2.0 (2026-12-04, v4)：按钮状态联动（运行中禁用启动、未运行禁用
# 停止/重启）、新增重启按钮、标题去掉「极简」、节点列表改 HTML 表格、
# 连接信息改「最后在线」（JSON 解析 tailscale status，离线节点显示
# 最后在线时间）、藏 Health check 噪音行、服务状态加绿/灰点、
# 子网路由加 Tailscale 后台跳转链接、授权链接仅未登录时显示。
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-tailscale-simple
PKG_VERSION:=0.2.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT
PKG_MAINTAINER:=handwritten

LUCI_TITLE:=LuCI Tailscale 面板（手写）
LUCI_DEPENDS:=+luci-base +tailscale
LUCI_PKGARCH:=all

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt-Luci
$(eval $(call BuildPackage,$(PKG_NAME)))
