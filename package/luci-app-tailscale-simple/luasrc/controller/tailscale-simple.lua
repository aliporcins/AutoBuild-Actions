-- LuCI 控制器：Tailscale 极简面板（手写，2026-12-03 用户定；2026-12-04 优化版）
-- 只做六件事：状态显示、启停、登录（显示授权链接）、子网路由显示、
-- 局域网访问勾选（0.4.0 新增）、资源占用显示（v11.7 新增）。
-- 不管理节点、不碰 ACL、不做出口节点选择、不调任何外部接口。
-- 不写任何密钥/令牌到页面或文件；授权链接只在运行时从 tailscale up
-- 的输出里取，从不写死。
-- 优化版改动（2026-12-04）：
--  1. 节点列表改结构化解析（get_state 返回 nodes 表），视图渲染成表格；
--  2. Health check 噪音行（# 开头）在解析时丢弃，不再显示；
--  3. 其余优化（按钮禁用、子网路由跳转、授权链接按登录态显示、状态绿灯）在视图层做。
-- 0.4.0 改动（2026-12-04）：
--  1. 节点表加「允许访问局域网」勾选：取消勾选后，防火墙挡掉该设备
--     的 Tailscale IP（100.x.x.x）到局域网 192.168.2.0/24 的流量；
--     重新勾选则放行。默认全部勾选（不改变现有行为）。
--  2. 勾选状态存 /etc/tailscale-lan-blocked（一行一个被禁 IP），
--     开机由 /etc/init.d/tailscale-lan-filter 按文件重建 nft 规则。
--  3. 防火墙方案：独立 nft 表 inet ts_lan_filter，链 lan_filter
--     挂 forward hook、优先级 filter - 10（在 fw4 之前），只 drop
--     被禁 IP 到局域网的流量，其余 return 交回 fw4；不碰 fw4 规则。
-- 0.4.3 改动（2026-12-04）：
--  1. 子网路由显示批准状态：读 Self.AllowedIPs，有 192.168.2.0/24
--     即「已批准并生效」，否则仍是「广播中待批准」；
--  2. 状态区加 Tailscale 版本号（tailscale version 首行）；
--  3. 操作区加「刷新状态」按钮（页面重载）。
-- 0.5.0 改动（2026-12-07，v11.5；用户 2026-12-07 08:03 批准）：
--  1. 页面不再实时调 `tailscale status`（3000T 实测 8.31 秒，页面
--     每次打开都卡）：改由「刷新状态」手动跑 /usr/bin/tailscale-status-cache
--     把 `tailscale status --json` + `tailscale debug prefs` 写进
--     /tmp 缓存文件，页面只读缓存；登录态改由 `tailscale ip -4`
--     是否拿到 100.x 地址判断（未登录时为空）。
--  2. 状态区显示缓存时间（“缓存于 HH:MM”，超 10 分钟标过期）；
--     「刷新状态」改成 POST action=refresh：同步重跑缓存脚本再渲染。
--  3. 操作区加「去官网管理设备」按钮 →
--     https://login.tailscale.com/admin/machines（节点管理/ACL/出口
--     节点请去后台，本面板不管）。
-- 0.5.0-r3 改动（2026-12-11，v12.7-clean）：状态区加「防火墙放行」
-- 检测（读 nft 实际生效的 fw4 input 链，tailscale0 跳 input_lan 即
-- 已放行，不只读 UCI 意图）；修正过时文案（无 cron、手动刷新，
-- 删「每 5 分钟自动更新」说法）；未登录时授权链接更醒目。
-- 0.5.0-r4 改动（2026-12-11，v12.8-clean，审计阻断 2/3 + 建议
-- 6/8/9/11/12）：登录三态（已登录 / 未登录 NeedsLogin / 服务未运行），
-- 停机不报未登录、不挂旧授权链接、不给一键登录按钮；上次 IP 持久化
-- 到 /etc/tailscale-simple-last-state，停机显示「上次 IP」；授权链接
-- 仅 running 且未登录且 UP_LOG 新鲜（mtime <600s）时显示；login 前
-- 查已有登录态（state 文件含 Config / 缓存 BackendState 非
-- NeedsLogin / 上次 IP 记录），已有登录态只启服务不跑 tailscale up
-- （防误跑 up 生成新节点、IP 变化）；up 不带 accept-routes（AX6000 AP 同网段）；
-- up_in_progress 改纯 Lua 遍历 /proc 解析 argv（旧 pgrep 全命令行匹配经 sh -c
-- 执行会自匹配父 shell，疑似恒命中）；停机也读状态/资源缓存并标
-- 过期，资源区停机可见、CPU% 标注生命周期平均、带快照时间；
-- 防火墙行停机按实际规则显示。
-- 0.5.0-r5 改动（2026-12-12，v12.9-clean）：login 防呆放行登出态——
-- 缓存 BackendState=NeedsLogin 或 "Logged out" 时，即使
-- tailscaled.state 含 Config / 有上次 IP 记录，也认定已登出，放行
-- tailscale up（v12.8 实机：state 在但已登出，防呆挡住一键登录、
-- 点了没反应）。Running/Starting 等确有登录态时仍只启服务。
-- v11.7 改动（2026-12-08）：状态区加「资源占用」显示（tailscaled RSS +
-- CPU%、系统可用内存 + Swap、sing-box RSS），读
-- /tmp/tailscale-resource.json（tailscale-status-cache 刷新时写一次，
-- 与状态缓存同节奏；「刷新状态」也重跑它）。
module("luci.controller.tailscale-simple", package.seeall)

-- 与旧 CBI 页同理：新版 LuCI（ucode 桥）可能不提供全局 _，缺失时退回原串。
local _ = _ or function(s) return s end

local UP_LOG = "/tmp/tailscale-simple-up.log"
local LAN_ROUTE = "192.168.2.0/24"
local BLOCKED_FILE = "/etc/tailscale-lan-blocked"
local NFT_TABLE = "ts_lan_filter"
local NFT_SET = "blocked_ips"
local NFT_CHAIN = "lan_filter"
-- Status cache (0.5.0): `tailscale status` takes ~8s on this box, so the
-- panel no longer runs it on every page load. /usr/bin/tailscale-status-cache
-- (manual "refresh status" action only, no cron) refreshes these files;
-- the panel only reads them.
local STATUS_CACHE = "/tmp/tailscale-status.json"
local PREFS_CACHE = "/tmp/tailscale-prefs.txt"
local STATUS_TS = "/tmp/tailscale-status.ts"
local RESOURCE_CACHE = "/tmp/tailscale-resource.json"
-- r4: 上次已登录 IP（一行 100.x），controller 观察到 ip4 时写入，
-- 仅变化时写（避免每次打开页面都刷 overlay）；停机时读它显示
-- 「上次 IP」，login 防呆也把它当已有登录态证据之一。keep.d 保留。
local LAST_STATE_FILE = "/etc/tailscale-simple-last-state"
-- tailscaled 本地状态文件：含 "Config" 即已有登录配置（login 防呆）。
local STATE_FILE = "/etc/tailscale/tailscaled.state"

-- v11.6 fix (2026-12-08, panel 0.5.0 crash): gsub returns TWO values
-- (new string, replacement count), so the old `return s:gsub(...):gsub(...)`
-- returned two values and `tonumber(trim(...))` in cache_age() took the
-- count (0 or 1) as the number base -> "bad argument #2 to 'tonumber'
-- (base out of range)" whenever /tmp/tailscale-status.ts existed.
-- The outer parens truncate to a single return value.
local function trim(s)
	return ((s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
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

-- r4: 是否有 tailscale up 正在跑。旧实现经 sh -c 跑 pgrep 全命令行匹配，
-- 父 shell 命令行本身含匹配串，busybox pgrep 疑似恒命中（login
-- 永远报「授权等待中」）。改纯 Lua 遍历 /proc/[0-9]*/cmdline 解析
-- argv：argv[0] basename 为 tailscale 且 argv[1] 为 up 才算。
-- proc_root 参数默认 /proc，便于夹具测试注入假 proc 目录。
local function up_in_progress(proc_root)
	proc_root = proc_root or "/proc"
	local entries = {}
	local ok, fs = pcall(require, "nixio.fs")
	if ok and fs and fs.dir then
		local it = fs.dir(proc_root)
		if it then for name in it do entries[#entries + 1] = name end end
	else
		local p = io.popen("ls -1 " .. proc_root .. " 2>/dev/null")
		if p then
			for line in p:lines() do entries[#entries + 1] = trim(line) end
			p:close()
		end
	end
	for _, name in ipairs(entries) do
		if name:match("^%d+$") then
			local f = io.open(proc_root .. "/" .. name .. "/cmdline", "rb")
			if f then
				local data = f:read("*a") or ""
				f:close()
				local argv = {}
				local pos = 1
				while true do
					local z = data:find("\0", pos, true)
					if not z then
						argv[#argv + 1] = data:sub(pos)
						break
					end
					argv[#argv + 1] = data:sub(pos, z - 1)
					pos = z + 1
				end
				local base = (argv[1] or ""):match("([^/]+)$") or ""
				if base == "tailscale" and argv[2] == "up" then
					return true
				end
			end
		end
	end
	return false
end

-- 文件 mtime（epoch 秒），查不到返回 nil。
local function file_mtime(path)
	local sys = require("luci.sys")
	local out = trim(sys.exec("stat -c %Y " .. path .. " 2>/dev/null"))
	return tonumber(out)
end

-- 读上次已登录 IP（/etc/tailscale-simple-last-state，一行 100.x）。
local function read_last_ip()
	local f = io.open(LAST_STATE_FILE, "r")
	if not f then return nil end
	local ip = trim(f:read("*a") or "")
	f:close()
	if ip:match("^100%.%d+%.%d+%.%d+$") then return ip end
	return nil
end

-- 持久化上次 IP：仅变化时写，避免每次刷页面都写 overlay。
local function persist_last_ip(ip)
	if not ip or read_last_ip() == ip then return end
	local f = io.open(LAST_STATE_FILE, "w")
	if f then f:write(ip .. "\n") f:close() end
end

-- 缓存 status JSON 里的 BackendState（如 Running / NeedsLogin），
-- 无缓存或解析不到返回 nil。只做字符串匹配，不全量解析 JSON。
local function cached_backend_state()
	local f = io.open(STATUS_CACHE, "r")
	if not f then return nil end
	local raw = f:read("*a") or ""
	f:close()
	return raw:match('"BackendState"%s*:%s*"([^"]+)"')
end

-- r5：缓存 BackendState 是否明确表示已登出。NeedsLogin 是
-- tailscaled 的标准登出/未登录态；"Logged out" 是部分版本状态
-- 文本里的登出表述，一并认。明确登出时 state 文件里的 Config
-- 与上次 IP 记录都是陈旧残留，不得再挡 tailscale up。
local function backend_logged_out(backend)
	return backend == "NeedsLogin" or backend == "Logged out"
end

-- r4 login 防呆（r5 修登出放行）：是否已有登录态。
--  0. 缓存 BackendState=NeedsLogin/"Logged out" -> 已登出，直接
--     返回 false 放行 up（压过下面所有陈旧证据）；
--  1. /etc/tailscale/tailscaled.state 含 "Config"；
--  2. 缓存 BackendState 存在且非登出态（如 Running/Starting）；
--  3. 有上次 IP 记录。
-- 已有登录态时 login 只启服务等自动上线，绝不跑 tailscale up
-- （误跑 up 可能生成新节点、IP 变化、子网路由要重批）。
local function has_login_state()
	local backend = cached_backend_state()
	if backend_logged_out(backend) then return false end
	local f = io.open(STATE_FILE, "r")
	if f then
		local data = f:read("*a") or ""
		f:close()
		if data:find('"Config"', 1, true) or data:find("Config", 1, true) then
			return true
		end
	end
	if backend then return true end
	if read_last_ip() then return true end
	return false
end

-- 被禁局域网访问的 Tailscale IP 集合（读 /etc/tailscale-lan-blocked，
-- 一行一个 IP；文件不存在或为空表示全部允许）。
-- 只认 100.x.x.x 格式，其余行跳过。
local function read_blocked()
	local blocked = {}
	local f = io.open(BLOCKED_FILE, "r")
	if not f then return blocked end
	for line in f:lines() do
		local ip = trim(line)
		if ip:match("^100%.%d+%.%d+%.%d+$") then
			blocked[ip] = true
		end
	end
	f:close()
	return blocked
end

local function write_blocked(blocked)
	local f = io.open(BLOCKED_FILE, "w")
	if not f then return false end
	local ips = {}
	for ip, _ in pairs(blocked) do ips[#ips + 1] = ip end
	table.sort(ips)
	for _, ip in ipairs(ips) do
		f:write(ip .. "\n")
	end
	f:close()
	return true
end

-- 确保 nft 基础设施在位（表/链/set/规则）。表不存在时整套重建，
-- 并把文件里的被禁 IP 重新加回 set；表已存在时不重复建规则。
local function ensure_nft()
	local sys = require("luci.sys")
	if sys.call("nft list table inet " .. NFT_TABLE .. " >/dev/null 2>&1") == 0 then
		return true
	end
	sys.call("nft add table inet " .. NFT_TABLE .. " 2>/dev/null")
	sys.call("nft add chain inet " .. NFT_TABLE .. " " .. NFT_CHAIN .. " '{ type filter hook forward priority filter - 10; policy accept; }' 2>/dev/null")
	sys.call("nft add set inet " .. NFT_TABLE .. " " .. NFT_SET .. " '{ type ipv4_addr; flags interval; }' 2>/dev/null")
	sys.call("nft add rule inet " .. NFT_TABLE .. " " .. NFT_CHAIN .. " ip saddr @" .. NFT_SET .. " ip daddr 192.168.2.0/24 drop 2>/dev/null")
	sys.call("nft add rule inet " .. NFT_TABLE .. " " .. NFT_CHAIN .. " return 2>/dev/null")
	local blocked = read_blocked()
	for ip, _ in pairs(blocked) do
		sys.call("nft add element inet " .. NFT_TABLE .. " " .. NFT_SET .. " '{ " .. ip .. " }' 2>/dev/null")
	end
	return sys.call("nft list table inet " .. NFT_TABLE .. " >/dev/null 2>&1") == 0
end

-- IPv4 点分十进制转数值（区间比较用）。
local function ip_to_num(ip)
	local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	if not a then return nil end
	return tonumber(a) * 16777216 + tonumber(b) * 65536 + tonumber(c) * 256 + tonumber(d)
end

-- `nft list set` 的输出里是否精确包含某 IP（v11.7：边界匹配）。
-- 旧代码用 plain 子串查找（find(ip, 1, true)），100.89.39.3 会误匹配已有的
-- .34，导致即使 nft 已成功删除仍判失败并回滚状态文件。元素以逗号分隔，
-- 逐个精确比对；interval set 会把相邻 IP 合并成 100.89.39.3-100.89.39.4
-- 形式的区间，区间按数值范围判。
local function set_contains(out, ip)
	local num = ip_to_num(ip)
	if not num then return false end
	local elems = out:match("elements%s*=%s*{(.-)}")
	if not elems then return false end
	for el in elems:gmatch("[^,]+") do
		el = el:gsub("^%s+", ""):gsub("%s+$", "")
		local lo, hi = el:match("^(%d+%.%d+%.%d+%.%d+)%s*%-%s*(%d+%.%d+%.%d+%.%d+)$")
		if lo and hi then
			local lon, hin = ip_to_num(lo), ip_to_num(hi)
			if lon and hin and num >= lon and num <= hin then return true end
		elseif el == ip then
			return true
		end
	end
	return false
end

-- 立即拦截某 IP 的局域网访问（加进 set）。返回 true 表示 set 里已有该 IP。
local function nft_block(ip)
	local sys = require("luci.sys")
	if not ensure_nft() then return false end
	sys.call("nft add element inet " .. NFT_TABLE .. " " .. NFT_SET .. " '{ " .. ip .. " }' 2>/dev/null")
	local out = exec_out("nft list set inet " .. NFT_TABLE .. " " .. NFT_SET)
	return set_contains(out, ip)
end

-- 立即放行某 IP 的局域网访问（从 set 里删掉）。返回 true 表示 set 里已无该 IP。
local function nft_unblock(ip)
	local sys = require("luci.sys")
	if not ensure_nft() then return false end
	sys.call("nft delete element inet " .. NFT_TABLE .. " " .. NFT_SET .. " '{ " .. ip .. " }' 2>/dev/null")
	local out = exec_out("nft list set inet " .. NFT_TABLE .. " " .. NFT_SET)
	return not set_contains(out, ip)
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

-- Read the cached `tailscale status --json` snapshot (written by
-- /usr/bin/tailscale-status-cache, manual refresh only). Returns the raw
-- JSON string, or nil when no cache exists yet (first minutes after
-- boot, or the daemon never ran).
local function read_status_cache()
	local f = io.open(STATUS_CACHE, "r")
	if not f then return nil end
	local raw = f:read("*a") or ""
	f:close()
	if raw == "" or raw:sub(1, 1) ~= "{" then return nil end
	return raw
end

-- 读资源快照 /tmp/tailscale-resource.json（tailscale-status-cache
-- 刷新时写一次；v11.7）。返回 MB 值 + 颜色的表，文件缺失/损坏/
-- 字段缺失时返回 nil（视图显示“暂无资源数据”）。
-- 颜色阈值（按 2026-12-08 实测数定）：可用内存 >40MB 绿 / 20-40MB 黄 /
-- <20MB 红；tailscaled RSS <50MB 绿 / 50-80MB 黄 / >80MB 红；
-- Swap 已用 <5MB 绿 / 5-20MB 黄 / >20MB 红。
local function read_resource()
	local ok, jsonc = pcall(require, "luci.jsonc")
	if not ok or not jsonc then return nil end
	local f = io.open(RESOURCE_CACHE, "r")
	if not f then return nil end
	local raw = f:read("*a") or ""
	f:close()
	local d = jsonc.parse(raw)
	if type(d) ~= "table" then return nil end
	local res = {}
	local function kb_to_mb(kb)
		return math.floor(kb / 1024 * 10 + 0.5) / 10
	end
	if type(d.ts_rss_kb) == "number" then
		res.ts_rss_mb = kb_to_mb(d.ts_rss_kb)
		if res.ts_rss_mb < 50 then res.ts_rss_color = "#16a34a"
		elseif res.ts_rss_mb <= 80 then res.ts_rss_color = "#d97706"
		else res.ts_rss_color = "#dc2626" end
	end
	if type(d.ts_cpu_pct) == "number" then res.ts_cpu_pct = d.ts_cpu_pct end
	if type(d.mem_avail_kb) == "number" then
		res.mem_avail_mb = kb_to_mb(d.mem_avail_kb)
		if res.mem_avail_mb > 40 then res.mem_avail_color = "#16a34a"
		elseif res.mem_avail_mb >= 20 then res.mem_avail_color = "#d97706"
		else res.mem_avail_color = "#dc2626" end
	end
	if type(d.mem_total_kb) == "number" then
		res.mem_total_mb = kb_to_mb(d.mem_total_kb)
	end
	if type(d.swap_total_kb) == "number" and type(d.swap_free_kb) == "number" then
		res.swap_used_mb = kb_to_mb(d.swap_total_kb - d.swap_free_kb)
		if res.swap_used_mb < 5 then res.swap_color = "#16a34a"
		elseif res.swap_used_mb <= 20 then res.swap_color = "#d97706"
		else res.swap_color = "#dc2626" end
	end
	if type(d.singbox_rss_kb) == "number" then
		res.singbox_rss_mb = kb_to_mb(d.singbox_rss_kb)
	end
	if res.ts_rss_mb and res.singbox_rss_mb then
		res.both_mb = math.floor((res.ts_rss_mb + res.singbox_rss_mb) * 10 + 0.5) / 10
	end
	-- 至少要有 tailscaled RSS 或系统内存，否则算无数据。
	if res.ts_rss_mb == nil and res.mem_avail_mb == nil then return nil end
	return res
end

-- Cache age in seconds (from the timestamp file the cache script
-- writes; falls back to the JSON file mtime when the timestamp file
-- is missing). Returns nil when no cache exists.
local function cache_age()
	local f = io.open(STATUS_TS, "r")
	if f then
		local ts = tonumber(trim(f:read("*a") or ""))
		f:close()
		if ts then return os.time() - ts end
	end
	local sys = require("luci.sys")
	local out = trim(sys.exec("stat -c %Y " .. STATUS_CACHE .. " 2>/dev/null"))
	local mtime = tonumber(out)
	if mtime then return os.time() - mtime end
	return nil
end

-- 解析缓存的 tailscale status --json 成节点表（luci.jsonc）。
-- 字段：TailscaleIPs[1]、DNSName 首段（显示名，iPhone 本地 HostName 是
-- localhost，必须用 DNSName 才显示 iphone-12-mini）、OS、Online、
-- LastSeen（离线节点才有真实时间，在线节点为零值）、ExitNodeOption。
-- lan_allowed：该节点是否允许访问局域网（不在被禁列表里即允许；
-- 本机 is_self 时为 nil，视图不显示勾选框）。
-- 本机放最前，其余按主机名排序。
-- 第二返回值 route_approved：子网路由是否已获批（本机 AllowedIPs 里
-- 有 192.168.2.0/24 即 true；有 AllowedIPs 但无该段即 false；
-- 拿不到 JSON/无 Self/无 AllowedIPs 即 nil）。
local function parse_nodes(blocked)
	local nodes = {}
	local route_approved = nil
	local ok, jsonc = pcall(require, "luci.jsonc")
	if not ok or not jsonc then return nodes, nil end
	local raw = read_status_cache()
	if not raw then return nodes, nil end
	local d = jsonc.parse(raw)
	if type(d) ~= "table" then return nodes, nil end

	if type(d.Self) == "table" and type(d.Self.AllowedIPs) == "table" then
		route_approved = false
		for _, cidr in ipairs(d.Self.AllowedIPs) do
			if cidr == LAN_ROUTE then route_approved = true break end
		end
	end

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
		local allowed = nil
		if not is_self then
			allowed = not (blocked and blocked[ip])
		end
		nodes[#nodes + 1] = {
			ip = ip,
			hostname = name,
			os = osname,
			online = online,
			last_seen = last,
			exit_node = p.ExitNodeOption == true,
			is_self = is_self or false,
			lan_allowed = allowed,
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
	return nodes, route_approved
end

-- 防火墙放行检测（0.5.0-r3）：读 nft 实际生效的 fw4 input 链，
-- 有一条规则同时含 "tailscale0" 且 jump input_lan，即 tailscale0
-- 入站被当 LAN 放行（2026-12-11 实机验证的规则形态：
-- iifname { "br-lan", "tailscale0" } jump input_lan）。
-- 只读实际规则，不读 UCI 配置意图（UCI 写了但没 reload 时规则
-- 并不生效，面板必须报未放行）。返回 true=已放行 / false=未放行 /
-- nil=查不到（nft 不可用或 fw4 表不存在，视图显示未知）。
local function firewall_allowed()
	local out = exec_out("nft list chain inet fw4 input")
	if out == "" then return nil end
	local saw_chain = false
	for line in (out .. "\n"):gmatch("(.-)\n") do
		if line:find("chain input", 1, true) then saw_chain = true end
		if line:find('"tailscale0"', 1, true) and line:find("jump input_lan", 1, true) then
			return true
		end
	end
	if saw_chain then return false end
	return nil
end

-- 状态：只读展示。tailscale status 的输出本来就不含私钥/令牌，
-- 页面只展示它，不写任何敏感值。
local function get_state()
	local st = {}
	st.running = daemon_running()
	st.ip4 = nil
	st.logged_in = false
	-- r4 三态：logged_in（running 且拿到 100.x）/ needs_login
	-- （running 且确实未登录）/ stopped（服务未运行，登录态看上次
	-- 记录）；starting = running、已有登录态但还没拿到 IP（等待上线，
	-- 不报未登录、不给登录按钮）。
	st.login_state = "stopped"
	st.last_ip = read_last_ip()
	st.status_text = ""
	st.nodes = {}
	st.peers = 0
	st.routes_advertised = nil -- true/false/nil(未知)
	st.routes_approved = nil -- true/false/nil(未知)
	st.ts_version = nil
	st.cache_time = nil -- 缓存快照时间 HH:MM（无缓存时为 nil）
	st.cache_stale = false -- 缓存超过 10 分钟即过期
	st.res = nil -- 资源占用（v11.7；无快照时为 nil，视图显示“暂无资源数据”）
	st.resource_time = nil -- 资源快照时间 HH:MM（r4，资源区带时间）
	st.resource_stale = false
	st.firewall_allowed = firewall_allowed() -- true/false/nil（r3，读 nft 实际规则；停机也算，视图按规则显示）
	st.login_url = nil -- r4：仅 running 且未登录且 UP_LOG 新鲜时才给（见下）
	st.up_running = up_in_progress()

	-- Tailscale 版本（tailscaled --version 首行，与 daemon 状态无关）。
	-- tailscale version 走本地 socket 问 daemon，daemon 未运行时报错，
	-- 报错文本会被当成版本号显示；tailscaled --version 只读二进制自身
	-- 版本，不依赖 daemon。3000T 实测首行即 1.104.7。
	-- 字段名用 ts_version：模板里 version 是 LuCI 自带的版本表（table），会撞名。
	local ver = exec_out("tailscaled --version")
	if ver ~= "" then
		st.ts_version = ver:match("^([^\n]+)")
		if st.ts_version == "" then st.ts_version = nil end
	end

	if st.running then
		local ip = exec_out("tailscale ip -4")
		if ip ~= "" and ip:match("^100%.%d+%.%d+%.%d+$") then
			st.ip4 = ip
		end
		-- 0.5.0: 不再实时调 `tailscale status`（~8s）。登录态只看本机
		-- 是否拿到 100.x 地址：未登录时 tailscale ip -4 为空。
		st.logged_in = st.ip4 ~= nil
		if st.logged_in then
			st.login_state = "logged_in"
			persist_last_ip(st.ip4)
			st.last_ip = st.ip4
		else
			local backend = cached_backend_state()
			if backend_logged_out(backend) then
				-- 确实未登录/已登出（NeedsLogin 或 "Logged out"，r5）：
				-- 清掉上次 IP 记录，免得 login 防呆被陈旧记录挡住、
				-- 永远跑不了 up。
				os.remove(LAST_STATE_FILE)
				st.last_ip = nil
				st.login_state = "needs_login"
			elseif has_login_state() then
				st.login_state = "starting"
			else
				st.login_state = "needs_login"
			end
		end
		-- 授权链接仅当次新鲜生成时显示：running 且未登录，且 UP_LOG
		-- mtime 在 600 秒内；旧链接（停机残留/上次登录的）不展示，
		-- 防误点生成新节点。
		if st.login_state == "needs_login" then
			local mt = file_mtime(UP_LOG)
			if mt and (os.time() - mt) < 600 then
				st.login_url = read_up_log_url()
			end
		end
	else
		st.login_state = "stopped"
		st.status_text = "tailscaled 未运行。"
	end

	-- r4：缓存不再限 running 分支读——停机也显示上次节点/路由/资源
	-- 快照并标过期（旧版停机 cache_time 不显示、误报「暂无缓存」，
	-- sing-box 单开时也看不到 sing-box RSS）。
	local age = cache_age()
	if age ~= nil then
		st.cache_time = os.date("%H:%M", os.time() - age)
		st.cache_stale = age > 600
	end
	-- 节点表（读缓存 JSON，含本机，本机打 is_self 标记；peers 计数不含本机）。
	-- lan_allowed 由被禁列表决定（本机为 nil，视图不显示勾选框）。
	-- 第二返回值是子网路由批准状态（Self.AllowedIPs 里有本机 LAN 段即已批准）。
	st.nodes, st.routes_approved = parse_nodes(read_blocked())
	local n = 0
	for _, nd in ipairs(st.nodes) do
		if not nd.is_self then n = n + 1 end
	end
	st.peers = n
	-- 子网路由：读缓存的 debug prefs，找本机 LAN 段。
	local pf = io.open(PREFS_CACHE, "r")
	local prefs = ""
	if pf then prefs = pf:read("*a") or "" pf:close() end
	if prefs:find(LAN_ROUTE, 1, true) then
		st.routes_advertised = true
	elseif prefs ~= "" then
		st.routes_advertised = false
	end
	-- 资源占用（v11.7）：读 /tmp/tailscale-resource.json 快照，停机也读。
	st.res = read_resource()
	local rmt = file_mtime(RESOURCE_CACHE)
	if rmt then
		st.resource_time = os.date("%H:%M", rmt)
		st.resource_stale = (os.time() - rmt) > 600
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

-- 开机状态持久化（2026-12-05“默认上次状态”）：
-- feed 的 /etc/init.d/tailscale 不认 UCI enabled，开机与否只看
-- /etc/rc.d/S80tailscale 软链接；而 sysupgrade 不备份 rc.d，刷机后
-- 软链接回到镜像默认值（开）。所以把用户的开关意图记在
-- /etc/config/tailscale 的 settings.enabled 里（/etc/config 由
-- keep.d 备份，升级不丢），再由开机脚本 99-tailscale-firstboot
-- （v12.8 起读 settings.enabled 应用到 rc.d）在首次启动时把记录
-- 的状态应用到 rc.d。
-- Start/Restart/Login 成功后记 enabled=1 并 enable；Stop 成功后
-- 记 enabled=0 并 disable。只改动作，不改按钮显示与版本栏。
local function persist_boot_state(on)
	local sys = require("luci.sys")
	local v = on and "1" or "0"
	sys.call("uci set tailscale.settings.enabled='" .. v .. "' 2>/dev/null; uci commit tailscale 2>/dev/null")
	if on then
		sys.call("/etc/init.d/tailscale enable >/dev/null 2>&1")
	else
		sys.call("/etc/init.d/tailscale disable >/dev/null 2>&1")
	end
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
		-- tailscaled 启动需要几秒初始化，立即查状态会误报“未运行”（与 stop 的
		-- 误报同理）。轮询等它真正起来，最多等 10 秒。
		st = get_state()
		for _ = 1, 10 do
			if st.running then break end
			os.execute("sleep 1")
			st = get_state()
		end
		if ok and st.running then
			persist_boot_state(true)
			st.message = "Tailscale 服务已启动。"
		else st.errmsg = "启动失败，请用 SSH 检查 /etc/init.d/tailscale status。" end
	elseif act == "stop" then
		local ok = sys.call("/etc/init.d/tailscale stop >/dev/null 2>&1") == 0
		-- tailscaled 收到 SIGTERM 后要清 ip rule/路由，procd 约 5 秒后才补 SIGKILL；
		-- 且 stop 还会跑一个短命的 tailscaled --cleanup（pidof 也会命中它），
		-- 立即查状态会误报“还在运行”。轮询等它彻底退出，最多等 10 秒。
		st = get_state()
		for _ = 1, 10 do
			if not st.running then break end
			os.execute("sleep 1")
			st = get_state()
		end
		if ok and not st.running then
			persist_boot_state(false)
			st.message = "Tailscale 服务已停止。"
		else st.errmsg = "停止失败，请用 SSH 检查。" end
	elseif act == "restart" then
		local ok = sys.call("/etc/init.d/tailscale restart >/dev/null 2>&1") == 0
		-- restart 是先停后启，启完也要等几秒才真正起来，同 start 加轮询。
		st = get_state()
		for _ = 1, 10 do
			if st.running then break end
			os.execute("sleep 1")
			st = get_state()
		end
		if ok and st.running then
			persist_boot_state(true)
			st.message = "Tailscale 服务已重启。"
		else st.errmsg = "重启失败，请用 SSH 检查 /etc/init.d/tailscale status。" end
	elseif act == "login" then
		if st.logged_in then
			st.message = "已登录，无需再次授权。"
		elseif st.up_running then
			st.message = "授权正在等待中，请刷新页面查看链接（不要重复点）。"
		elseif has_login_state() then
			-- r4 防呆（r5：BackendState=NeedsLogin/"Logged out" 已在
			-- has_login_state 内放行，不会进这里）：已有登录态只启
			-- 服务等自动上线，绝不跑
			-- tailscale up——停机/刚开机没拿到 IP 不等于未登录，
			-- 误跑 up 可能生成新节点、IP 变化、子网路由要重批。
			persist_boot_state(true)
			sys.call("/etc/init.d/tailscale start >/dev/null 2>&1")
			st = get_state()
			for _ = 1, 10 do
				if st.running then break end
				os.execute("sleep 1")
				st = get_state()
			end
			if st.logged_in then
				st.message = "已有登录状态，服务已启动并自动上线，无需重新授权。"
			elseif st.running then
				st.message = "已有登录状态，服务已启动，正在自动上线（未运行 tailscale up），请稍后刷新页面。"
			else
				st.errmsg = "已有登录状态，但服务启动失败，请用 SSH 检查 /etc/init.d/tailscale status。"
			end
		else
			-- 确无登录态才后台跑 tailscale up（先确保服务在跑），输出
			-- 写日志文件；授权链接从日志里取，页面刷新后显示。外层
			-- 命令立即返回，不阻塞页面。路由广播通达网段
			-- 192.168.2.0/24；--accept-dns=false 防 Tailscale 接管 DNS
			-- （v11）；不带 accept-routes（AX6000 AP 与主路由同网段，
			-- 接受子网路由有冲突风险；3000T r4 起带，6000 不带）。
			os.remove(UP_LOG)
			persist_boot_state(true)
			sys.call("(/etc/init.d/tailscale start >/dev/null 2>&1; sleep 2; tailscale up --accept-dns=false --advertise-routes=" .. LAN_ROUTE .. " >" .. UP_LOG .. " 2>&1 &) ")
			st = get_state()
			st.message = "已发起登录，请等几秒后刷新页面，下方会显示授权链接，点开登录你的 Tailscale 账号即可。"
		end
	elseif act == "refresh" then
		-- 立即刷新：同步重跑缓存脚本（约 8 秒，进度条覆盖等待），
		-- 再重新读缓存渲染。无 cron，缓存只在手动刷新时更新。
		sys.call("/usr/bin/tailscale-status-cache >/dev/null 2>&1")
		st = get_state()
		if st.cache_time then
			st.message = "状态已刷新（缓存于 " .. st.cache_time .. "）。"
		else
			st.errmsg = "刷新失败：未拿到状态缓存（服务未运行或查询超时），请稍后再试。"
		end
	elseif act == "toggle_lan" then
		-- 局域网访问勾选：ip 为节点 Tailscale IP（只认 100.x.x.x），
		-- allow 为 "1" 放行 / "0" 禁止。先改状态文件，再立即应用
		-- nft 规则，两步都成功才报成功；任一步失败则回滚文件并报错。
		local ip = http.formvalue("ip") or ""
		local allow = http.formvalue("allow") or ""
		if not ip:match("^100%.%d+%.%d+%.%d+$") then
			st.errmsg = "设备 IP 无效，操作未执行。"
		elseif allow ~= "1" and allow ~= "0" then
			st.errmsg = "目标状态无效，操作未执行。"
		else
			local blocked = read_blocked()
			local before = blocked[ip] and true or false
			if allow == "1" then blocked[ip] = nil else blocked[ip] = true end
			if not write_blocked(blocked) then
				st.errmsg = "状态文件写入失败，操作未执行。"
			else
				local ok = false
				if allow == "1" then ok = nft_unblock(ip) else ok = nft_block(ip) end
				if ok then
					st = get_state()
					if allow == "1" then
						st.message = "已允许 " .. ip .. " 访问局域网。"
					else
						st.message = "已禁止 " .. ip .. " 访问局域网（防火墙已拦截）。"
					end
				else
					-- nft 应用失败：把文件改回去，避免文件与规则不一致。
					if before then blocked[ip] = true else blocked[ip] = nil end
					write_blocked(blocked)
					st.errmsg = "防火墙规则应用失败，操作已撤销，请用 SSH 检查 nft。"
				end
			end
		end
	end

	luci.template.render("tailscale-simple/overview", st)
end
