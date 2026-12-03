'use strict';
'require baseclass';
'require rpc';
'require uci';

/* Patched 10_system.js (2026-12-03 v4, AX6000 / LuCI Master).
 * Upstream LuCI Master has NO Temperature or CPU rows on Status >
 * Overview (the 24.10 rows came from ImmortalWrt's autocore package,
 * which this image does not ship). This version shows the rows in
 * 3000T (ImmortalWrt autocore) style:
 *   Temperature    -- "CPU: 54.0°C, WiFi: 64.0°C 56.0°C"
 *                     (CPU from the thermal_zone whose type starts
 *                     with "cpu"; WiFi from ath11k hwmon
 *                     /sys/class/ieee80211/phyN/hwmonM/temp1_input)
 *   CPU usage (%)  -- delta of two /proc/stat samples ~1s apart
 *   CPU frequency  -- live clock from cpufreq (e.g. "1008 MHz"),
 *                     scaling_cur_freq, falling back to cpuinfo_cur_freq
 * The values are read via the ubus object luci.sysinfo method
 * getTempFreq (rpcd ucode object, /usr/share/rpcd/ucode/luci.sysinfo),
 * which reads the sysfs files server-side as root.
 * Root cause (2026-12-03, verified on device): the ubus "file" read
 * method returns UBUS_STATUS_PERMISSION_DENIED (6) for every path when
 * called with a LuCI session, although the session holds the ACL group
 * and session access checks return true; the same session's file.list
 * and root's direct file.read both work. The old file-RPC reads
 * therefore always returned '' and both rows showed '?'. rpcd restart
 * did not change this, so the file RPC path is abandoned here.
 * getTempFreq returns null for any unreadable item, so a missing sensor
 * cannot break the page -- the row just shows '?'.
 * NOTE: the trimmed ucode on this image has no popen, so the 3000T
 * autocore approach (popen /sbin/tempinfo and top -n1) cannot be used
 * here; temperature is assembled from readfile/glob in ucode and CPU
 * usage is computed here from two /proc/stat samples. Also the CPU
 * scales between 1008 and 1296 MHz (scaling_available_frequencies),
 * so the frequency is a live reading, not a fixed value. There is no
 * hardcoded fallback. */

var callGetUnixtime = rpc.declare({ object: 'luci', method: 'getUnixtime', expect: { result: 0 } });
var callLuciVersion = rpc.declare({ object: 'luci', method: 'getVersion' });
var callSystemBoard = rpc.declare({ object: 'system', method: 'board' });
var callSystemInfo = rpc.declare({ object: 'system', method: 'info' });
var callSysTempFreq = rpc.declare({ object: 'luci.sysinfo', method: 'getTempFreq' });

/* Parse the aggregate "cpu" line of /proc/stat.
 * Returns { total, idle } or null. */
function parseCpuStat(s) {
	if (!s)
		return null;
	var line = s.split('\n')[0];
	if (!line)
		return null;
	var p = line.trim().split(/\s+/);
	if (p[0] !== 'cpu' || p.length < 5)
		return null;
	var vals = [];
	for (var i = 1; i < p.length; i++)
		vals.push(parseInt(p[i], 10) || 0);
	var total = 0;
	for (var i = 0; i < vals.length; i++)
		total += vals[i];
	/* idle = idle + iowait */
	var idle = vals[3] + (vals.length > 4 ? vals[4] : 0);
	return { total: total, idle: idle };
}

return baseclass.extend({
	title: _('System'),
	load: function() {
		return Promise.all([
			L.resolveDefault(callSystemBoard(), {}),
			L.resolveDefault(callSystemInfo(), {}),
			L.resolveDefault(callLuciVersion(), { revision: _('unknown version'), branch: 'LuCI' }),
			L.resolveDefault(callGetUnixtime(), 0),
			uci.load('system'),
			L.resolveDefault(callSysTempFreq(), {})
		]).then(function(data) {
			/* Second /proc/stat sample ~1s later: CPU usage needs a
			 * delta. Appended as data[6] (full getTempFreq reply;
			 * only its cpu_stat is used). */
			return new Promise(function(resolve) {
				setTimeout(function() {
					L.resolveDefault(callSysTempFreq(), {}).then(function(tf2) {
						data.push(tf2);
						resolve(data);
					});
				}, 1000);
			});
		});
	},
	render: function(data) {
		var boardinfo = data[0], systeminfo = data[1], luciversion = data[2], unixtime = data[3];
		luciversion = luciversion.branch + ' ' + luciversion.revision;
		var datestr = null;
		if (unixtime) {
			var date = new Date(unixtime * 1000),
			    zn = uci.get('system', '@system[0]', 'zonename')?.replaceAll(' ', '_') || 'UTC',
			    ts = uci.get('system', '@system[0]', 'clock_timestyle') || 0,
			    hc = uci.get('system', '@system[0]', 'clock_hourcycle') || 0;
			datestr = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: (ts == 0) ? 'long' : 'full', hourCycle: (hc == 0) ? undefined : hc, timeZone: zn }).format(date);
		}

		/* Temperature + CPU frequency + CPU usage via luci.sysinfo
		 * getTempFreq. data[5] = { zones, cpu_temp, wifi_temps,
		 * cpu_stat, scaling_cur_freq, cpuinfo_cur_freq };
		 * data[6] = second sample (only cpu_stat is used).
		 * Unreadable items are null. */
		var tf = data[5] || {};

		/* Temperature in 3000T (ImmortalWrt autocore /sbin/tempinfo)
		 * style: "CPU: 54.0°C, WiFi: 64.0°C 56.0°C". cpu_temp comes
		 * from the thermal_zone whose type starts with "cpu"; the
		 * WiFi temps come from ath11k hwmon paths. Fallback: if the
		 * new fields are absent (old luci.sysinfo), list all
		 * thermal_zone sensors like v3 did. */
		var tempstr = null;
		var cpuC = null, wifiCs = [];
		if (tf.cpu_temp != null && tf.cpu_temp !== '') {
			var cv = parseInt(tf.cpu_temp, 10);
			if (!isNaN(cv))
				cpuC = (cv / 1000).toFixed(1);
		}
		if (Array.isArray(tf.wifi_temps)) {
			for (var i = 0; i < tf.wifi_temps.length; i++) {
				var wv = parseInt(tf.wifi_temps[i], 10);
				if (!isNaN(wv))
					wifiCs.push((wv / 1000).toFixed(1) + '°C');
			}
		}
		if (cpuC != null && wifiCs.length)
			tempstr = 'CPU: ' + cpuC + '°C, WiFi: ' + wifiCs.join(' ');
		else if (cpuC != null)
			tempstr = 'CPU: ' + cpuC + '°C';
		else if (wifiCs.length)
			tempstr = 'WiFi: ' + wifiCs.join(' ');
		if (tempstr == null) {
			var temps = [];
			var zones = Array.isArray(tf.zones) ? tf.zones : [];
			for (var i = 0; i < zones.length; i++) {
				var t = zones[i].temp, ty = zones[i].type;
				if (t != null && t !== '') {
					var c = parseInt(t, 10);
					if (!isNaN(c)) {
						var label = (ty || ('zone' + zones[i].zone)).replace(/-thermal$/, '');
						temps.push(label + ' ' + (c / 1000).toFixed(1) + '°C');
					}
				}
			}
			if (temps.length)
				tempstr = temps.join(', ');
		}

		/* CPU usage (%): delta of the two /proc/stat samples. */
		var usage = null;
		var c1 = parseCpuStat(tf.cpu_stat), c2 = parseCpuStat((data[6] || {}).cpu_stat);
		if (c1 && c2 && (c2.total - c1.total) > 0)
			usage = (100 * (1 - (c2.idle - c1.idle) / (c2.total - c1.total))).toFixed(1) + '%';

		/* CPU frequency: scaling_cur_freq (live), else cpuinfo_cur_freq.
		 * Both are kHz; show MHz. */
		var freq = tf.scaling_cur_freq || tf.cpuinfo_cur_freq;
		var freqstr = null;
		if (freq != null && freq !== '') {
			var khz = parseInt(freq, 10);
			if (!isNaN(khz) && khz > 0)
				freqstr = (khz / 1000) + ' MHz';
		}

		var fields = [
			_('Hostname'), boardinfo.hostname,
			_('Model'), boardinfo.model,
			_('Architecture'), boardinfo.system,
			_('Target Platform'), (L.isObject(boardinfo.release) ? boardinfo.release.target : ''),
			_('Firmware Version'), (L.isObject(boardinfo.release) ? boardinfo.release.description + ' / ' : '') + (luciversion || ''),
			_('Kernel Version'), boardinfo.kernel,
			_('Local Time'), datestr,
			_('Uptime'), systeminfo.uptime ? '%t'.format(systeminfo.uptime) : null,
			_('Load Average'), Array.isArray(systeminfo.load) ? '%.2f, %.2f, %.2f'.format(systeminfo.load[0] / 65535.0, systeminfo.load[1] / 65535.0, systeminfo.load[2] / 65535.0) : null,
			_('CPU usage (%)'), usage,
			_('Temperature'), tempstr,
			_('CPU frequency'), freqstr
		];
		var table = E('table', { 'class': 'table' });
		for (var i = 0; i < fields.length; i += 2) {
			table.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '33%' }, [fields[i]]),
				E('td', { 'class': 'td left' }, [(fields[i + 1] != null) ? fields[i + 1] : '?'])
			]));
		}
		return table;
	},
	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
