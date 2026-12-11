import 'dart:convert';

import 'package:flutter/services.dart' show Uint8List, rootBundle;

import '../api/openrig_client.dart';
import '../models.dart';
import '../ssh/ssh_exec.dart';
import 'host_setup.dart' show uploadCommands;
import 'projects.dart';

/// An agent started on a computer at a set time. It lives on that computer
/// (`~/.config/pocketrig/schedules/<id>.json` plus a launchd job), so every
/// device reads the same list. See `host/watcher/schedule-run.sh`.
class Schedule {
  Schedule({
    required this.id,
    required this.agent,
    required this.folder,
    required this.task,
    required this.at,
    List<int> days = const [],
    this.paused = false,
  }) : days = days.length >= 7 ? const [] : ([...days]..sort());

  final String id;

  /// `claude` or `codex`.
  final String agent;
  final String folder;
  final String task;

  /// `HH:MM` on the computer's own clock.
  final String at;

  /// 1 (Monday) to 7; empty is every day.
  final List<int> days;
  final bool paused;

  String get title => task.trim().split('\n').first.trim();

  /// Ids end up in file names and commands, so only these.
  static final idPattern = RegExp(r'^[A-Za-z0-9_-]+$');

  static String newId() => 's${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';

  Schedule copyWith({bool? paused}) =>
      Schedule(id: id, agent: agent, folder: folder, task: task, at: at, days: days, paused: paused ?? this.paused);

  Map<String, Object> toJson() =>
      {'id': id, 'agent': agent, 'folder': folder, 'task': task, 'at': at, 'days': days, 'paused': paused};

  static Schedule? fromJson(Object? j) {
    if (j case {'id': final String id, 'agent': final String agent, 'folder': final String folder, 'task': final String task, 'at': final String at}
        when idPattern.hasMatch(id) && RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(at)) {
      return Schedule(
          id: id,
          agent: agent,
          folder: folder,
          task: task,
          at: at,
          days: [if (j['days'] case final List l) for (final d in l) if (d is int && d >= 1 && d <= 7) d],
          paused: j['paused'] == true);
    }
    return null;
  }
}

/// A schedule as the computer has it now.
class ScheduleEntry {
  ScheduleEntry(this.schedule, {required this.loaded, this.lastAt, this.last});
  final Schedule schedule;

  /// launchd has the job.
  final bool loaded;
  final DateTime? lastAt;

  /// `Started`, `Skipped: …` or `Failed: …`.
  final String? last;

  /// A paused schedule has no job on purpose.
  bool get installed => schedule.paused || loaded;
}

class HostSchedules {
  HostSchedules(this.entries, {required this.now, required this.zone, required this.offset, required this.home});
  final List<ScheduleEntry> entries;

  /// The computer's wall clock, held as UTC so this device's zone never shifts it.
  final DateTime now;

  /// `CET`, and `+0100`.
  final String zone, offset;
  final String home;

  /// A folder with `~` written out, as the computer would.
  String absolute(String folder) =>
      folder == '~' ? home : (folder.startsWith('~/') ? '$home${folder.substring(1)}' : folder);
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
String _date(DateTime t) => '${_days[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}';
bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// The next time [s] fires after [now], both on the computer's clock.
DateTime nextRun(Schedule s, DateTime now) {
  final h = int.parse(s.at.substring(0, 2)), m = int.parse(s.at.substring(3));
  for (var i = 0;; i++) {
    final t = DateTime.utc(now.year, now.month, now.day + i, h, m);
    if (t.isAfter(now) && (s.days.isEmpty || s.days.contains(t.weekday))) return t;
  }
}

String whenText(Schedule s, String zone) =>
    '${s.days.isEmpty ? 'Every day' : [for (final d in s.days) _days[d - 1]].join(', ')} ${s.at} $zone';

String nextText(ScheduleEntry e, DateTime now, String zone) {
  if (e.schedule.paused) return 'Paused';
  if (!e.installed) return 'Not installed on this computer';
  final t = nextRun(e.schedule, now);
  return '${_sameDay(t, now) ? 'Today' : _date(t)} ${_hm(t)} $zone';
}

String lastText(ScheduleEntry e, DateTime now) {
  final last = e.last, at = e.lastAt;
  if (last == null) return 'Never run';
  if (!last.startsWith('Started') || at == null) return last;
  // `Started, closed the previous run` keeps its second half after the time.
  final then = last.substring('Started'.length);
  if (_sameDay(at, now)) return 'Started ${_hm(at)} today$then';
  if (now.difference(at) < const Duration(days: 7)) return 'Started ${_days[at.weekday - 1]} ${_hm(at)}$then';
  return 'Started ${at.day} ${_months[at.month - 1]} ${_hm(at)}$then';
}

/// The folder macOS guards that [path] is in (a launchd job may be refused there), or null.
String? protectedFolder(String path) => RegExp(r'^~/(Documents|Desktop|Downloads)(/|$)').firstMatch(displayPath(path))?.group(1);

/// `CET (UTC+1)`.
String zoneText(String zone, String offset) {
  final m = RegExp(r'^([+-])(\d\d)(\d\d)$').firstMatch(offset);
  if (m == null) return zone;
  final min = m[3] == '00' ? '' : ':${m[3]}';
  return '$zone (UTC${m[1]}${int.parse(m[2]!)}$min)';
}

/// An id goes into file names, `rm -f` and the plist, so anything else stops here, in release builds too.
String _checkedId(String id) => Schedule.idPattern.hasMatch(id) ? id : throw ArgumentError.value(id, 'id', 'not a schedule id');

String scheduleLabel(String id) => 'dev.pocketrig.schedule.${_checkedId(id)}';

String _xml(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// The launchd job for [s]; [home] because launchd takes only absolute paths.
String schedulePlist(Schedule s, String home) {
  final h = int.parse(s.at.substring(0, 2)), m = int.parse(s.at.substring(3));
  String when(int? day) => '<dict>${day == null ? '' : '<key>Weekday</key><integer>$day</integer>'}'
      '<key>Hour</key><integer>$h</integer><key>Minute</key><integer>$m</integer></dict>';
  return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${scheduleLabel(s.id)}</string>
  <key>ProgramArguments</key>
  <array><string>/bin/sh</string><string>${_xml(home)}/.config/pocketrig/schedules/run.sh</string><string>${s.id}</string></array>
  <key>StartCalendarInterval</key>
  ${s.days.isEmpty ? when(null) : '<array>${s.days.map(when).join()}</array>'}
</dict>
</plist>
''';
}

const _dir = r'"$HOME"/.config/pocketrig/schedules';
const _agents = r'"$HOME"/Library/LaunchAgents';

const _head = r'''fail() { echo "pocketrig-schedule-error $1"; exit 0; }
d="$HOME/.config/pocketrig/schedules"
a="$HOME/Library/LaunchAgents"
u="gui/$(id -u)"
''';

/// Read-only: the computer's clock and zone, then each schedule.
const scheduleListScript = '$_head' r'''command -v launchctl >/dev/null 2>&1 || fail not-macos
date '+pr-now %Y-%m-%dT%H:%M %z %Z'
echo "pr-home $HOME"
for f in "$d"/*.json; do
  [ -f "$f" ] || continue
  id=${f##*/}; id=${id%.json}
  case "$id" in *[!A-Za-z0-9_-]*) continue ;; esac
  # printf: sh's echo would expand the \n inside the JSON.
  printf 'pr-json %s\n' "$(tr -d '\n' < "$f")"
  [ -f "$a/dev.pocketrig.schedule.$id.plist" ] && launchctl print "$u/dev.pocketrig.schedule.$id" >/dev/null 2>&1 && echo pr-loaded
  [ -f "$d/$id.last" ] && printf 'pr-last %s\n' "$(head -n 1 "$d/$id.last")"
done
echo pr-done
''';

/// Nothing is written to a computer that couldn't run it.
const schedulePreflight = '$_head' r'''command -v launchctl >/dev/null 2>&1 || fail not-macos
launchctl print "$u" >/dev/null 2>&1 || fail no-login
command -v tmux >/dev/null 2>&1 || fail no-tmux
echo "pr-home $HOME"
echo pocketrig-schedule-ok
''';

/// After the files are in place: (re)loads the job. A paused schedule loses its
/// plist, because launchd loads every plist in LaunchAgents at the next login.
String scheduleLoadScript(Schedule s) {
  final label = scheduleLabel(s.id);
  return '$_head'
      'launchctl bootout "\$u/$label" 2>/dev/null\n'
      // launchd refuses (error 5) while the old job is still going down, so it gets a few seconds.
      '${s.paused ? 'rm -f "\$a/$label.plist"\n' : 'i=0; until launchctl bootstrap "\$u" "\$a/$label.plist" 2>/dev/null; do i=\$((i + 1)); [ "\$i" -lt 10 ] || fail load; sleep 0.5; done\n'}'
      'echo pocketrig-schedule-ok\n';
}

const _helperApp = r'"$HOME/Library/Application Support/PocketRig/Pocket Rig Scheduler.app"';

/// Once no schedule is in a folder macOS guards, the helper and its permission go. Reset first: tccutil only knows
/// an app that is still there.
const _dropHelper = 'h=$_helperApp\n' r'''if [ -d "$h" ]; then
  used=
  for f in "$d"/*.json; do
    [ -f "$f" ] || continue
    case "$(plutil -extract folder raw -o - "$f" 2>/dev/null)/" in
      '~/Documents/'*|'~/Desktop/'*|'~/Downloads/'*|"$HOME"/Documents/*|"$HOME"/Desktop/*|"$HOME"/Downloads/*) used=1 ;;
    esac
  done
  if [ -z "$used" ]; then
    tccutil reset All dev.pocketrig.scheduler >/dev/null 2>&1
    rm -rf "$h"
    rmdir "${h%/*}" 2>/dev/null
  fi
fi
''';

/// Unpacks the signed helper that arrives on stdin (base64), and swaps it in whole.
const schedulerInstallScript = '$_head' r'''p="$HOME/Library/Application Support/PocketRig"
t="$p/.new.$$"
n="Pocket Rig Scheduler.app"
rm -rf "$t"; mkdir -p "$t" || fail helper
base64 -D > "$t/h.zip" && ditto -x -k "$t/h.zip" "$t" && [ -x "$t/$n/Contents/MacOS/pocketrig-scheduler" ] &&
  rm -rf "$p/$n" && mv "$t/$n" "$p/$n" || { rm -rf "$t"; fail helper; }
rm -rf "$t"
echo pocketrig-schedule-ok
''';

/// The signed helper this build ships (`host/scheduler/sign.sh`), or null while it has none. Tests replace it.
Future<Uint8List?> Function() loadSchedulerHelper = bundledSchedulerHelper;

Future<Uint8List?> bundledSchedulerHelper() async {
  try {
    final data = await rootBundle.load('assets/scheduler/PocketRigScheduler.zip');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } catch (_) {
    return null;
  }
}

/// Takes everything of one schedule off the computer; the last one takes the
/// shared script and the folder with it.
String scheduleDeleteScript(String id) {
  final label = scheduleLabel(id);
  return '$_head'
      'launchctl bootout "\$u/$label" 2>/dev/null\n'
      'rm -f "\$a/$label.plist" "\$a/$label.plist.tmp" "\$d/$id.json" "\$d/$id.json.tmp" '
      '"\$d/$id.last" "\$d/$id.last.tmp" "\$d/$id.session" "\$d/$id.now"\n'
      '$_dropHelper'
      'ls "\$d"/*.json >/dev/null 2>&1 || { rm -f "\$d/run.sh" "\$d/run.sh.tmp"; rmdir "\$d" 2>/dev/null; }\n'
      '{ [ -e "\$a/$label.plist" ] || [ -e "\$d/$id.json" ]; } && fail left\n'
      'echo pocketrig-schedule-ok\n';
}

/// Kicks the same job the clock would, with a marker that says "don't judge the time" (it carries when it was
/// left, so one nothing picked up doesn't do that later). Waits for a new result: run.sh moves a new file into place.
String scheduleRunNowScript(String id) {
  final label = scheduleLabel(id);
  return '$_head'
      'before=\$(ls -i "\$d/$id.last" 2>/dev/null)\n'
      'date +%s > "\$d/$id.now"\n'
      'launchctl kickstart "\$u/$label" >/dev/null 2>&1 || { rm -f "\$d/$id.now"; fail not-loaded; }\n'
      'i=0; while [ "\$i" -lt 30 ] && [ "\$(ls -i "\$d/$id.last" 2>/dev/null)" = "\$before" ]; do sleep 0.5; i=\$((i + 1)); done\n'
      'echo pocketrig-schedule-ok\n';
}

/// The schedules folder is the person's alone: the task text lives in it.
const scheduleFolderScript = '$_head' r'''mkdir -p "$HOME/.config/pocketrig" && mkdir -p -m 700 "$d" && chmod 700 "$d" || fail folder
echo pocketrig-schedule-ok
''';

/// Writes the [bytes] of `<id>.json` that arrive on stdin, 600 from the first byte, and keeps the old file unless
/// all of them got here.
String scheduleWriteScript(String id, int bytes) {
  final f = '"\$d/${_checkedId(id)}.json';
  return '$_head'
      'umask 077\n'
      'cat > $f.tmp" && [ "\$(wc -c < $f.tmp")" -eq $bytes ] && mv -f $f.tmp" $f" || fail write\n'
      'echo pocketrig-schedule-ok\n';
}

void _check(String out) {
  if (out.contains('pocketrig-schedule-ok')) return;
  throw OpenRigException(switch (RegExp(r'pocketrig-schedule-error (\S+)').firstMatch(out)?.group(1)) {
    'not-macos' => 'Schedules need a Mac. Nothing was changed.',
    'no-login' => 'Log in at the Mac, then try again. Nothing was changed.',
    'no-tmux' => 'tmux isn\'t installed on this computer. Nothing was changed.',
    'load' => 'Saved, but macOS wouldn\'t load it. Press Repair, or log in at the Mac first.',
    'not-loaded' => 'It isn\'t installed on this computer. Press Repair.',
    'left' => 'Couldn\'t remove all of it. Check the computer.',
    'folder' || 'write' => 'Couldn\'t write it on the computer. Try again.',
    'helper' => 'Couldn\'t install the scheduler helper on the computer. Try again.',
    _ => 'The computer gave no result. Check it before trying again.',
  });
}

HostSchedules parseSchedules(String out) {
  if (out.contains('pocketrig-schedule-error not-macos')) throw OpenRigException('Schedules need a Mac.');
  if (!out.contains('pr-done')) throw OpenRigException('Couldn\'t read the schedules: ${out.trim()}');
  DateTime? now;
  var zone = '', offset = '', home = '';
  final entries = <ScheduleEntry>[];
  Schedule? s;
  var loaded = false;
  DateTime? lastAt;
  String? last;
  void flush() {
    if (s case final one?) entries.add(ScheduleEntry(one, loaded: loaded, lastAt: lastAt, last: last));
    s = null;
    loaded = false;
    lastAt = null;
    last = null;
  }

  DateTime? wall(String t) => DateTime.tryParse('$t:00Z');
  for (final line in const LineSplitter().convert(out)) {
    final space = line.indexOf(' ');
    final key = space < 0 ? line : line.substring(0, space), rest = space < 0 ? '' : line.substring(space + 1);
    switch (key) {
      case 'pr-now':
        if (rest.split(' ') case [final t, final o, final z, ...]) (now, offset, zone) = (wall(t), o, z);
      case 'pr-home':
        home = rest;
      case 'pr-json':
        flush();
        try {
          s = Schedule.fromJson(jsonDecode(rest));
        } on FormatException {
          // Someone else's file in the folder.
        }
      case 'pr-loaded':
        loaded = true;
      case 'pr-last':
        final cut = rest.indexOf(' ');
        if (cut > 0) (lastAt, last) = (wall(rest.substring(0, cut)), rest.substring(cut + 1));
      case 'pr-done':
        flush();
    }
  }
  if (now == null) throw OpenRigException('Couldn\'t read the computer\'s time.');
  entries.sort((a, b) => a.schedule.at.compareTo(b.schedule.at));
  return HostSchedules(entries, now: now, zone: zone, offset: offset, home: home);
}

Future<String> _sh(SshExec ssh, String script) => ssh.runLogin('sh -c ${shQuote(script)}');

Future<HostSchedules> readSchedules(Host host) =>
    SshExec.use(host, (ssh) async => parseSchedules(await _sh(ssh, scheduleListScript)));

Future<String> loadScheduleScript() => rootBundle.loadString('host/watcher/schedule-run.sh');

/// Creates, edits, pauses, resumes or repairs [s]: the same files either way,
/// each written to a temp name and moved into place.
Future<void> saveSchedule(Host host, Schedule s, String runScript) => SshExec.use(host, (ssh) async {
      _checkedId(s.id);
      final out = await _sh(ssh, schedulePreflight);
      _check(out);
      final home = RegExp(r'^pr-home (.+)$', multiLine: true).firstMatch(out)?.group(1)?.trimRight();
      if (home == null) throw OpenRigException('Couldn\'t find the home folder. Nothing was changed.');
      _check(await _sh(ssh, scheduleFolderScript));
      final guarded = protectedFolder(s.folder) != null;
      if (guarded) {
        if (await loadSchedulerHelper() case final helper?) {
          _check(await ssh.runWithInput('sh -c ${shQuote(schedulerInstallScript)}', base64Encode(helper)));
        }
      }
      for (final c in uploadCommands('run.sh', runScript, dir: _dir, mode: '700')) {
        await ssh.run(c);
      }
      // Over stdin, never in a command line: another user on the computer can read those.
      final json = jsonEncode(s.toJson());
      _check(await ssh.runWithInput('sh -c ${shQuote(scheduleWriteScript(s.id, utf8.encode(json).length))}', json));
      if (!s.paused) {
        for (final c in uploadCommands('${scheduleLabel(s.id)}.plist', schedulePlist(s, home), dir: _agents, mode: '644')) {
          await ssh.run(c);
        }
      }
      // Moved out of a guarded folder: it may have been the last one there.
      if (!guarded) _check(await _sh(ssh, '$_head${_dropHelper}echo pocketrig-schedule-ok\n'));
      _check(await _sh(ssh, scheduleLoadScript(s)));
    });

Future<void> deleteSchedule(Host host, String id) =>
    SshExec.use(host, (ssh) async => _check(await _sh(ssh, scheduleDeleteScript(id))));

Future<void> runScheduleNow(Host host, String id) =>
    SshExec.use(host, (ssh) async => _check(await _sh(ssh, scheduleRunNowScript(id))));
