import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;

import '../data/fleet.dart';
import '../data/schedules.dart';
import '../main.dart';
import '../models.dart';
import 'action_rows.dart';
import 'common.dart';
import 'desktop_menu.dart' show menuBreak;
import 'desktop_shell.dart' show panelShows, schedulesPanel, showsInPanel;
import 'folder_browser.dart' show chooseFolder;
import 'kit.dart';
import 'page_column.dart';
import 'rig/rig_subline.dart' show HeaderSubLine, headerSubLineStyle;
import 'theme.dart';

/// A computer's schedules, or one project's of them ([folder]): read from the
/// computer each time, with New, edit, Run now, Pause, Repair and Delete.
class SchedulesSection extends StatefulWidget {
  const SchedulesSection({super.key, required this.host, this.folder, this.onLoaded});
  final Host host;
  final String? folder;
  final ValueChanged<HostSchedules>? onLoaded;

  @override
  State<SchedulesSection> createState() => _SchedulesSectionState();
}

class _SchedulesSectionState extends State<SchedulesSection> {
  HostSchedules? _data;
  Object? _error;
  final Set<String> _busy = {};
  bool? _helper;

  @override
  void initState() {
    super.initState();
    _load();
    loadSchedulerHelper().then((zip) {
      if (mounted) setState(() => _helper = zip != null);
    });
  }

  Future<void> _load() async {
    try {
      final data = await readSchedules(widget.host);
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
      });
      widget.onLoaded?.call(data);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// One thing at a time per schedule; the list is read again either way, so it shows what the computer has.
  Future<void> _act(Schedule s, Future<void> Function() change) async {
    setState(() => _busy.add(s.id));
    try {
      await change();
    } catch (e) {
      if (mounted) toast(context, '$e', kind: ToastKind.problem);
    }
    await _load();
    if (mounted) setState(() => _busy.remove(s.id));
  }

  Future<void> _save(Schedule s) => _act(s, () async => saveSchedule(widget.host, s, await loadScheduleScript()));

  Future<void> _delete(Schedule s) async {
    final yes = await confirmSheet(context,
        title: 'Delete this schedule?',
        body: 'Removes "${s.title}" from ${widget.host.name}. An agent it already started keeps running.',
        action: 'Delete');
    if (yes && mounted) await _act(s, () => deleteSchedule(widget.host, s.id));
  }

  Future<void> _form([Schedule? edit]) async {
    await showScheduleForm(context, host: widget.host, folder: widget.folder, edit: edit, zone: _data?.zone);
    // Read again however it closed: a save that couldn't load its job still left files, which show with Repair.
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final data = _data;
    final project = widget.folder == null ? null : data?.absolute(widget.folder!);
    final shown = [
      for (final e in data?.entries ?? const <ScheduleEntry>[])
        if (project == null || isUnder(data!.absolute(e.schedule.folder), project)) e
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      SectionLabel('Schedules${data == null ? '' : ' · ${shown.length}'}',
          // No padding on its right, so its text ends on the card's edge.
          trailing: TextButton(
              onPressed: () => _form(),
              style: TextButton.styleFrom(padding: const EdgeInsets.only(left: 12), minimumSize: const Size(44, 32)),
              child: const Text('New schedule'))),
      if (data != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text('Runs when the computer is awake. Times are ${data.zone}, this computer\'s.',
              style: TextStyle(fontSize: kSmall, color: k.muted)),
        ),
      if (_error != null) ...[
        ErrorBanner('$_error', margin: const EdgeInsets.only(bottom: 8)),
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _load, child: const Text('Retry'))),
      ],
      if (data == null && _error == null)
        const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
      else if (data != null && shown.isEmpty)
        Text('No schedules yet.', style: TextStyle(color: k.muted))
      else if (shown.isNotEmpty)
        BorderedList(children: [for (final e in shown) _row(context, data!, e)]),
    ]);
  }

  Widget _row(BuildContext context, HostSchedules data, ScheduleEntry e) {
    final k = Tokens.of(context);
    final s = e.schedule;
    final failed = e.last?.startsWith('Failed') ?? false;
    final (IconData?, Color, String) mark = s.paused
        ? (Icons.pause, k.muted, 'Paused')
        : !e.installed
            ? (Icons.block, k.muted, 'Not installed')
            : failed
                ? (Icons.cancel, k.removed, 'Failed')
                : (e.last?.startsWith('Started') ?? false)
                    ? (Icons.radio_button_checked, k.added, 'Started')
                    : e.last != null
                        ? (Icons.remove_circle_outline, k.muted, 'Skipped')
                        : (null, k.muted, '');
    List<Widget> buttons(bool wide) {
      // Under the text on a phone: each label starts where the text column does, with the gap after it.
      Widget action(String label, VoidCallback? onPressed, {Color? color}) => TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
              foregroundColor: color,
              padding: wide ? const EdgeInsets.symmetric(horizontal: 10) : const EdgeInsets.only(right: 24),
              minimumSize: const Size(44, 40),
              alignment: Alignment.centerLeft),
          child: Text(label));
      return _busy.contains(s.id)
        ? const <Widget>[Padding(padding: EdgeInsets.all(10), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))]
        : <Widget>[
            if (s.paused)
              action('Resume', () => _save(s.copyWith(paused: false)))
            else if (!e.installed) ...[
              action('Repair', () => _save(s)),
              action('Run now', null),
            ] else ...[
              action('Run now', () => _act(s, () => runScheduleNow(widget.host, s.id))),
              action('Pause', () => _save(s.copyWith(paused: true))),
            ],
            action('Delete', () => _delete(s), color: k.kill),
          ];
    }

    // [below]: a long value (a failure that says what to do) gets the full width under its label.
    Widget fact(String label, String value, {Color? color, bool below = false}) {
      final name = Text(label, style: mono(context, size: kSmall, color: k.muted));
      final text = Text(value, style: mono(context, size: kSmall, color: color ?? k.ink));
      return Padding(
        padding: const EdgeInsets.only(top: 3),
        child: below
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, text])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 90, child: name), Expanded(child: text)]),
      );
    }

    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 600;
      final actions = buttons(wide);
      final guarded = protectedFolder(s.folder);
      return InkWell(
        onTap: () => _form(s),
        child: Padding(
          // The buttons are taller than their text, so on a phone they are the space under it.
          padding: EdgeInsets.fromLTRB(14, 10, 10, wide ? 10 : 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              RuntimeGlyph(s.agent == 'codex' ? 'codex' : 'claude-code'),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(s.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: mono(context, size: kText, color: k.ink).copyWith(fontWeight: FontWeight.w600))),
              if (wide) ...actions,
              const SizedBox(width: 8),
              // A row that never ran keeps the mark's place, so Delete doesn't move into it.
              SizedBox(width: 18, child: mark.$1 == null ? null : Icon(mark.$1, size: 18, color: mark.$2, semanticLabel: mark.$3)),
            ]),
            Padding(
              padding: const EdgeInsets.only(left: 26),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 2),
                  child: Text(
                      [if (widget.folder == null) folderName(s.folder), displayPath(s.folder)].join(' · '),
                      style: mono(context, size: kSmall, color: k.muted)),
                ),
                // A failed run says what to do itself, and one that started has its OK.
                if (guarded != null && !(e.last?.startsWith('Started') ?? false) && !(e.last?.startsWith('Failed: macOS') ?? false))
                  _Guarded(guarded, helper: _helper),
                fact('When', whenText(s, data.zone)),
                fact('Next run', nextText(e, data.now, data.zone), color: e.installed ? null : k.removed),
                fact('Last run', lastText(e, data.now), color: failed ? k.removed : null, below: failed && !wide),
                if (!wide) Wrap(children: actions),
              ]),
            ),
          ]),
        ),
      );
    });
  }
}

/// New schedule, or [edit] one: a dialog on the Mac, a sheet on a phone. True once it is saved on the computer.
Future<bool> showScheduleForm(BuildContext context, {required Host host, String? folder, Schedule? edit, String? zone}) async {
  final hosts = AppScope.read(context).hosts;
  return await showDialogOrSheet<bool>(context,
          dialogTop: 16, child: ScheduleForm(hosts: hosts, host: host, folder: folder, edit: edit, zone: zone)) ??
      false;
}

class ScheduleForm extends StatefulWidget {
  const ScheduleForm({super.key, required this.hosts, required this.host, this.folder, this.edit, this.zone});
  final List<Host> hosts;
  final Host host;
  final String? folder;
  final Schedule? edit;
  final String? zone;

  @override
  State<ScheduleForm> createState() => _ScheduleFormState();
}

class _ScheduleFormState extends State<ScheduleForm> {
  late Host _host = widget.host;
  late String? _zone = widget.zone;
  late String _agent = widget.edit?.agent ?? 'claude';
  /// Only a project's page fills it in: picking one for the person could run an agent in the wrong repository.
  late String? _folder = widget.edit?.folder ?? widget.folder;
  late final _task = TextEditingController(text: widget.edit?.task);
  late final _time = TextEditingController(text: widget.edit?.at ?? '03:00');
  late final Set<int> _days = {...?widget.edit?.days};

  /// Kept across a failed save, so a retry writes the same schedule rather than a second one.
  late final String _id = widget.edit?.id ?? Schedule.newId();
  bool _saving = false;
  Object? _error;

  List<String> get _folders => [
        for (final p in fleet.feedFor(_host).projects)
          if (p.pinned || p.rigs.isNotEmpty || p.loose.isNotEmpty) p.path
      ];

  bool? _helper;

  @override
  void initState() {
    super.initState();
    loadSchedulerHelper().then((zip) {
      if (mounted) setState(() => _helper = zip != null);
    });
    if (_zone == null) _readZone();
  }

  @override
  void dispose() {
    _task.dispose();
    _time.dispose();
    super.dispose();
  }

  Future<void> _readZone() async {
    final host = _host;
    try {
      final data = await readSchedules(host);
      if (mounted && host == _host) setState(() => _zone = data.zone);
    } catch (_) {
      // The zone is a label; saving says what is wrong with the computer.
    }
  }

  /// `3:00` is `03:00`; anything that isn't a time of day is null.
  String? get _at {
    final m = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$').firstMatch(_time.text.trim());
    return m == null ? null : '${m[1]!.padLeft(2, '0')}:${m[2]}';
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final s = Schedule(
        id: _id,
        agent: _agent,
        folder: _folder!,
        task: _task.text.trim(),
        at: _at!,
        days: _days.toList(),
        paused: widget.edit?.paused ?? false);
    try {
      await saveSchedule(_host, s, await loadScheduleScript());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e;
        });
      }
    }
  }

  Widget _picker(String label, String value, VoidCallback? onTap) {
    final k = Tokens.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: '$label: $value',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: k.control, borderRadius: BorderRadius.circular(8), border: Border.all(color: k.border)),
          child: Row(children: [
            Expanded(child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(context, size: kText, color: k.ink))),
            if (onTap != null) Icon(Icons.arrow_drop_down, color: k.muted),
          ]),
        ),
      ),
    );
  }

  void _pickHost() => showActionRows(context, 'Computer', (
        items: [
          for (final h in widget.hosts)
            (
              h == _host ? Icons.check : Icons.computer_outlined,
              h.name,
              null,
              () {
                if (h == _host) return;
                setState(() {
                  _host = h;
                  _zone = null;
                  _folder = null;
                });
                _readZone();
              }
            ),
        ],
        danger: const [],
      ));

  void _pickFolder() => showActionRows(context, 'Folder', (
        items: [
          for (final p in {if (_folder != null) _folder!, ..._folders})
            (p == _folder ? Icons.check : Icons.folder_outlined, displayPath(p), null, () => setState(() => _folder = p)),
          menuBreak,
          (
            Icons.add,
            'Choose another folder…',
            null,
            () async {
              final path = await chooseFolder(context, _host, title: 'Choose a folder');
              if (path != null && mounted) setState(() => _folder = path);
            }
          ),
        ],
        danger: const [],
      ));

  Widget _day(String label, bool on, VoidCallback onTap) {
    final k = Tokens.of(context);
    return Semantics(
      selected: on,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 44),
            padding: EdgeInsets.zero,
            backgroundColor: on ? k.accent.withValues(alpha: 0.18) : k.control,
            foregroundColor: on ? k.ink : k.muted,
            side: BorderSide(color: on ? k.accent : k.border)),
        child: Text(label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    Widget label(String text) => Padding(padding: const EdgeInsets.only(top: 8), child: SectionLabel(text));
    final ready = !_saving && _folder != null && _at != null && _task.text.trim().isNotEmpty;
    // The fields scroll; Cancel and Add stay in view under them, with a failed save's reason.
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Flexible(
          child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(widget.edit == null ? 'New schedule' : 'Edit schedule',
                    style: TextStyle(fontSize: kTitle, fontWeight: FontWeight.w700))),
            IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
          ]),
          label('Agent'),
          Segmented<String>(
            values: const ['claude', 'codex'],
            labels: const ['Claude Code', 'Codex'],
            selected: _agent,
            onChanged: (v) => setState(() => _agent = v),
            semanticLabel: 'Agent',
          ),
          if (_agent == 'codex')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Codex does not send a phone alert when it asks for permission. Open the agent to answer.',
                  style: TextStyle(fontSize: kSmall, color: k.muted)),
            ),
          label('Computer'),
          // A schedule lives on its computer, so editing one can't move it.
          _picker('Computer', [_host.name, if (_zone != null) _zone!].join(' · '),
              widget.edit == null && widget.hosts.length > 1 ? _pickHost : null),
          label('Folder'),
          _picker('Folder', _folder == null ? 'Choose a folder' : displayPath(_folder!), _pickFolder),
          if (_folder != null)
            if (protectedFolder(_folder!) case final guarded?) _Guarded(guarded, helper: _helper),
          label('Task'),
          TextField(
            controller: _task,
            minLines: 3,
            maxLines: 6,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(hintText: 'What should it do?'),
          ),
          label('Time on ${_host.name}'),
          TextField(
            controller: _time,
            keyboardType: TextInputType.datetime,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9:]'))],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                hintText: 'HH:MM', suffixText: _zone, errorText: _at == null ? 'A time like 03:00' : null),
          ),
          label('Days'),
          LayoutBuilder(builder: (context, box) {
            final every = _day('Every', _days.isEmpty, () => setState(_days.clear));
            final week = [
              for (final (i, d) in const ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'].indexed) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                    child: _day(d, _days.contains(i + 1),
                        () => setState(() => _days.contains(i + 1) ? _days.remove(i + 1) : _days.add(i + 1)))),
              ]
            ];
            // One row where it fits; on a narrow phone Every has its own line and the week stays together.
            return box.maxWidth >= 320
                ? Row(children: [Expanded(flex: 2, child: every), const SizedBox(width: 6), Expanded(flex: 7, child: Row(children: week))])
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [every, const SizedBox(height: 6), Row(children: week)]);
          }),
          const SizedBox(height: 12),
          Text(
              'Runs when the computer is awake. If it was asleep and wakes within 2 hours of the time, it still runs; '
              'later than that it is skipped and says so.',
              style: TextStyle(fontSize: kSmall, color: k.muted)),
        ]),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.viewInsetsOf(context).bottom + 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_error != null) ErrorBanner('$_error', margin: const EdgeInsets.only(bottom: 12)),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: ready ? _submit : null,
                child: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(widget.edit == null ? 'Add schedule' : 'Save'),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Said up front, before a run there fails: a muted line, not a warning colour.
class _Guarded extends StatelessWidget {
  const _Guarded(this.folder, {required this.helper});
  final String folder;

  /// Whether this build ships the helper; null while that is being read.
  final bool? helper;

  @override
  Widget build(BuildContext context) => helper == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
              helper!
                  ? 'Needs your OK for $folder once: press Run now while at that Mac and click Allow.'
                  : 'macOS blocks scheduled runs in $folder, and this version has no helper for that yet. '
                      'Move the project, or update PocketRig and save this again.',
              style: TextStyle(fontSize: kSmall, color: Tokens.of(context).muted)),
        );
}

/// A computer's Schedules page, from the "Schedules" item in its menu.
class ComputerSchedulesScreen extends StatefulWidget {
  const ComputerSchedulesScreen({super.key, required this.host});
  final Host host;

  @override
  State<ComputerSchedulesScreen> createState() => _ComputerSchedulesScreenState();
}

class _ComputerSchedulesScreenState extends State<ComputerSchedulesScreen> {
  HostSchedules? _data;

  String get _panelKey => '$schedulesPanel${widget.host.id}';

  @override
  void dispose() {
    final key = _panelKey;
    // Back to what was under it: the sidebar's own selection shows again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (panelShows.value == key) panelShows.value = null;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    // No sidebar row stands for this page, so none stays lit.
    showsInPanel(context, _panelKey);
    return Scaffold(
      body: Column(children: [
        PageHeader(
          titleIcon: const Icon(Icons.computer_outlined, size: 22),
          title: host.name,
          bottom: HeaderSubLine(children: [
            Text(['macOS', if (_data case final d?) zoneText(d.zone, d.offset)].join(' · '), style: headerSubLineStyle(context)),
          ]),
        ),
        Expanded(
          child: pageBody(
              alignment: Alignment.topLeft,
              SafeArea(
                top: false,
                child: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 28), children: [
                  SchedulesSection(
                      host: host,
                      onLoaded: (d) {
                        if (mounted) setState(() => _data = d);
                      }),
                ]),
              )),
        ),
      ]),
    );
  }
}
