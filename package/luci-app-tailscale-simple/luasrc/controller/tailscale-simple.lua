-- LuCI 控制器：Tailscale 极简面板（手写，2026-12-03 用户定；2026-12-04 优化版）
-- 只做四件事：状态显示、启停、登录（显示授权链接）、子网路由显示。
-- 不管理节点、不碰 ACL、不做出口节点选择、不调任何外部接口。
-- 不写任何密钥/令牌到页面或文件；授权链接只在运行时从 tailscale up
-- 的输出里取，从不写死。
-- 优化版改动（2026-12-04）：
--  1. 节点列表改结构化解析（get_state 返回 nodes 表），视图渲染成表格；
--  2. Health check 噪音行（# 开头）在解析时丢弃，不再显示；
--  3. 其余优化（按钮禁用、子网路由跳转、授权链接按登录态显示、状态绿灯）在视图层做。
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

-- 月份天数（fmt_last_seen 的日期进位用）
local function days_in_month(y, m)
	local dm = {31,28,31,30,31,30,31,31,30,31,30,31}
	if m == 2 and ((y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0) then return 29 end
	return dm[m]
end

-- LastSeen（RFC3339 UTC，如 2026-12-04T06:30:00.1Z）转中国时间显示。
-- 零值 "0001-01-01T00:00:00Z" 表示无记录，返回 nil。
-- 纯字符串算术换算，不依赖系统时区；今天只显示 HH:MM，其他天显示 MM-DD HH:MM。
local function fmt_last_seen(ts)
	if not ts or ts == "" or ts:sub(1, 4) == "0001" then return nil end
	local y, mo, d, h, mi = ts:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+)")
	if not y then return nil end
	y, mo, d, h, mi = tonumber(y), tonumber(mo), tonumber(d), tonumber(h), tonumber(mi)
	h = h + 8 -- UTC -> CST
	if h >= 24 then
		h = h - 24
		d = d + 1
		if d > days_in_month(y, mo) then d, mo = 1, mo + 1
			if mo > 12 then mo, y = 1, y + 1 end
		end
	end
	-- 今天（CST）：当前 epoch 的 UTC 分量 +8h
	local utc = os.date("!*t", os.time())
	local ty, tmo, td, th = utc.year, utc.month, utc.day, utc.hour
	th = th + 8
	if th >= 24 then
		th = th - 24
		td = td + 1
		if td > days_in_month(ty, tmo) then td, tmo = 1, tmo + 1
			if tmo > 12 then tmo, ty = 1, ty + 1 end
		end
	end
	if y == ty and mo == tmo and d == td then
		return string.format("%02d:%02d", h, mi)
	end
	return string.format("%02d-%02d %02d:%02d", mo, d, h, mi)
end

-- 解析 tailscale status --json 成节点表（luci.jsonc）。
-- 字段：TailscaleIPs[1]、DNSName 首段（显示名，iPhone 本地 HostName 是
-- localhost，必须用 DNSName 才显示 iphone-12-mini）、OS、Online、
-- LastSeen（离线节点才有真实时间，在线节点为零值）、ExitNodeOption。
-- 本机放最前，其余按主机名排序。
local function parse_nodes()
	local nodes = {}
	local ok, jsonc = pcall(require, "luci.jsonc")
	if not ok or not jsonc then return nodes end
	local f = io.popen("tailscale status --json 2>/dev/null")
	if not f then return nodes end
	local raw = f:read("*a")
	f:close()
	if not raw or raw == "" then return nodes end
	local d = jsonc.parse(raw)
	if type(d) ~= "table" then return nodes end

	local function add_peer(p, is_self)
		if type(p) ~= "table" then return end
		local ip = (type(p.TailscaleIPs) == "table" and p.TailscaleIPs[1]) or ""
		if ip == "" then return end
		local name = p.HostName or ""
		if p.DNSName and p.DNSName ~= "" then
			name = p.DNSName:match("^([^%.]+)") or name
		end
		local osname = p.OS or ""
		if osname == "" then osname = "-" end
		local online = p.Online == true
		local last = nil
		if not online then last = fmt_last_seen(p.LastSeen) end
		nodes[#nodes + 1] = {
			ip = ip,
			hostname = name,
			os = osname,
			online = online,
			last_seen = last,
			exit_node = p.ExitNodeOption == true,
			is_self = is_self or false,
		}
	end

	add_peer(d.Self, true)
	if type(d.Peer) == "table" then
		for _, p in pairs(d.Peer) do add_peer(p, false) end
	end
	table.sort(nodes, function(a, b)
		if a.is_self ~= b.is_self then return a.is_self end
		return a.hostname < b.hostname
	end)
	return nodes
end

-- 状态：只读展示。tailscale status 的输出本来就不含私钥/令牌，
-- 页面只展示它，不写任何敏感值。
local function get_state()
	local st = {}
	st.running = daemon_running()
	st.ip4 = nil
	st.logged_in = false
	st.status_text = ""
	st.nodes = {}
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
		-- 节点表（JSON 解析，含本机，本机打 is_self 标记；peers 计数不含本机）。
		st.nodes = parse_nodes()
		local n = 0
		for _, nd in ipairs(st.nodes) do
			if not nd.is_self then n = n + 1 end
		end
		st.peers = n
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
	entry({"admin", "services", "tailscale-simple"}, call("page"), _("Tailscale"), 60).dependent = false
	entry({"admin", "services", "tailscale-simple", "action"}, call("action"), nil).dependent = true
end

function page()
	luci.template.render("tailscale-simple/overview", get_state())
end

-- 表单提交：start / stop / restart / login。只在完整 LuCI 会话内可达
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
	elseif act == "restart" then
		local ok = sys.call("/etc/init.d/tailscale restart >/dev/null 2>&1") == 0
		st = get_state()
		if ok and st.running then st.message = "Tailscale 服务已重启。"
		else st.errmsg = "重启失败，请用 SSH 检查 /etc/init.d/tailscale status。" end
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
