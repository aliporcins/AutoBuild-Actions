#!/usr/bin/lua
-- sb-drift-watch.lua: sing-box 配置漂移看守（2026-12-04）
-- 每小时跑一次：比磁盘 /etc/sing-box/config.json 里三个开关
-- （route-us/route-hk/route-scheme）的 outbounds 与 Clash API 运行态的
-- all 是否一致；不一致时记日志到 /tmp/sb-drift.log 并重启一次同步。
-- 只在不一致时重启；sing-box 未运行时不动作（用户可能主动停了）。
-- 根因见控制器 clash_ensure_member 注释：sing-box 只在启动时读配置，
-- 面板操作改磁盘不重启，运行态与磁盘态会脱节。

local jsonc = require("luci.jsonc")

local CONFFILE = "/etc/sing-box/config.json"
local CLASH_API = "127.0.0.1:9090"
local LOGFILE = "/tmp/sb-drift.log"
local INIT = "/etc/init.d/sing-box"

local SWITCHES = {
	{ tag = "route-us" },
	{ tag = "route-hk" },
	{ tag = "route-scheme" },
}

local function log(msg)
	local f = io.open(LOGFILE, "a")
	if f then
		f:write(os.date("%Y-%m-%d %H:%M:%S") .. " watch: " .. msg .. "\n")
		f:close()
	end
end

local function read_file(path)
	local f = io.open(path, "r")
	if not f then return nil end
	local s = f:read("*a") or ""
	f:close()
	return s
end

local function exec(cmd)
	local f = io.popen(cmd .. " 2>/dev/null")
	if not f then return "" end
	local s = f:read("*a") or ""
	f:close()
	return s
end

-- 只认 argv[1]=="run" 的 sing-box 进程（pidof 会把 sing-box check 短命进程也算进去）
local function sb_running()
	local pids = exec("pidof sing-box")
	for pid in pids:gmatch("%d+") do
		local f = io.open("/proc/" .. pid .. "/cmdline", "rb")
		if f then
			local cmd = f:read("*a") or ""
			f:close()
			local args = {}
			for a in cmd:gmatch("[^%z]+") do args[#args + 1] = a end
			if args[2] == "run" then return true end
		end
	end
	return false
end

local function set_of(list)
	local s = {}
	if type(list) == "table" then
		for _, v in ipairs(list) do s[tostring(v)] = true end
	end
	return s
end

local function same_set(a, b)
	local sa, sb = set_of(a), set_of(b)
	for k in pairs(sa) do if not sb[k] then return false end end
	for k in pairs(sb) do if not sa[k] then return false end end
	return true
end

local function join(list, sep)
	local t = {}
	if type(list) == "table" then
		for _, v in ipairs(list) do t[#t + 1] = tostring(v) end
	end
	return table.concat(t, sep or ",")
end

-- 读磁盘配置里的三个开关成员
local raw = read_file(CONFFILE)
if not raw or raw == "" then log("read config failed"); return end
local ok, cfg = pcall(jsonc.parse, raw)
if not ok or not cfg or not cfg.outbounds then log("parse config failed"); return end
local disk = {}
for _, ob in ipairs(cfg.outbounds) do
	if ob.tag and ob.type == "selector" then
		for _, sw in ipairs(SWITCHES) do
			if ob.tag == sw.tag then disk[sw.tag] = ob.outbounds end
		end
	end
end

-- sing-box 未运行（Clash API 不通）：不动作，只退出
local probe = exec("curl -s --max-time 5 http://" .. CLASH_API .. "/proxies/route-us")
if probe == "" then return end

local drifted = {}
for _, sw in ipairs(SWITCHES) do
	local body = exec("curl -s --max-time 5 http://" .. CLASH_API .. "/proxies/" .. sw.tag)
	if body ~= "" then
		local ok2, doc = pcall(jsonc.parse, body)
		if ok2 and doc and doc.all then
			local d = disk[sw.tag]
			if d and not same_set(d, doc.all) then
				drifted[#drifted + 1] = sw.tag .. " disk={" .. join(d) .. "} runtime={" .. join(doc.all) .. "}"
			end
		end
	end
end

if #drifted == 0 then return end

-- 漂移：记日志，重启一次同步（保留开机自启设置：init 的 start 在 enabled=0 时直接返回 0 不启动）
log("drift detected: " .. table.concat(drifted, "; ") .. ", restarting sing-box")
local enabled = (exec("uci get sing-box.main.enabled"):gsub("%s+$", ""))
os.execute("uci set sing-box.main.enabled='1' && uci commit sing-box && " .. INIT .. " enable")
os.execute(INIT .. " stop")
for _ = 1, 5 do
	if not sb_running() then break end
	os.execute("sleep 1")
end
os.execute(INIT .. " start")
local up = false
for _ = 1, 10 do
	if sb_running() then up = true break end
	os.execute("sleep 1")
end
if not up then os.execute(INIT .. " start") end
for _ = 1, 5 do
	if sb_running() then up = true break end
	os.execute("sleep 1")
end
if enabled ~= "1" then
	os.execute("uci set sing-box.main.enabled='0'; uci commit sing-box; " .. INIT .. " disable")
end
if up then
	log("restarted sing-box, drift resynced")
else
	log("restart FAILED, sing-box not running")
end
