/* jobs.js FULL BASE OUT OFF LIBRARY: the full system's jobs in launchd's list, on request only, beside those that Recovery keeps, and a file for each in /private/tmp/all.
 * FULL and BASE are the two systems' launchd.plist, OFF labels to leave out, LIBRARY the full system's /System/Library. Run by the full system's osascript -l JavaScript. */
ObjC.import('Foundation');
function run(argv) {
	const read = p => $.NSMutableDictionary.dictionaryWithContentsOfFile(p), full = read(argv[0]), base = read(argv[1]), out = argv[2], off = {};
	argv[3].split(',').forEach(x => off[x] = 1);
	const say = [], keys = d => ObjC.deepUnwrap(d.allKeys), S = 'LaunchDaemons', have = {};
	for (const s of keys(full)) say.push(s + ' ' + full.objectForKey(s).count + ' / ' + (base.objectForKey(s).isNil() ? 0 : base.objectForKey(s).count));
	const jobs = $.NSMutableDictionary.dictionaryWithDictionary(base.objectForKey(S));
	for (const p of keys(jobs)) have[ObjC.unwrap(jobs.objectForKey(p).objectForKey('Label'))] = 1;
	let n = 0;
	for (const s of ['LaunchDaemons', 'LaunchAgents']) {
		let all = full.objectForKey(s);
		if (all.isNil()) { all = $.NSMutableDictionary.dictionary; const dir = argv[4] + '/' + s; for (const f of ObjC.deepUnwrap($.NSFileManager.defaultManager.contentsOfDirectoryAtPathError(dir, null))) { const x = read(dir + '/' + f); if (!x.isNil()) all.setObjectForKey(x, '/System/Library/' + s + '/' + f); } say.push(s + ' read ' + all.count); }
		for (const p of keys(all)) {
			const j = $.NSMutableDictionary.dictionaryWithDictionary(all.objectForKey(p)), label = ObjC.unwrap(j.objectForKey('Label')), m = j.objectForKey('MachServices');
			if (!label || have[label] || off[label] || !m || m.isNil()) continue;
			have[label] = 1;
			for (const k of ['RunAtLoad', 'KeepAlive', 'LimitLoadToSessionType', 'LimitLoadToHardware', 'LimitLoadFromHardware', 'LimitLoadToVariant', 'LimitLoadFromVariant', 'LimitLoadToBootMode', 'LimitLoadFromBootMode', 'LaunchEvents', 'StartInterval', 'StartCalendarInterval', 'WatchPaths', 'QueueDirectories', 'StartOnMount', 'Sockets', 'Disabled', '_LimitLoadToBootMode', '_PanicOnCrash', '_PanicOnConsecutiveCrash'])
				j.removeObjectForKey(k);
			jobs.setObjectForKey(j, p); n++; j.writeToFileAtomically('/private/tmp/all/' + label + '.plist', true);
		}
	}
	const all = $.NSMutableDictionary.dictionaryWithDictionary(full);
	all.setObjectForKey(jobs, S);
	const data = $.NSPropertyListSerialization.dataWithPropertyListFormatOptionsError(all, 200, 0, null);
	data.writeToFileAtomically(out, true);
	return say.join('\n') + '\n' + n + ' more jobs, ' + data.length + ' bytes';
}
