-- LuCI 控制器：Tailscale 极简面板（手写，2026-12-03 用户定）
-- 只做四件事：状态显示、启停、登录（显示授权链接）、子网路由显示。
-- 不管理节点、不碰 ACL、不做出口节点选择、不调任何外部接口。
-- 不写任何密钥/令牌到页面或文件；授权链接只在运行时从 tailscale up
-- 的输出里取，从不写死。
module("luci.controller.tailscale-simple", package.seeall)

-- 与旧 CBI 页同理：新版 LuCI（ucode 桥）可能不提供全局 _，缺失时退回原串。
local _ = _ or function(s) return s end

local UP_LOG = "/tmp/tailscale-simple-up.log"
local LAN_ROUTE = "192.168.2.0/24"

local function trim(s)
	return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function exec_out(cmd)
	local sys = require("luci.sys")
	return trim(sys.exec(cmd .. " 2>&1"))
end

local function daemon_running()
	local sys = require("luci.sys")
	return sys.call("pidof tailscaled >/dev/null 2>&1") == 0
end

-- 授权链接只认 tailscale up 输出里的 login.tailscale.com 链接，
-- 且只取字母数字部分，防止日志里的其他字符混进来。
local function read_up_log_url()
	local f = io.open(UP_LOG, "r")
	if not f then return nil end
	local data = f:read("*a") or ""
	f:close()
	return data:match("https://login%.tailscale%.com/a/[A-Za-z0-9]+")
end

local function up_in_progress()
	local sys = require("luci.sys")
	return sys.call("pgrep -f 'tailscale up' >/dev/null 2>&1") == 0
end

-- 状态：只读展示。tailscale status 的输出本来就不含私钥/令牌，
-- 页面只展示它，不写任何敏感值。
local function get_state()
	local st = {}
	st.running = daemon_running()
	st.ip4 = nil
	st.logged_in = false
	st.status_text = ""
	st.peers = 0
	st.routes_advertised = nil -- true/false/nil(未知)
	st.login_url = read_up_log_url()
	st.up_running = up_in_progress()

	if st.running then
		local ip = exec_out("tailscale ip -4")
		if ip ~= "" and ip:match("^100%.%d+%.%d+%.%d+$") then
			st.ip4 = ip
		end
		local out = exec_out("tailscale status")
		st.status_text = out
		if out:find("Logged out", 1, true) then
			st.logged_in = false
		elseif st.ip4 then
			st.logged_in = true
		end
		-- 节点数：状态输出里以 100. 开头的行数减去本机那一行。
		local total = 0
		for line in (out .. "\n"):gmatch("([^\n]*)\n") do
			if line:match("^100%.%d+%.%d+%.%d+%s") then total = total + 1 end
		end
		st.peers = total > 0 and (total - 1) or 0
		-- 子网路由：debug prefs 里找本机 LAN 段。
		local prefs = exec_out("tailscale debug prefs")
		if prefs:find(LAN_ROUTE, 1, true) then
			st.routes_advertised = true
		elseif prefs ~= "" then
			st.routes_advertised = false
		end
	else
		st.status_text = "tailscaled 未运行。"
	end
	return st
end

function index()
	entry({"admin", "services", "tailscale-simple"}, call("page"), _("Tailscale（极简）"), 60).dependent = false
	entry({"admin", "services", "tailscale-simple", "action"}, call("action"), nil).dependent = true
end

function page()
	luci.template.render("tailscale-simple/overview", get_state())
end

-- 表单提交：start / stop / login。只在完整 LuCI 会话内可达
-- （admin/* 树由 dispatcher 要求登录），与旧 CBI 页的安全姿态一致。
function action()
	local http = require("luci.http")
	local sys = require("luci.sys")
	local act = http.formvalue("action") or ""
	local st = get_state()

	if act == "start" then
		local ok = sys.call("/etc/init.d/tailscale start >/dev/null 2>&1") == 0
		st = get_state()
		if ok and st.running then st.message = "Tailscale 服务已启动。"
		else st.errmsg = "启动失败，请用 SSH 检查 /etc/init.d/tailscale status。" end
	elseif act == "stop" then
		local ok = sys.call("/etc/init.d/tailscale stop >/dev/null 2>&1") == 0
		st = get_state()
		if ok and not st.running then st.message = "Tailscale 服务已停止。"
		else st.errmsg = "停止失败，请用 SSH 检查。" end
	elseif act == "login" then
		if st.logged_in then
			st.message = "已登录，无需再次授权。"
		elseif st.up_running then
			st.message = "授权正在等待中，请刷新页面查看链接（不要重复点）。"
		else
			-- 后台跑 tailscale up（先确保服务在跑），输出写日志文件；
			-- 授权链接从日志里取，页面刷新后显示。外层命令立即返回，
			-- 不阻塞页面。路由广播与主路由一致：192.168.2.0/24。
			os.remove(UP_LOG)
			sys.call("(/etc/init.d/tailscale start >/dev/null 2>&1; sleep 2; tailscale up --advertise-routes=" .. LAN_ROUTE .. " >" .. UP_LOG .. " 2>&1 &) ")
			st = get_state()
			st.message = "已发起登录，请等几秒后刷新页面，下方会显示授权链接，点开登录你的 Tailscale 账号即可。"
		end
	end

	luci.template.render("tailscale-simple/overview", st)
end
