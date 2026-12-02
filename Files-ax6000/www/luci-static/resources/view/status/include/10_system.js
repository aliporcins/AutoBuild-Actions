'use strict';
'require baseclass';
'require rpc';
'require uci';

/* Patched 10_system.js (2026-12-03 v3, AX6000 / LuCI Master).
 * Upstream LuCI Master has NO Temperature or CPU rows on Status >
 * Overview (the 24.10 rows came from ImmortalWrt's autocore package,
 * which this image does not ship). This version adds two rows:
 *   Temperature    -- all thermal zones, labelled by sensor type
 *                     (e.g. "cpu 56.0°C, ubi32 54.0°C"), read from
 *                     /sys/class/thermal/thermal_zoneN/temp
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
 * NOTE: on this device the CPU scales between 1008 and 1296 MHz
 * (scaling_available_frequencies), so the frequency is a live
 * reading, not a fixed value. There is no hardcoded fallback. */

var callGetUnixtime = rpc.declare({ object: 'luci', method: 'getUnixtime', expect: { result: 0 } });
var callLuciVersion = rpc.declare({ object: 'luci', method: 'getVersion' });
var callSystemBoard = rpc.declare({ object: 'system', method: 'board' });
var callSystemInfo = rpc.declare({ object: 'system', method: 'info' });
var callSysTempFreq = rpc.declare({ object: 'luci.sysinfo', method: 'getTempFreq' });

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
		]);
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

		/* Temperature + CPU frequency via luci.sysinfo getTempFreq.
		 * data[5] = { zones: [{zone, type, temp}], scaling_cur_freq,
		 *             cpuinfo_cur_freq }; unreadable items are null. */
		var tf = data[5] || {};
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
		var tempstr = temps.length ? temps.join(', ') : null;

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
