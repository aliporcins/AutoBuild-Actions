# luci-app-tailscale-simple -- 3000T 手写极简 Tailscale 面板（Lua LuCI）
# 2026-12-03 用户定：手写一个极简面板。不用 Lean 老包（来源不受信），
# 不用 ucode 版 luci-app-tailscale-community（24.10 的 Lua LuCI 认不了）。
# 只做四件事：状态显示、启停、登录授权链接、子网路由显示。
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-tailscale-simple
PKG_VERSION:=0.1.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT
PKG_MAINTAINER:=handwritten

LUCI_TITLE:=LuCI Tailscale 极简面板（手写）
LUCI_DEPENDS:=+luci-base +tailscale
LUCI_PKGARCH:=all

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt-Luci
$(eval $(call BuildPackage,$(PKG_NAME)))
