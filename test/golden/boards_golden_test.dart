import 'dart:async' show unawaited;
import 'package:pocket_rig/ui/action_rows.dart' show showActionRows;
import 'package:pocket_rig/ui/rig/seat_actions.dart' show seatMenuRows;
import 'dart:io' show File;
import 'dart:ui' as ui;
import 'dart:convert' show jsonEncode;
import 'package:pocket_rig/ui/launch_sheet.dart' show LaunchSheet;
import 'package:pocket_rig/data/agent_jobs.dart' show AgentJob;
import 'package:pocket_rig/ui/rig/output_tab.dart' show OutputTab;
import 'package:pocket_rig/data/core_ask.dart' show CoreQuestion;
import 'package:pocket_rig/data/agent_questions.dart' show AgentAsk;
import 'package:pocket_rig/ui/questions_tab.dart' show SeatAsks;
import 'package:pocket_rig/ui/agent_panels.dart' show AgentPanelDock;
// Golden tests for every board of the "RigPocket wireframes" canvas: the
// real screens, rendered on a 390×844 phone against the fake host in
// fixtures.dart, in light and dark.
//
//   flutter test test/golden                    # compare
//   flutter test test/golden --update-goldens   # regenerate
import 'dart:ui' show PointerDeviceKind;

import 'package:alchemist/alchemist.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/option_sheet.dart' show OptionSheet;
import 'package:pocket_rig/ui/rig/seat_queue.dart';
import 'package:pocket_rig/models.dart' show Rig, Seat;
import 'package:pocket_rig/ui/rig/rig_graph_live.dart' show RigGraphLive;
import 'package:pocket_rig/ui/rig/graph_panel.dart' show GraphPanelBody;
import 'package:pocket_rig/ui/rig/rig_graph.dart' show GraphSeatCard;
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/data/subagents.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/data/rig_spec.dart';
import 'package:pocket_rig/models.dart' show Host, Project, Seat, WatchdogJob;
import 'package:pocket_rig/terminal/transport.dart';
import 'package:pocket_rig/ui/chat_screen.dart';
import 'package:pocket_rig/ui/chat/message_views.dart' show UserBubble;
import 'package:pocket_rig/ui/chat/rig_chat_pager.dart' show RigChatPager;
import 'package:pocket_rig/ui/check_row.dart';
import 'package:pocket_rig/ui/common.dart' show appNow, debugClock;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/chat/question_card.dart' show AskQuestion, QuestionCard;
import 'package:pocket_rig/data/plugin_install.dart' show loadCatalog;
import 'package:pocket_rig/data/plugins.dart' show parsePlugin, pluginStore;
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell, panelShows;
import 'package:pocket_rig/ui/plugins_screen.dart';
import 'package:pocket_rig/ui/hosts/colour_picker.dart' show CustomColourPicker;
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:pocket_rig/data/host_stats.dart';
import 'package:pocket_rig/ui/computer_page.dart';
import 'package:pocket_rig/ui/new_sheet.dart' show showNew;
import 'package:pocket_rig/ui/hosts_screen.dart';
import 'package:pocket_rig/ui/inbox/question_carousel.dart';
import 'package:pocket_rig/ui/tab_strip.dart';
import 'package:pocket_rig/ui/answer_bar.dart' show AnswerBar;
import 'package:pocket_rig/ui/kit.dart' show AgentRow, BorderedList, FilterPill, KillBar, Panel, SectionLabel, showDialogOrSheet;
import 'package:pocket_rig/ui/loose_agent_screen.dart';
import 'package:pocket_rig/ui/needs_you_banner.dart';
import 'package:pocket_rig/ui/agent_details.dart' show AgentDetails, SeatDetailsScreen;
import 'package:pocket_rig/ui/project_files.dart' show ProjectFilesScreen;
import 'package:pocket_rig/ui/recent_screen.dart' show RecentScreen;
import 'package:pocket_rig/ui/registry_hosts_screen.dart';
import 'package:pocket_rig/ui/project_screen.dart';
import 'package:pocket_rig/ui/rig/team_details.dart' show TeamDetails;
import 'package:pocket_rig/ui/rig/work_queue_screen.dart' show WorkScreen;
import 'package:pocket_rig/ui/rig/overview_tab.dart' show StartingCard;
import 'package:pocket_rig/ui/rig/seats_tab.dart' show SeatList;
import 'package:pocket_rig/ui/rig_screen.dart';
import 'package:pocket_rig/ui/rig_screen.dart' show RigScreen;
import 'package:pocket_rig/ui/rig/rig_tab_strip.dart' show RigTab;
import 'package:pocket_rig/ui/rigs_home.dart';
import 'package:pocket_rig/ui/news.dart';
import 'package:pocket_rig/ui/usage_screen.dart' show UsageScreen;
import 'package:pocket_rig/data/usage_rings.dart' show UsageReading, usageWindowSeconds;
import 'package:pocket_rig/data/accounts.dart';
import 'package:pocket_rig/ui/spec_editor_screen.dart';
import 'package:pocket_rig/ui/spec_screen.dart';
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/main_agent.dart' show MainMarkOfSeat;
import 'package:pocket_rig/ui/terminal_screen.dart';

import 'package:pocket_rig/api/openrig_client.dart' show OpenRigClient, OpenRigException;
import 'package:pocket_rig/models.dart' show AttentionItem, QueueItem;
import 'package:pocket_rig/ui/inbox/person_reply.dart' show PersonReplyBox, resetRepliedNow;
import 'package:pocket_rig/ui/rig/queue_board.dart' show BoardColumn, QueueCard, QueueCardDetail, stateLine;
import 'package:pocket_rig/data/project_icons.dart' show ProjectIcon, projectIcons;
import 'package:pocket_rig/data/outbox.dart' show OutMessage;
import 'package:pocket_rig/ui/project_tile.dart' show ProjectTile;
import 'package:pocket_rig/ui/host_color.dart' show hostPalette;
import 'package:pocket_rig/ui/home_body.dart' show WorkingNowCard, WorkingRow;
import 'package:pocket_rig/ui/permission_card.dart' show RequestCard;
import 'package:pocket_rig/ui/rig/rig_chat.dart' show HandoffDetail;
import 'package:pocket_rig/ui/theme.dart' show compactAction, kDialogWidth;

import 'fixtures.dart';

/// Let polling, SSH and the fake streams land (3 s in 100 ms steps), without
/// pumpAndSettle, which never settles while a spinner is visible.
/// conveyor's lead has a log in the cache, so its Inbox card shows what it did before it asked (the other seats have none).
/// A Mac window: the rig page's List | Tiles switch shows.
/// Conveyor's lead is the team's main agent: the flag, and a fresh fleet and clients (a client keeps the representative it read).
void _markMain() {
  markConveyorMain = true;
  fleet.reset();
  AppScope.resetClients();
}

void _asDesktop() {
  isDesktop = true;
  addTearDown(() => isDesktop = false);
}

/// The mockups' tasks on conveyor's queue (the fake daemon's /api/queue/list), beside the fixture's four. Called from the screen's
/// builder (the screen reads the list as it is built), once per scenario: the second call adds nothing.
void _withBoardTasks() {
  if (queueAdded.any((q) => q['qitemId'] == 'b1')) return;
  final now = (debugClock ?? DateTime.now()).toUtc(); // the boards' pinned clock, as the fixture's own rows use
  String ago(Duration d) => now.subtract(d).toIso8601String();
  const m = Duration(minutes: 1), h = Duration(hours: 1);
  Map<String, Object?> t(String id, String summary, String state, String from, String to, Duration age, [Map<String, Object?> more = const {}]) =>
      {'qitemId': id, 'summary': summary, 'state': state, 'priority': 'routine', 'sourceSession': from, 'destinationSession': to,
        'tsCreated': ago(age), 'tsUpdated': ago(age), 'body': summary, ...more};
  const slice = ['mission:OPR.99.0.5', 'slice:OPR.99.0.5.3'];
  // b3 is this person's ask: their Needs you feed carries it, so the board draws it as for you.
  extraAttention.add({'id': 'queue:b3', 'kind': 'action', 'summary': 'Ship 2.4 today or wait for the fix?', 'asker': 'lead@conveyor', 'at': ago(m * 12)});
  queueAdded.addAll([
    t('b1', 'Refund email template', 'pending', 'lead@conveyor', 'impl@conveyor', m * 12, {'tags': slice}),
    t('b2', 'Refund endpoint', 'in-progress', 'lead@conveyor', 'impl@conveyor', h * 2,
        {'priority': 'urgent', 'claimedAt': ago(m * 41), 'tsUpdated': ago(m * 41), 'tags': slice}),
    t('b3', 'Ship 2.4 today or wait for the fix?', 'pending', 'lead@conveyor', 'human@kernel', m * 12, {
      'humanQuestions': [
        {'id': 'ship', 'question': 'Ship 2.4 today or wait for the fix?', 'options': [{'id': 'now', 'label': 'Ship today'}, {'id': 'wait', 'label': 'Wait'}]},
      ],
    }),
    t('b4', 'Release 2.4', 'blocked', 'lead@conveyor', 'lead@conveyor', m * 12, {'blockedOn': 'b3', 'tags': ['mission:OPR.99.0.5', 'slice:OPR.99.0.5.2']}),
    t('b5', 'Review the retry change', 'blocked', 'lead@conveyor', 'review@conveyor', h, {
      'blockedOn': 'b2',
      'body': 'When impl\'s refund endpoint is in, review the retry change on feat/409-retry with it. Check the backoff caps at 3 tries.',
      'tags': slice,
      // Local time without 'Z': the card's 'at HH:mm' reads the same in every timezone.
      'waiting': {'nextBackstop': {'dueAt': now.toLocal().add(m * 20).toIso8601String(), 'owner': 'review@conveyor'}},
    }),
    t('b6', 'Retry payment calls on 409', 'done', 'lead@conveyor', 'impl@conveyor', h, {'closureReason': 'no-follow-on'}),
    t('b7', 'Flaky checkout test', 'failed', 'lead@conveyor', 'tests@conveyor', h * 5, {'resolution': 'tests timed out'}),
    t('b8', 'Which card for staging?', 'done', 'tests@conveyor', 'human@kernel', h * 3, {
      'closureReason': 'no-follow-on',
      'humanQuestions': [
        {'id': 'card', 'question': 'Which card for staging?', 'options': [{'id': 'sandbox', 'label': 'Use the sandbox key'}]},
      ],
      'humanAnswers': {'card': 'sandbox'},
    }),
    t('b9', 'Swap the logger', 'done', 'lead@conveyor', 'impl@conveyor', h * 6, {'closureReason': 'canceled'}),
    for (var i = 0; i < 12; i++) t('old$i', 'Older task $i', 'done', 'lead@conveyor', 'impl@conveyor', const Duration(days: 2), {'closureReason': 'no-follow-on'}),
  ]);
  addTearDown(queueAdded.clear);
  addTearDown(extraAttention.clear);
}

void _withInboxLog() {
  chatCache = _InboxLog();
  addTearDown(() => chatCache = null);
}

class _InboxLog extends ChatCache {
  _InboxLog() : super(NativeDatabase.memory());
  @override
  Future<List<String>> lastLines(String hostId, String key, int n) async => key != chatKey(seatFromFixture('r-conveyor', 'lead'))
      ? const []
      : [
          '{"type":"assistant","uuid":"a0","timestamp":"2026-11-09T10:00:00Z","message":{"id":"m0","role":"assistant","content":[{"type":"tool_use","id":"t0","name":"Bash","input":{"command":"flutter test"}}]}}',
          '{"type":"user","uuid":"u0","timestamp":"2026-11-09T10:00:01Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t0","content":"All 412 tests passed.\\n"}]}}',
          '{"type":"assistant","uuid":"a1","timestamp":"2026-11-09T10:00:02Z","message":{"id":"m1","role":"assistant","content":[{"type":"text","text":"I\'d like to run the integration suite."}]}}',
          '{"type":"assistant","uuid":"a2","timestamp":"2026-11-09T10:00:03Z","message":{"id":"m2","role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"npm run test:integration"}}]}}',
        ];
}

class _OwnMedia extends ChatCache {
  _OwnMedia() : super(NativeDatabase.memory());
  @override
  Stream<List<RigMedia>> watchChatMedia(String hostId, String key) => Stream.value([
        RigMedia('file', '$app/lib/net/retry.dart', null, appNow(), key),
        RigMedia('file', '$app/test/net/retry_test.dart', null, appNow(), key),
        RigMedia('video', '/w/shots/after.mp4', null, appNow(), key),
      ]);
}

class _OutputCache extends ChatCache {
  _OutputCache() : super(NativeDatabase.memory());
  @override
  Stream<List<RigMedia>> watchRigMedia(String hostId, String rigId, {bool artifacts = false}) {
    final at = appNow();
    RigMedia m(String kind, String ref, int min, [String who = 'r-conveyor/impl']) => RigMedia(kind, ref, null, at.subtract(Duration(minutes: min)), who);
    return Stream.value(artifacts
        ? [m('artifact', 'https://example.com/retry-dashboard', 300)]
        : [
            m('file', '$app/lib/net/retry.dart', 4),
            m('file', '$app/test/net/retry_test.dart', 9),
            m('file', '$app/docs/design/2026/retry-backoff-and-jitter-design.md', 70, 'r-conveyor/lead'),
            m('video', '/w/shots/after.mp4', 20),
            m('video', '/w/shots/before.mp4', 45, 'r-conveyor/lead'),
          ]);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  // Asset images (the runtime glyphs) never decode in fake async otherwise.
  await precacheImages(tester);
}

/// Switches the project's tab in both the light and the dark scenario.
Future<void> _tabs(WidgetTester tester, String label) async {
  final tabs = find.descendant(of: find.byType(TabStrip<int>), matching: find.text(label));
  for (var i = 0; i < tabs.evaluate().length; i++) {
    await tester.tap(tabs.at(i));
  }
}

/// Taps the first [tooltip] button in each scenario (light, then dark: the buttons come in two equal halves).
Future<void> _openMenu(WidgetTester tester, String tooltip) async {
  final n = find.byTooltip(tooltip).evaluate().length;
  for (final i in [0, n ~/ 2]) {
    await tester.tap(find.byTooltip(tooltip).at(i), warnIfMissed: false);
  }
}

/// Taps the menu button in each scenario (light, then dark).
Future<void> _openDrawer(WidgetTester tester) async {
  openDrawers(tester);
}

late HostStore _store;

void _board(
  String fileName,
  String title,
  Widget Function() screen, {
  bool root = false,
  double height = 844,

  /// A window, not a phone: light and dark stack in one column instead of sitting side by side.
  double width = 390,
  Future<void> Function(WidgetTester tester)? after,

  /// The page's size says the phone's own (a bottom sheet reads the window's size).
  bool exact = false,

  /// Runs before the screen is built (a fake cache the screen reads).
  void Function()? before,
}) {
  goldenTest(
    title,
    fileName: fileName,
    pumpBeforeTest: (tester) async {
      before?.call();
      await _settle(tester);
      if (after != null) {
        await after(tester);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100)); // the fold animation needs frames, not one jump
        }
        await precacheImages(tester); // the logos of rows the step above brought in
        await tester.pump();
      }
    },
    builder: () => GoldenTestGroup(
      columns: width > 400 ? 1 : 2,
      children: [
        GoldenTestScenario(name: 'light', child: phone(_store, screen(), root: root, height: height, width: width, exact: exact)),
        GoldenTestScenario(name: 'dark', child: phone(_store, screen(), dark: true, root: root, height: height, width: width, exact: exact)),
      ],
    ),
  );
}

void main() {
  pinFixtureClock();
  // The Plugins boards list the bundled plugins: read them here, in real time, or whether they show depends on the test order.
  setUpAll(loadCatalog);
  setUp(() async {
    needsYouAlerts.reset();
    panelShows.value = null;
    _store = await installFakes();
    pinAgoClock();
  });

  // The reply box in its states (the real PersonReplyBox in the Needs you card's frame and the Work card's detail), taken by typing into
  // each box and pressing Send, the send of each ending as its title says.
  // The Work task sheet of a row for you: the whole long message, the reply field open under it, Reassign… at the foot.
  // The task sheet of an update to you that nobody has picked up: the whole summary as the title, "Update for you", the body as Markdown.
  group('work sheet update', () {
    const full = 'Release notes: the decisions from today in one place (beta stays open, old builds removed automatically with a notice, the store), what the store needs from you, and what is left for tomorrow';
    final body = '# Release: what you decided today\n\nYou made five calls today. Here they are in one place, with what each one changes.\n\n${[
      for (final (a, b) in [('Beta stays open', 'testers keep their current build'), ('Old builds', 'removed automatically, with a notice first'), ('Store', 'the listing, in review until Friday'), ('Receipts', 'sent by email, no copy kept'), ('Support', 'one inbox, answered the same day')])
        '- **$a:** $b.'
    ].join('\n')}\n\n## What the store needs\n\n1. The new screenshots.\n2. The age rating, per country.\n\nNothing else is waiting on you.';
    // In the fake daemon before the sheet is built (a board's `before` runs after it).
    setUp(() => queueAdded.add({'qitemId': 'upd-md', 'summary': full, 'body': body, 'state': 'pending'}));
    for (final (name, w) in [('mac', 600.0), ('390', 390.0), ('320', 320.0)]) {
      _board('13_work_sheet_update_$name', '13 · Task sheet of a pending update to you ($name)', () {
        final q = QueueItem(
            id: 'upd-md',
            summary: '${full.substring(0, 120)} ...',
            body: '',
            state: 'pending',
            humanIntent: 'update',
            priority: 'routine',
            sourceSession: 'orch-lead@conveyor',
            destinationSession: 'person@external',
            created: appNow().subtract(const Duration(hours: 14)));
        return Scaffold(
            body: QueueCardDetail(
                q: q,
                byId: const {},
                yours: const {},
                actions: Row(children: [
                  OutlinedButton(onPressed: () {}, style: compactAction, child: const Text('Reassign…')),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: () {}, style: compactAction, child: const Text('Mark done…')),
                ]),
                onAnswer: () {},
                onShow: (_) {}));
      }, width: w, height: 1000, exact: true, after: (tester) async {
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      });
    }
  });

  group('work sheet', () {
    for (final (name, w, menu) in [('mac', 480.0, 0), ('320', 320.0, 0), ('menu_mac', 480.0, 1), ('menu_320', 320.0, 1), ('menu_dark_mac', 480.0, 2), ('menu_dark_320', 320.0, 2)]) {
      _board('13_work_sheet_$name', '13 · Work task sheet with the reply field open ($name)', () {
        final q = QueueItem(
            id: 'sheet1',
            summary: '6 design/copy questions from today\'s reviews (none blocks staging)',
            body: 'The reviews found 6 questions for you and design. None of them blocks today\'s work on staging; they need answers before production. I recommend:\n\n${[
              for (var i = 1; i <= 6; i++) '$i. **Question $i:** the finding in one sentence, and why it matters on this account. → What I recommend, in a few words.'
            ].join('\n')}\n\nReply e.g. "all recommended", or by number.',
            state: 'pending',
            priority: 'routine',
            sourceSession: 'lead@conveyor',
            destinationSession: 'person@external',
            created: appNow().subtract(const Duration(minutes: 55)));
        return Scaffold(
            body: ListenableBuilder(listenable: fleet.feedFor(homelab), builder: (_, __) => QueueCardDetail(
                q: q,
                byId: const {},
                yours: const {'sheet1'},
                actions: Row(children: [
                  OutlinedButton(onPressed: () {}, style: compactAction, child: const Text('Reassign…')),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: () {}, style: compactAction, child: const Text('Mark done…')),
                ]),
                onAnswer: () {},
                onShow: (_) {})));
      }, width: w, height: 900, before: () {
        resetRepliedNow();
        // The feed reads the row and the team from the fake daemon, as the app does; the sheet draws again when it lands.
        extraAttention = [
          {'id': 'queue:sheet1', 'kind': 'action', 'recipient': 'person@external', 'answer': {'verb': 'answer'}, 'asker': 'lead@conveyor', 'summary': 'x', 'revision': 'r1', 'at': _isoAgo(Duration.zero)},
        ];
        fleet.sync(_store.hosts);
      }, after: (tester) async {
        final read = fleet.feedFor(homelab).refresh(); // the feed was read by an earlier board: read it again with this row in the daemon
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await read;
        for (var i = 0; i < 2; i++) {
          // light, then dark
          await tester.drag(find.byType(ListView).at(i), const Offset(0, -2000)); // the sheet scrolled down to the field, as the Answer link does
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField).at(i), 'All recommended, but send number 3 to impl.');
          await tester.pump();
        }
        if (menu > 0) {
          // The To chip's menu open, in the light scenario (1) or the dark one (2): a menu is modal, so one at a time.
          await tester.tap(menu == 1 ? find.text('To lead').first : find.text('To lead').last);
          await tester.pumpAndSettle();
        }
        FocusManager.instance.primaryFocus?.unfocus();
      });
    }
  });

  group('reply', () {
    setUp(resetRepliedNow); // the replied state is shared by every box for a row: each board starts with none
    for (final (name, w) in [('mac', 640.0), ('390', 390.0), ('320', 320.0)]) {
      _board('11_reply_$name', '11 · Reply box states ($name)', () => const _ReplyStates(), width: w, height: 2200, after: (tester) async {
        // Each box, in the light scenario then the dark one: type, then (all but the first) press Send.
        const words = {'typed': 'Yes, ship it today.', 'sent': 'Go ahead, but tell me when it is out.', 'locked': 'Thanks, noted.', 'refused': 'Ok, will do.', 'upd': 'Thanks, noted.', 'work': 'Yes.'};
        Finder inBox(String key, Finder what) => find.descendant(of: find.byKey(ValueKey(key)), matching: what);
        for (final e in words.entries) {
          for (var i = 0; i < 2; i++) {
            await tester.enterText(inBox(e.key, find.byType(TextField)).at(i), e.value);
          }
        }
        await tester.pump();
        for (final key in ['sent', 'locked', 'refused']) {
          for (final i in [1, 0]) {
            // The dark one first: a sent box has no Send left, so the light one stays at 0.
            if (inBox(key, find.text('Send')).evaluate().length <= i) continue; // already shown as replied: a sent row is sent in both
            await tester.tap(inBox(key, find.text('Send')).at(i), warnIfMissed: false);
            await tester.pump();
            await tester.pump();
          }
        }
        FocusManager.instance.primaryFocus?.unfocus(); // no caret to blink between runs
        await tester.pump();
      });
    }
  });

  group('board', () {
    // The home screen is the Inbox; the sidebar tree is its drawer. Each board opens it.
    _board('1_projects', '1 · Menu (sidebar tree)', () => const AppShell(), root: true,
        after: (t) => _openDrawer(t));
    // conveyor unfolded: its seat rows, with the context % at the right edge (84% is red) and a running subagent
    // under lead as a compact row.
    _board('1_projects_rig_open', '1 · Menu (rig open)', () => const AppShell(),
        root: true, after: (t) async {
      fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: false);
      fleet.feedFor(homelab).subagents = {
        'sess-lead': [Subagent(sessionId: 'sess-lead', agentId: 'a1', description: 'Write the parser', type: 'general-purpose')],
      };
      await _openDrawer(t);
    });
    // A stopped agent in the sidebar (defender, the dashed ring) and an idle one, next to a working seat.
    _board('1_projects_rig_stopped', '1 · Menu (rig with a stopped agent)', () => const AppShell(), root: true, after: (t) async {
      fleet.toggleRig('r:${homelab.id}|r-adv', allShown: false);
      await _openDrawer(t);
    });
    // The same team row in the phone's menu, in its three views (the main agent is the only child when collapsed).
    for (final v in RigView.values) {
      _board('1_menu_team_${v.name}', '1 · Menu, team ${v.name}', () {
        markConveyorMain = true;
        addTearDown(() => markConveyorMain = false);
        return const AppShell();
      }, root: true, after: (t) async {
        fleet.setView('r:${homelab.id}|r-conveyor', v);
        await _openDrawer(t);
      });
    }
    _board('1a_project', '1a · Project · Overview', () => const ProjectScreen(path: app));
    _board('1a_project_agents', '1a · Project · Agents', () {
      showLoose = true; showLooseTitles = true;
      return const ProjectScreen(path: app);
    }, after: (tester) async {
      await _tabs(tester, 'Agents');
    });
    // A team's three views (collapsed: the main agent only; active: it and whoever works or needs you; all), on the phone.
    for (final v in RigView.values) {
      for (final w in [390.0, 320.0]) {
        _board('1a_team_${v.name}${w == 390 ? '' : '_320'}', '1a · Team row, ${v.name}, $w wide', () {
          showLoose = false;
          markConveyorMain = true;
          addTearDown(() => markConveyorMain = false);
          fleet.setView('r:${homelab.id}|r-conveyor', v);
          return const ProjectScreen(path: app);
        }, width: w, after: (tester) async {
          await _tabs(tester, 'Worktrees');
        });
      }
    }
    _board('1a_project_worktrees', '1a · Project · Worktrees', () {
      showLoose = true; showLooseTitles = true;
      return const ProjectScreen(path: app);
    }, after: (tester) async {
      await _tabs(tester, 'Worktrees');
    });
    _board('1a_project_specs', '1a · Project · Specs', () {
      showLoose = true; showLooseTitles = true;
      return const ProjectScreen(path: app);
    }, after: (tester) async {
      await _tabs(tester, 'Team files');
    });
    // A worktree's page: its branch, rigs and agents, with + Start rig on the Rigs label.
    _board('1a_worktree', '1a · Worktree', () {
      showWorktrees = true;
      return WorktreeScreen.load(host: homelab, project: Project(path: app), name: 'flaky-ci');
    });
    _board('1a_project_files', '1a · Project · Files', () => const ProjectFilesScreen(path: app, name: 'app'));
    // SSH can't connect: its own sentence and a Retry, not an empty folder.
    _board('1a_project_files_ssh', '1a · Project · Files (SSH down)', () {
      SshExec.debugConnect = (h) async => throw 'connection refused';
      return const ProjectFilesScreen(path: app, name: 'app');
    });
    // A 1280-wide window: headers and tab strips full width, the page body in its 880 column.
    // The Rigs home: every host, each project's rigs as cards of agent rows, then what runs outside a rig.
    _board('1c_rigs_home', '1c · Rigs home', () {
      showLoose = true; showLooseTitles = true;
      _markMain(); // conveyor's lead is the main agent: its quick card is on top
      return const RigsHome();
    });
    // The same with the agents' cached chat logs: a working one's newest tool call, a waiting and an idle one's last reply.
    _board('1c_rigs_home_said', '1c · Rigs home, last said', () {
      showLoose = true; showLooseTitles = true;
      return const RigsHome();
    }, after: (t) async {
      final feed = fleet.feedFor(homelab);
      final conveyor = feed.rigs.firstWhere((r) => r.rig.name == 'conveyor');
      Seat seat(String id) => conveyor.seats.firstWhere((s) => s.logicalId == id);
      feed.lastMessages = {
        chatKey(seat('impl')): LastMessage(text: '', fromUser: false, tool: 'Edit lib/ui/kit.dart'),
        chatKey(seat('lead')): LastMessage(text: 'I would like to push this to main.\nThe suite is green.', fromUser: false),
        chatKey(seat('tests')): LastMessage(text: 'flutter test passed · 412 ok', fromUser: false),
      };
      await t.pump(const Duration(seconds: 1));
    });
    // Rigs in worktrees: a chip on every rig card, on a row only where it differs; the agents outside a rig name their worktree.
    _board('1c_rigs_home_worktrees', '1c · Rigs home, worktrees', () {
      showLoose = true; showLooseTitles = true;
      showWorktrees = true;
      return const RigsHome();
    }, root: true, height: 1700);
    // The New sheet over the Rigs home: an agent, in a location, in one of its worktrees.
    _board('1d_new', '1d · New', () {
      SshExec.debugConnect = (_) async => SshExec.fake(fakeShell);
      addTearDown(() => SshExec.debugConnect = null);
      return const RigsHome();
    }, root: true, after: (t) async {
      // The board shows light and dark side by side: open the sheet in both.
      for (var i = 0; i < find.byTooltip('New…').evaluate().length; i++) {
        await t.tap(find.byTooltip('New…').at(i));
      }
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    });
    _board('1d_new_worktrees', '1d · New, worktrees', () {
      // The sheet opens at the first project (the person's pins come first): the one with worktrees.
      final pins = [...homelab.pinnedFolders];
      homelab.pinnedFolders = [app];
      addTearDown(() => homelab.pinnedFolders = pins);
      SshExec.debugConnect = (_) async => SshExec.fake(fakeShell);
      addTearDown(() => SshExec.debugConnect = null);
      return const RigsHome();
    }, root: true, after: (t) async {
      for (var i = 0; i < find.byTooltip('New…').evaluate().length; i++) {
        await t.tap(find.byTooltip('New…').at(i));
      }
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      for (var i = 0; i < find.byTooltip('Worktree').evaluate().length; i++) {
        await t.tap(find.byTooltip('Worktree').at(i));
      }
      await t.pump(const Duration(seconds: 1));
    });
    // New worktree…: the branch name field with the keyboard up (the sheet scrolls so the field and Start stay in view), a name with
    // a space refused in place.
    _board('1d_new_branch', '1d · New, a new worktree', () {
      // The sheet opens at the first project (the person's pins come first): the one with worktrees.
      final pins = [...homelab.pinnedFolders];
      homelab.pinnedFolders = [app];
      addTearDown(() => homelab.pinnedFolders = pins);
      SshExec.debugConnect = (_) async => SshExec.fake(fakeShell);
      addTearDown(() => SshExec.debugConnect = null);
      return const RigsHome();
    }, root: true, after: (t) async {
      for (var i = 0; i < find.byTooltip('New…').evaluate().length; i++) {
        await t.tap(find.byTooltip('New…').at(i));
      }
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      // Each theme's own menu, one after the other (opening one closes when the item is chosen).
      debugPrint('WT ${find.byTooltip('Worktree').evaluate().length} NEW ${find.byTooltip('New…').evaluate().length}');
      for (var i = 0; i < 2; i++) {
        await t.tap(find.byTooltip('Worktree').at(i));
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
        await t.tap(find.text('New worktree…').last);
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
      }
      for (final f in find.byType(TextField).evaluate().toList()) {
        await t.enterText(find.byWidget(f.widget), 'fix this');
      }
      t.view.viewInsets = const FakeViewPadding(bottom: 336);
      addTearDown(t.view.resetViewInsets);
      await t.pump(const Duration(seconds: 1));
    });
    // Settings › Plugins: the list on a phone, a plugin's own page, and the window with both side by side.
    void plugins() {
      SshExec.debugConnect = (_) async => SshExec.fake((c) async => '');
      pluginStore.seed(homelab, [
        parsePlugin('/p/artifacts', '{"id":"artifacts","name":"Artifacts","version":"99","tabs":[{"id":"t","title":"Artifacts","on":["agent"],"render":"html","run":"node artifacts.mjs"}]}'),
        parsePlugin('/p/caliber',
            '{"id":"caliber","name":"Caliber","version":"16","description":"Your repo\'s Caliber project: each PRD with its status, specs, plans and checks.",'
            '"secret":{"label":"Caliber token","help":"From the Connect tab in Caliber."},'
            '"tabs":[{"id":"t","title":"Caliber","on":["project","agent","rig"],"render":"html","run":"node caliber.mjs","act":"node caliber.mjs act"}]}'),
        parsePlugin('/p/broken', '{nope'),
      ]);
      addTearDown(() {
        SshExec.debugConnect = null;
        pluginStore.clear();
      });
    }

    /// Opens Caliber's row in each scenario (light, then dark).
    Future<void> caliber(WidgetTester t) async {
      for (var i = 0; i < find.text('Caliber').evaluate().length; i++) {
        await t.tap(find.text('Caliber').at(i), warnIfMissed: false);
      }
    }

    // The permission card's bar in a Mac window (a mouse) at the widths a narrow sidebar leaves: 264, 290 and 320 wide cards, every
    // button whole, with 'Deny & tell it instead…' and the ⋯ under them.
    _board('12_answer_bar_narrow_mac', '12 · Permission buttons, Mac window, narrow cards', () {
      return Scaffold(
        body: ListView(padding: const EdgeInsets.all(16), children: [
          for (final w in [264.0, 290.0, 320.0])
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: w,
                  child: Panel(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text('A card $w wide', style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      const Text('npm run test:integration'),
                      const SizedBox(height: 12),
                      AnswerBar(onAllow: () {}, onDeny: () {}, onAlways: () {}, alwaysScope: 'npm run test', onDenyWithNote: () {}, onAllowAuto: () {}),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      );
    }, before: () {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
    }, width: 400, height: 720);
    _board('5_plugins', '5 · Plugins', () => const PluginsScreen(), before: plugins);
    _board('5_plugins_page', '5 · Plugins · one plugin', () => const PluginsScreen(), before: plugins, after: caliber);
    _board('5_plugins_mac', '5 · Plugins · window', () => const PluginsScreen(), before: () {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      plugins();
    }, width: 1280, height: 760, after: caliber);
    // The Mac: the same sheet as a 520dp dialog (its Location menu is the app's desktop menu: new_sheet_test).
    _board('1d_new_mac', '1d · New, Mac dialog', () {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      SshExec.debugConnect = (_) async => SshExec.fake(fakeShell);
      addTearDown(() => SshExec.debugConnect = null);
      return const _LaunchOpener(newSheet: true);
    }, root: true, width: 1280, height: 760, after: (t) async {
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    });
    // The New sheet's Location typed by hand: asked on the host (spinner, ✓, no such folder, an unreachable host, not a git
    // repository: no Worktree field). Light and dark side by side, each pane's own sheet.
    void typedBoard(String id, String title, String text, {Duration wait = const Duration(milliseconds: 900), bool unreachable = false, bool keyboard = false}) {
      _board(id, title, () {
        SshExec.debugConnect = (_) async => SshExec.fake(fakeShell);
        addTearDown(() => SshExec.debugConnect = null);
        return const RigsHome();
      }, root: true, after: (t) async {
        for (var i = 0; i < find.byTooltip('New…').evaluate().length; i++) {
          await t.tap(find.byTooltip('New…').at(i));
        }
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
        for (var i = 0; i < 2; i++) {
          await t.tap(find.byTooltip('Location').at(i));
          await t.pump(const Duration(seconds: 1));
          await t.pump(const Duration(seconds: 1));
          await t.tap(find.text('Type a path…').last);
          await t.pump(const Duration(seconds: 1));
        }
        if (unreachable) SshExec.debugConnect = (_) async => throw 'connection refused';
        for (final f in find.byType(TextField).evaluate().toList()) {
          await t.enterText(find.byWidget(f.widget), text);
        }
        if (keyboard) t.view.viewInsets = const FakeViewPadding(bottom: 336);
        if (keyboard) addTearDown(t.view.resetViewInsets);
        await t.pump(wait);
        await t.pump(const Duration(milliseconds: 300));
      });
    }

    typedBoard('1d_new_path_checking', '1d · New, typed path, checking', '~/code/app', wait: const Duration(milliseconds: 100));
    typedBoard('1d_new_path_ok', '1d · New, typed path, a folder', '~/code/app');
    typedBoard('1d_new_path_missing', '1d · New, typed path, no such folder', '~/code/missing');
    typedBoard('1d_new_path_transport', '1d · New, typed path, host unreachable', '~/code/foo', unreachable: true);
    typedBoard('1d_new_path_nogit', '1d · New, typed path, not a git repository', '/srv/x');
    typedBoard('1d_new_path_keyboard', '1d · New, typed path, keyboard up', '~/code/missing', keyboard: true);
    _board('1c_rigs_home_wide', '1c · Rigs home, 1280 wide', () {
      showLoose = true; showLooseTitles = true;
      return const RigsHome();
    }, root: true, width: 1280, height: 900, before: () {
      _markMain();
    });
    // Home's read-only Reminders list: who each wakes, what it says, how often, next fire, who set it.
    for (final (name, w, h) in [('', 0.0, 0.0), ('_wide', 1280.0, 1100.0), ('_320', 320.0, 1900.0)]) {
      _board('1c_rigs_home_reminders$name', '1c · Rigs home, reminders${w == 0 ? '' : ', ${w.toInt()} wide'}', () {
        showLoose = true; showLooseTitles = true;
        return const RigsHome();
      }, root: true, width: w == 0 ? 390 : w, height: w == 0 ? 1900 : h, before: () {
        if (w > 320) _asDesktop();
        _markMain();
      }, after: (t) async {
        final feed = fleet.feedFor(homelab);
        // Next fires at fixed local times on later days (not today: that would depend on the hour the board runs), so the board
        // reads the same in every zone: last look = next fire minus the interval.
        final n = appNow().toLocal();
        DateTime next(int days, int h, int m) => DateTime(n.year, n.month, n.day + days, h, m);
        feed.reminders = [
          WatchdogJob(id: 'a', policy: 'periodic-reminder', target: 'lead@conveyor', intervalSeconds: 86400, state: 'active',
              message: 'Wake timer fired for the parked item. Resume the recorded continuation and update the row, then tell the person what is next.',
              lastEvaluated: next(1, 8, 0).subtract(const Duration(days: 1)), registeredBy: 'openrig-studio'),
          WatchdogJob(id: 'b', policy: 'periodic-reminder', target: 'impl@conveyor', intervalSeconds: 43200, state: 'active',
              message: 'Write today\'s post.', lastEvaluated: next(1, 20, 30).subtract(const Duration(hours: 12)), registeredBy: 'lead@conveyor'),
          WatchdogJob(id: 'c', policy: 'periodic-reminder', target: 'tests@conveyor', intervalSeconds: 259200, state: 'active',
              message: 'Check the nightly run.', lastEvaluated: next(1, 9, 15).subtract(const Duration(days: 3)),
              registeredBy: 'product-lead-with-a-very-long-seat-name@conveyor'),
        ];
        feed.notifyListeners();
        await t.pump(const Duration(seconds: 1));
      });
    }
    for (final plan in ['ready', 'problem']) {
      for (final (name, mac) in [('phone', false), ('mac', true)]) {
        _board('1d_start_team_${plan}_$name', '1d · Start team, launch check $plan ($name)', () {
          isDesktop = mac;
          addTearDown(() => isDesktop = false);
          OpenRigClient.factory = (h) => OpenRigClient(h,
              eventSource: ({rigId, replay, lastEventId}) => const Stream.empty(),
              httpClient: MockClient((req) async => http.Response(
                  jsonEncode(req.url.path == '/api/up'
                      ? (plan == 'ready'
                          ? {
                              'status': 'planned',
                              'stages': [
                                {'stage': 'resolve_spec', 'status': 'ok'},
                                {'stage': 'verify_runtimes', 'status': 'ok', 'detail': 'claude, codex'},
                              ],
                            }
                          : {
                              'status': 'failed',
                              'errors': ['codex is not installed on homelab'],
                              'stages': [
                                {'stage': 'resolve_spec', 'status': 'ok'},
                                {'stage': 'verify_runtimes', 'status': 'failed', 'detail': 'codex not found'},
                              ],
                            })
                      : const []),
                  200)));
          return const _LaunchOpener();
        }, root: true, width: mac ? 1280 : 390, height: mac ? 760 : 844, after: (t) async {
          await t.pump(const Duration(seconds: 1));
          await t.pump(const Duration(seconds: 1));
        });
      }
    }
    _board('5_host_editor_mac_tall', '5 · Host editor, Mac docked width, tall', () {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      return HostEditor(host: homelab);
    }, width: 430, height: 2600, after: (tester) async {
      for (final e in find.text('SSH key, ports, pinned host key').evaluate().toList()) {
        await tester.tap(find.byWidget(e.widget));
      }
      await tester.pump();
    });
    for (final (name, mac) in [('phone', false), ('mac', true)]) {
      _board('3k_project_status_$name', '3k · Project status ($name)', () {
        isDesktop = mac;
        addTearDown(() => isDesktop = false);
        queueByRig['adversarial-review'] = [
          {'qitemId': 'q9', 'state': 'pending', 'summary': 'Add the staging API key to the rig env', 'sourceSession': 'impl@adversarial-review', 'destinationSession': 'human@host', 'tsUpdated': _isoAgo(const Duration(minutes: 41))},
          {'qitemId': 'p1', 'state': 'blocked', 'blockedOn': 'fold:release', 'summary': 'Cut the 2.4 release', 'destinationSession': 'impl@adversarial-review', 'tsUpdated': _isoAgo(const Duration(minutes: 7))},
          {'qitemId': 'p2', 'state': 'done', 'summary': 'Retry payment calls on 409', 'destinationSession': 'impl@adversarial-review', 'tsUpdated': _isoAgo(const Duration(hours: 1))},
          {'qitemId': 'p3', 'state': 'done', 'summary': 'Draft the changelog', 'destinationSession': 'impl@adversarial-review', 'tsUpdated': _isoAgo(const Duration(hours: 2))},
          {'qitemId': 'a1', 'state': 'in-progress', 'summary': 'Review the retry diff', 'destinationSession': 'attacker@adversarial-review', 'tsUpdated': _isoAgo(const Duration(minutes: 20))},
          {'qitemId': 'a2', 'state': 'done', 'summary': 'Which card for staging?', 'destinationSession': 'attacker@adversarial-review', 'tsUpdated': _isoAgo(const Duration(hours: 3))},
        ];
        return const ProjectScreen(path: app, tab: 6);
      }, root: true, width: mac ? 1100 : 390, height: mac ? 1100 : 1300);
    }
    _board('15_project_wide', '15 · Project, 1280 wide', () {
      isDesktop = true; // the Mac: the body runs from the 20 gutter to the right edge
      addTearDown(() => isDesktop = false);
      return const ProjectScreen(path: app);
    }, root: true, width: 1280, height: 720);
    _board(
      '1b_spec',
      '1b · Rig spec',
      () => SpecScreen(
        file: RigSpecFile(path: '$app/rigs/release/rig.yaml', projectPath: app),
        text: releaseSpec,
        projectName: 'app',
      ),
    );
    _board(
      '1b_spec_graph',
      '1b · Rig spec › Graph',
      () => SpecScreen(
        file: RigSpecFile(path: '$app/rigs/release/rig.yaml', projectPath: app),
        text: releaseSpec,
        projectName: 'app',
        initialView: 1,
      ),
    );
    _board(
      '1c_spec_editor',
      '1c · Rig spec editor',
      () => SpecEditorScreen(
        file: RigSpecFile(path: '$app/rigs/release/rig.yaml', projectPath: app),
        text: releaseSpec,
        projectName: 'app',
      ),
    );
    _board('2a_rig_overview', '2a · Rig › Overview',
        () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', tab: 1));
    // The same overview scrolled to the end: the Rig tools action rows.
    _board('2a_rig_overview_bottom', '2a · Rig › Overview (bottom)',
        () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', tab: 1),
        after: (tester) async {
      for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable))) {
        if (list.position.axis == Axis.vertical) list.position.jumpTo(list.position.maxScrollExtent);
      }
    });
    _board('2c_rig_seats', '2c · Rig › Seats',
        () {
      _markMain();
      return RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1);
    });
    // A 1280-wide window: the rig's actions are buttons in the header bar, not tiles.
    _board('2c_rig_wide', '2c · Rig, 1280 wide', () {
      _markMain(); // before the rig is read from the fixture: its seats carry the mark
      return RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 0);
    }, root: true, width: 1280, height: 900, before: () {
      _asDesktop();
      _markMain();
    });
    // The same window on Tiles: the bar and the tab row where they are on Details, no tab selected, Details not selected.
    _board('2c_rig_tiles_wide', '2c · Rig › Tiles, 1280 wide',
        () {
      _markMain();
      return RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', open: RigTab.tiles);
    }, root: true, width: 1280, height: 900, before: () {
      _asDesktop();
      debugOpenTerminal = (h, t) async => FakeTerminal('view');
      addTearDown(() => debugOpenTerminal = null);
    });
    _board('2c_rig_graph_wide', '2c · Rig › Graph, 1280 wide',
        () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: 1280, height: 720, before: _asDesktop);
    // The graph reads its tasks when it opens (a few frames), then the 250 ms of the live refetch.
    Future<void> readGraph(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // The graph with a task on each kind of link (in flight, blocked, next hop, past, an ask for you), at a laptop and a wide window.
    void chips() {
      _asDesktop();
      Map<String, Object?> q(String id, String state, String from, String to, String summary) =>
          {'qitemId': id, 'state': state, 'priority': 'routine', 'summary': summary, 'sourceSession': '$from@conveyor', 'destinationSession': to, 'tsUpdated': _isoAgo(const Duration(minutes: 5))};
      queueAdded.addAll([
        q('qitem-ke-a1', 'in-progress', 'lead', 'impl@conveyor', 'Slice opened'),
        q('qitem-ke-b2', 'pending', 'impl', 'review@conveyor', 'Review the diff'),
        q('qitem-ke-c3', 'blocked', 'lead', 'review@conveyor', 'Waits on the designer'),
        q('qitem-ke-d4', 'done', 'review', 'tests@conveyor', 'Checked'),
        q('qitem-ke-e5', 'pending', 'tests', 'human@host', 'Pick the wording'),
      ]);
    }

    // The tasks are in the fake daemon before the screen is built (a board's `before` runs after it).
    group('graph with tasks', () {
      setUp(chips);
      _board('2c_rig_graph_chips_1280', '2c · Rig › Graph with tasks, 1280 wide',
          () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: 1280, height: 720, before: _asDesktop, after: readGraph);
      _board('2c_rig_graph_chips_1600', '2c · Rig › Graph with tasks, 1600 wide',
          () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: 1600, height: 900, before: _asDesktop, after: readGraph);
    });
    // The graph's floating panel (docs/redesign-2026-12-08/graph-panel-2026-12-17.html): a click on a seat, on the Mac at 1280.
    Future<void> clickSeat(WidgetTester tester, String name) async {
      await readGraph(tester);
      for (var i = 0; i < find.text(name).evaluate().length; i++) {
        await tester.tap(find.text(name).at(i), warnIfMissed: false); // light and dark: each has its own panel
      }
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    _board('12_graph_panel_need', '12 · Graph panel, a seat that needs you, 1280 wide',
        () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: 1280, height: 720,
        before: _asDesktop, after: (t) => clickSeat(t, 'lead'));
    // A missed scheduled call and an FYI update for the seat: neutral headings, no reply box, nothing amber.
    _board('12_graph_panel_update', '12 · Graph panel, a missed scheduled call and an FYI update, 1280 wide',
        () {
          extraAttention = [
            {'id': 'queue:qitem-watchdog-missed-5', 'kind': 'action', 'asker': 'tests@conveyor', 'summary': "A scheduled reminder for tests didn't reach it. Look at the seat: answer its prompt or start it.", 'answer': {'verb': 'answer'}, 'revision': 'r1', 'at': _isoAgo(const Duration(minutes: 9))},
            {'id': 'queue-update:fyi-tests', 'kind': 'update', 'asker': 'tests@conveyor', 'recipient': 'person@external', 'summary': 'Nightly run finished: 214 passed, 0 failed.', 'at': _isoAgo(const Duration(minutes: 4))},
          ];
          return RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1);
        }, root: true, width: 1280, height: 720, before: _asDesktop, after: (t) => clickSeat(t, 'tests'));
    // impl has an ask open to you: its panel leads with it and the same reply box as Needs you.
    _board('12_graph_panel_foryou', '12 · Graph panel, a seat with an ask for you, 1280 wide',
        () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: 1280, height: 720,
        before: () {
          _asDesktop();
          extraAttention = [
            {'id': 'queue:ask-impl', 'kind': 'action', 'recipient': 'person@external', 'answer': {'verb': 'answer'}, 'asker': 'impl@conveyor', 'summary': 'Slice 3 is in. Ship it behind the flag, or wait for review?', 'revision': 'r1', 'at': _isoAgo(Duration.zero)},
          ];
        },
        after: (t) => clickSeat(t, 'impl'));
    // A long ask in full: the summary as the title, every paragraph, the reply box under it, the panel scrolls (no 220 px box).
    const longAsk = 'The migration is ready, but it needs a decision before it runs.\n\n'
        'Option A runs it tonight: the table is locked for about four minutes, and every writer waits. Nothing is lost, and the old column stays until Friday.\n\n'
        'Option B waits for the quiet window on Sunday. The lock is the same, but nobody is writing then, and the rollback plan has been rehearsed twice.\n\n'
        'Option C splits it into three smaller steps over a week. No long lock at all, but the code carries both columns until the last step, and the review load triples.\n\n'
        'My pick is B. If you choose A, tell me who is on call tonight. If you choose C, tell me which step goes first.\n\n'
        'Evidence: the dry run on the copy took 3 min 52 s, the numbers are in the PR.';
    void longAskFor(String seat, {bool desktop = true, String body = longAsk}) {
      if (desktop) _asDesktop();
      extraAttention = [
        {'id': 'queue-update:long-$seat', 'kind': 'update', 'recipient': 'person@external', 'asker': '$seat@conveyor', 'summary': 'Run the migration tonight, Sunday, or in three steps?', 'at': _isoAgo(Duration.zero)},
      ];
      queueAdded.add({'qitemId': 'long-$seat', 'summary': 'Run the migration tonight, Sunday, or in three steps?', 'body': body});
    }

    _board('12_graph_panel_foryou_long', '12 · Graph panel, a long ask in full, 1280 wide',
        () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: 1280, height: 900,
        before: () => longAskFor('impl'), after: (t) => clickSeat(t, 'impl'));
    // dev1 runs Claude and is working: the panel opens on its chat (the setting's default).
    _board('12_graph_panel_chat', '12 · Graph panel, Chat, 1280 wide', () {
      final seats = [for (final n in nodes['r-team']!) Seat.fromJson(n)];
      return Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 60),
          child: RigGraphLive(
              rig: Rig.fromJson({'rigId': 'r-team', 'name': 'team', 'nodeCount': 6, 'runningCount': 6, 'status': 'running'}),
              seats: seats,
              topology: null,
              queue: const [],
              onOpen: (_) {}),
        ),
      );
    }, root: true, width: 1280, height: 720, before: _asDesktop, after: (t) => clickSeat(t, 'dev1'));
    _board('12_graph_panel_terminal', '12 · Graph panel, Terminal (impl runs Codex: no chat), 1280 wide',
        () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: 1280, height: 720,
        before: _asDesktop, after: (t) => clickSeat(t, 'impl'));
    // The phone: the graph, a seat tapped, the sheet under it (its Needs you card first when it asks).
    Future<void> tapSeatOnPhone(WidgetTester tester) async {
      await readGraph(tester);
      for (var i = 0; i < find.text('Graph').evaluate().length; i++) {
        await tester.tap(find.text('Graph').at(i));
      }
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < find.byType(GraphSeatCard).evaluate().length; i += find.byType(GraphSeatCard).evaluate().length ~/ 2) {
        await tester.tap(find.byType(GraphSeatCard).at(i), warnIfMissed: false);
      }
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    for (final w in [390.0, 320.0]) {
      _board('12_graph_panel_phone${w == 390 ? '' : '320'}', '12 · Graph panel on a phone, $w wide',
          () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: w, exact: true, after: tapSeatOnPhone);
    }
    // The sheet scrolled to the end of a long ask: the reply row stays pinned above the foot.
    Future<void> sheetToEnd(WidgetTester tester) async {
      await tapSeatOnPhone(tester);
      for (final s in find.descendant(of: find.byType(GraphPanelBody), matching: find.byType(SingleChildScrollView)).evaluate().toList()) {
        await tester.drag(find.byElementPredicate((e) => e == s), const Offset(0, -3000), warnIfMissed: false);
      }
      await tester.pump(const Duration(milliseconds: 300));
    }

    for (final w in [390.0, 320.0]) {
      final sfx = w == 390 ? '' : '320';
      _board('12_graph_panel_phone_long$sfx', '12 · Graph panel on a phone, a long ask in full, $w wide',
          () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: w, height: 1100, exact: true,
          before: () => longAskFor('lead', desktop: false), after: tapSeatOnPhone);
      _board('12_graph_panel_phone_long_end$sfx', '12 · Graph panel on a phone, the end of a long ask, $w wide',
          () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: w, height: 1100, exact: true,
          before: () => longAskFor('lead', desktop: false), after: sheetToEnd);
      _board('12_graph_panel_phone_short$sfx', '12 · Graph panel on a phone, a short ask, $w wide',
          () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1), root: true, width: w, height: 1100, exact: true,
          before: () => longAskFor('lead', desktop: false, body: 'Ship it behind the flag, or wait for review?'), after: tapSeatOnPhone);
    }
    // The phone's Graph tab: the real graph (fitted, no model names), and the List switch's seat cards.
    // The harness window is wider than the phone, so the page's own size says 320 (the tab strip's narrow labels read it).
    _board('2c_rig_graph_phone320', '2c · Rig › Graph on a phone, 320 wide',
        () => Builder(
            builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(size: const Size(320, 844)),
                child: RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1))),
        root: true, width: 320, after: readGraph);
    // A seat tapped in the phone's graph: the panel as a bottom sheet (the harness's window is wider than a phone, so the page says 390).
    _board('2c_rig_graph_sheet', '2c · Rig › Graph, a seat tapped, phone sheet', () => Builder(
        builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(size: const Size(390, 844)),
            child: RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1))),
        root: true, after: (tester) async {
      await readGraph(tester);
      for (var i = 0; i < find.byType(GraphSeatCard).evaluate().length; i += find.byType(GraphSeatCard).evaluate().length ~/ 2) {
        await tester.tap(find.byType(GraphSeatCard).at(i), warnIfMissed: false);
      }
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    });
    _board('2c_rig_graph_list', '2c · Rig › Graph, List view, phone', () {
      _markMain();
      return RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 1);
    }, root: true, after: (tester) async {
      await readGraph(tester);
      for (var i = 0; i < find.text('List').evaluate().length; i++) {
        await tester.tap(find.text('List').at(i));
      }
      await tester.pump(const Duration(milliseconds: 400));
    });
    // A rig still starting: the dashed STARTING… card, then its agents, one up and the rest dimmed "not ready".
    _board('2c_rig_starting', '2c · Rig starting', () {
      Seat seat(String id, String? startup) => Seat.fromJson({
            ...nodes['r-conveyor']!.firstWhere((n) => n['logicalId'] == 'impl'),
            'logicalId': id,
            'startupStatus': startup,
          });
      final seats = [seat('lead', 'ready'), seat('impl', 'pending'), seat('review', 'pending')];
      return Scaffold(
          body: SafeArea(
              child: ListView(padding: const EdgeInsets.all(20), children: [
        StartingCard(agents: seats),
        const SizedBox(height: 16),
        SeatList(seats: seats, onOpen: (_) {}, onMore: (_) {}),
      ])));
    });
    // The rig page's Stop, filled and outlined (red text and hairline), one over the other.
    _board('2c_stop_bar_variants', '2c · Stop bar, filled and outlined',
        () => Scaffold(
              body: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                KillBar([('Stop team…', Icons.stop_circle_outlined, () {})]),
                const SizedBox(height: 24),
                KillBar([('Stop team…', Icons.stop_circle_outlined, () {})]),
              ]),
            ),
        height: 360);
    _board('2c_rig_stopped', '2c · Rig › Seats (stopped: green Restore, red Delete)',
        () => RigScreen(rig: rigFromFixture('r-research'), projectName: 'loyalty', initialTab: 1));
    _board('2c_rig_seats_list', '2c · Rig › Seats (List)', () {
      _markMain(); // the lead is the team's main agent: its star shows in the list
      return RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 0);
    });
    _board('2e_rig_progress', '2e · Rig › Progress',
        () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', tab: 2));
    _board('2e_rig_messages', '2e · Rig › Progress (Messages)',
        () => RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', tab: 2), after: (tester) async {
      for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable))) {
        if (list.position.axis == Axis.vertical) list.position.jumpTo(list.position.maxScrollExtent);
      }
    });
    _board('2c_rig_seats_release', '2c · Rig › Seats (3 pods, escalation)',
        () => RigScreen(rig: releaseRig, projectName: 'app', initialTab: 1));
    // Team Details on a Mac window: cards flow in 2 columns at 1280 and 3 at 1600; Messages and Activity take the whole row.
    for (final w in [1280.0, 1600.0]) {
      _board('2e_team_details_mac_${w.toInt()}', '2e · Team Details, ${w.toInt()} wide', () => Scaffold(body: TeamDetails(
            rig: rigFromFixture('r-conveyor'),
            seats: [for (final n in nodes['r-conveyor']!) seatFromFixture('r-conveyor', '${n['logicalId']}')],
            projectName: 'app',
            onDeleted: () {},
          )), width: w, height: 1100, before: _asDesktop);
    }
    // A Mac dialog with a list (560 wide).
    // The real dialog's surface (Dialog, as showDialogOrSheet builds it) on its scrim, centred in each theme's half.
    _board('14_dialog_560', '14 · Dialog 560 (list)', () => Scaffold(
        body: ColoredBox(
            color: Colors.black54,
            child: Center(
                child: Dialog(
                    clipBehavior: Clip.antiAlias,
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: kDialogWidth),
                        child: const Padding(
                            padding: EdgeInsets.only(top: 20),
                            child: OptionSheet<String?>(title: 'Choose a main agent', wrap: true, current: 'dev@t', options: [
                              (null, 'Use the team\'s default', 'lead'),
                              ('lead@t', 'lead', null),
                              ('dev@t', 'dev', null),
                            ]))))))),
        width: 1280, height: 500, before: _asDesktop);
    for (final (name, expand) in [('', false), ('_all', true)]) {
      _board('2e_team_details_activity$name', '2e · Team Details with Activity${expand ? ', Show all' : ''}', () => Scaffold(body: TeamDetails(
            rig: rigFromFixture('r-conveyor'),
            seats: [for (final n in nodes['r-conveyor']!) seatFromFixture('r-conveyor', '${n['logicalId']}')],
            projectName: 'app',
            onDeleted: () {},
          )), width: 700, height: 2300, after: (tester) async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        if (expand) {
          for (final which in [0, 1]) {
            final link = find.text('Show all 4');
            if (link.evaluate().isEmpty) break;
            await tester.ensureVisible(link.at(which == 0 ? 0 : link.evaluate().length - 1));
            await tester.tap(link.at(which == 0 ? 0 : link.evaluate().length - 1), warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 100));
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
      });
    }
    for (final (name, mac) in [('phone', false), ('mac', true)]) {
      _board('2d_rig_work_progress_$name', '2d · Rig › Work › Progress ($name)', () {
        isDesktop = mac;
        addTearDown(() => isDesktop = false);
        return WorkScreen(rig: rigFromFixture('r-conveyor'), initialTab: 2);
      }, width: mac ? 1100 : 390, height: mac ? 1100 : 1500, before: mac ? _asDesktop : null);
    }
    _board('2d_rig_work', '2d · Rig › Work', () => WorkScreen(rig: rigFromFixture('r-conveyor')));
    // An agent's Info: the current task and the queue (impl has one in progress and one waiting).
    for (final w in [390.0, 320.0]) {
      _board('2e_seat_queue_${w.toInt()}', '2e · Agent › Info, current task and queue, $w wide', () {
        _withBoardTasks();
        return Scaffold(body: ListView(padding: const EdgeInsets.only(top: 60), children: [SeatQueue(seat: seatFromFixture('r-conveyor', 'impl'))]));
      }, width: w);
    }
    // The queue board (docs/queue-board-2026-12-13.md), with the mockups' tasks: the Mac's four columns under the team bar's
    // Details | Tiles, a card's dialog, the phone on Waiting, and an empty column on the phone.
    _board('2d_rig_board_wide', '2d · Rig › Work, the board, Mac', () {
      _withBoardTasks();
      return RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', tab: 1);
    }, root: true, width: 1280, height: 800, before: _asDesktop);
    _board('2d_rig_board_card_wide', '2d · Rig › Work, a card opened, Mac', () {
      _withBoardTasks();
      return RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', tab: 1);
    }, root: true, width: 1280, height: 800, before: _asDesktop, after: (t) async {
      await t.tap(find.text('Review the retry change').first, warnIfMissed: false);
    });
    _board('2d_rig_board', '2d · Rig › Work, the board on Waiting', () {
      _withBoardTasks();
      return WorkScreen(rig: rigFromFixture('r-conveyor'));
    }, after: (t) async {
      // The board waits for the feed's first read (whose asks are yours), then opens on Waiting by itself.
      await t.runAsync(() => fleet.feedFor(homelab).refresh());
      await t.pumpAndSettle();
    });
    _board('2d_rig_board_320', '2d · Rig › Work, the board, phone 320', () {
      _withBoardTasks();
      return WorkScreen(rig: rigFromFixture('r-conveyor'));
    }, width: 320, after: (t) async {
      await t.runAsync(() => fleet.feedFor(homelab).refresh());
      await t.pumpAndSettle();
    });
    // Work as a page of its own on the Mac (title with the team, the sentence, Add a task, the pills, the switch), and the phone's Handoffs
    // view under the same chips row.
    _board('2d_work_page_mac', '2d · Work page, Mac', () {
      _withBoardTasks();
      return WorkScreen(rig: rigFromFixture('r-conveyor'));
    }, root: true, width: 1280, height: 800, before: _asDesktop, after: (t) async {
      await t.runAsync(() => fleet.feedFor(homelab).refresh());
      await t.pumpAndSettle();
    });
    // The same Work tab beside the sidebar: at 1280 the four columns share the width; at 1100 each would be under 220, so the board
    // keeps 220 a column and scrolls sideways.
    for (final w in [1280, 1100]) {
      _board('2d_work_mac_$w', '2d · Work in the team page, Mac $w', () {
        _withBoardTasks();
        AppShell.debugStartOnTeams = true;
        addTearDown(() => AppShell.debugStartOnTeams = false);
        return const AppShell();
      }, root: true, width: w.toDouble(), height: 800, before: _asDesktop, after: (t) async {
        await t.runAsync(() => fleet.feedFor(homelab).refresh());
        await t.pumpAndSettle();
        final team = find.descendant(of: find.byKey(const ValueKey('sidebar')), matching: find.text('conveyor'));
        for (var i = 0; i < team.evaluate().length; i++) {
          await t.tap(team.at(i));
        }
        await t.pumpAndSettle();
        final work = find.textContaining('Work ');
        for (var i = 0; i < work.evaluate().length; i++) {
          await t.tap(work.at(i), warnIfMissed: false);
        }
        await t.pumpAndSettle();
      });
    }
    _board('2d_work_handoffs', '2d · Work, Handoffs view', () {
      _withBoardTasks();
      return WorkScreen(rig: rigFromFixture('r-conveyor'), initialTab: 1);
    }, after: (t) async {
      await t.runAsync(() => fleet.feedFor(homelab).refresh());
      await t.pumpAndSettle();
    });
    _board('2d_rig_board_empty', '2d · Rig › Work, an empty column', () => WorkScreen(rig: rigFromFixture('r-conveyor')), after: (t) async {
      // Light and dark: each scenario's own tab.
      final done = find.widgetWithText(FilterPill, 'Done');
      for (var i = 0; i < done.evaluate().length; i++) {
        await t.tap(done.at(i), warnIfMissed: false);
      }
    });
    // The Mac: the rig's condensed bar (New, Rig details, ⋯) over the agent's row (Switch to terminal), no chips at the bottom.
    _board('3a_rig_agent_wide', '3a · Rig bar over an agent, Mac', () {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      return RigChatPager(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'));
    }, root: true, width: 1280, height: 640);
    // The main agent is the team's representative (conveyor's lead): its star in the Mac sidebar, under its own team.
    _board('10_main_agent_mac', '10 · Main agent, Mac sidebar', () => const AppShell(), root: true, width: 1280, height: 800,
        before: () {
      _asDesktop();
      _markMain();
    });
    // The Mac Home: the summary, Working now (agents mid-turn) and the projects as cards.
    _board('11_home_mac', '11 · Home, Mac', () {
      AppShell.debugStartOnTeams = true;
      addTearDown(() => AppShell.debugStartOnTeams = false);
      return const AppShell();
    }, root: true, width: 1280, height: 1100, before: _asDesktop);
    // Usage: an account card each (amber from 60, red from 80), which account each computer uses, the colour rule; on a phone and in the Mac window,
    // where the sidebar's Usage card is lit.
    // Needs you in the Mac window: the sidebar beside a column of at most 720, left-aligned; the foot of the page below the cards.
    for (final w in [1280, 1100]) {
      _board('4_inbox_mac_$w', '4 · Needs you, Mac $w', () {
        AppShell.debugStartOnTeams = true;
        addTearDown(() => AppShell.debugStartOnTeams = false);
        return const AppShell();
      }, root: true, width: w.toDouble(), height: 1000, before: _asDesktop, after: (t) async {
        final row = find.descendant(of: find.byKey(const ValueKey('sidebar')), matching: find.text('Needs you'));
        for (var i = 0; i < row.evaluate().length; i++) {
          await t.tap(row.at(i));
        }
        await t.pump(const Duration(seconds: 1));
      });
    }
    // An FYI update is not an ask: Needs you shows it under the cards as a neutral 'Updates' section (no amber, no reply box, not in the count).
    _board('4_inbox_updates', '4 · Needs you with an FYI update, Mac 1280', () {
      AppShell.debugStartOnTeams = true;
      addTearDown(() => AppShell.debugStartOnTeams = false);
      extraAttention = [
        {'id': 'queue-update:fyi1', 'kind': 'update', 'summary': 'Build 412 finished: all checks green', 'asker': 'lead@conveyor', 'at': _isoAgo(const Duration(minutes: 5))},
        {'id': 'queue:qitem-watchdog-missed-9', 'kind': 'action', 'summary': "A scheduled reminder for review didn't reach it. Look at the seat: answer its prompt or start it.", 'asker': 'review@conveyor', 'answer': {'verb': 'answer'}, 'at': _isoAgo(const Duration(minutes: 9))},
        {'id': 'queue:qitem-human-answer-0001', 'kind': 'action', 'summary': "Someone answered an ask: Checked on qitem-x: its owner couldn't be woken (2 minutes)", 'asker': 'human@host', 'answer': {'verb': 'approve'}, 'revision': 'r1', 'at': _isoAgo(const Duration(minutes: 7))},
      ];
      return const AppShell();
    }, root: true, width: 1280, height: 1500, before: _asDesktop, after: (t) async {
      final row = find.descendant(of: find.byKey(const ValueKey('sidebar')), matching: find.text('Needs you'));
      for (var i = 0; i < row.evaluate().length; i++) {
        await t.tap(row.at(i));
      }
      await t.pump(const Duration(seconds: 1));
    });
    _board('12_usage', '12 · Usage', () => const UsageScreen(), height: 1000);
    // The phone Home, tall enough to show the Usage card at its foot.
    _board('11_home_phone_tall', '11 · Home, phone, with the Usage card', () {
      showLoose = true; showLooseTitles = true;
      return const RigsHome();
    }, height: 1500);
    // Three accounts: red (88%), amber (71%) and grey (22%), so every level shows. Seeded after the first read, which would replace them.
    _board('12_usage_levels', '12 · Usage, three levels', () => const UsageScreen(), height: 1200, width: 1100, after: (t) async {
      final now = debugClock!;
      UsageReading w(String name, int pct, Duration left) =>
          UsageReading(window: name, windowSeconds: usageWindowSeconds[name]!, usedPercent: pct, resetsAt: now.add(left), asOf: now);
      AccountReading acct(String provider, String email, int five, int week) => AccountReading(
          provider: provider, email: email, key: '$provider|$email', windows: [w('five_hour', five, const Duration(minutes: 52)), w('weekly', week, const Duration(days: 2, hours: 5))]);
      accountsNow.value = {
        homelab.id: [acct('claude', 'sam@acme.example', 88, 48), acct('codex', 'sam@example.com', 22, 9)],
        macbook.id: [acct('claude', 'sam@example.com', 71, 34)],
      };
      await t.pump(const Duration(milliseconds: 100));
    });
    _board('12_usage_mac', '12 · Usage, Mac', () {
      AppShell.debugStartOnTeams = true;
      addTearDown(() => AppShell.debugStartOnTeams = false);
      return const AppShell();
    }, root: true, width: 1280, height: 900, before: _asDesktop, after: (t) async {
      for (var i = 0; i < 20 && find.text('Usage').evaluate().isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      // Light and dark are two windows in one tree: each opens its own.
      for (var i = 0; i < find.text('Usage').evaluate().length; i++) {
        await t.tap(find.text('Usage').at(i));
      }
      await t.pump(const Duration(seconds: 1));
    });
    // A Mac window whose Home is under 900 wide: the phone's column beside the sidebar, left-aligned, capped at 720.
    _board('11_home_mac_1000', '11 · Home, Mac 1000 wide', () {
      AppShell.debugStartOnTeams = true;
      addTearDown(() => AppShell.debugStartOnTeams = false);
      return const AppShell();
    }, root: true, width: 1000, height: 1000, before: _asDesktop);
    _board('11_home_mac_1100', '11 · Home, Mac 1100 wide', () {
      AppShell.debugStartOnTeams = true;
      addTearDown(() => AppShell.debugStartOnTeams = false);
      return const AppShell();
    }, root: true, width: 1100, height: 1000, before: _asDesktop);
    // Project shells by what they run: node and vim in blue (running), the one at its prompt grey.
    _board('10_shells_mac', '10 · Shells by process, Mac sidebar', () {
      showShellRows = true;
      fleet.reset();
      AppScope.resetClients();
      return const AppShell();
    }, root: true, width: 1280, height: 800, before: _asDesktop);
    // The sidebar as the canvas draws it: a team with an agent that needs you, the main agent's word, running shells, the pointer on a row (its ⋯).
    _board('10_sidebar_hover_mac', '10 · Sidebar, pointer on a row, Mac', () {
      showShellRows = true;
      _markMain();
      fleet.reset();
      AppScope.resetClients();
      return const AppShell();
    }, root: true, width: 1280, height: 800, before: _asDesktop, after: (t) async {
      final g = await t.createGesture(kind: PointerDeviceKind.mouse);
      await g.addPointer(location: Offset.zero);
      addTearDown(g.removePointer);
      await g.moveTo(t.getCenter(find.text('impl').first));
      await t.pump(const Duration(milliseconds: 200));
    });
    // The Mac sidebar's team row in its three views: the 36 px button left of the team icon.
    for (final v in RigView.values) {
      _board('10_sidebar_team_${v.name}_mac', '10 · Sidebar, team ${v.name}, Mac', () {
        _markMain();
        fleet.reset();
        AppScope.resetClients();
        return const AppShell();
      }, root: true, width: 1280, height: 800, before: _asDesktop, after: (t) async {
        fleet.setView('r:${homelab.id}|r-conveyor', v);
        await t.pump(const Duration(milliseconds: 400));
      });
    }
    _board('3a_seat_chat', '3a · Seat chat',
        () => ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true));
    // A Mac window: the chat fills the area, and the permission card's buttons keep their size (Deny and Always at the left,
    // Allow once at the right edge).
    _board('3f_chat_wide_permission', '3 · Chat, 1280 wide · permission', () {
      showLoose = true; showLooseTitles = true;
      return ChatScreen(rigName: 'no team', seat: scratchAgent().toSeat(), loose: scratchAgent(), rigs: rigsWithSeatsFromFixture(), asChat: true);
    }, width: 1280, height: 720);
    // An agent card with a long name and its model: the name keeps its room, the model gives way whole (320), and shows when it fits (390).
    for (final w in [390.0, 320.0]) {
      _board('3h_agent_row_long_name${w == 390 ? '' : '_320'}', '3 · Agent row, long name and model, $w wide', () {
        final main = Seat(rigId: 'r', logicalId: 'x', runtime: 'claude-code')..isMain = true;
        return Scaffold(
          body: SafeArea(
            child: BorderedList(children: [
              AgentRow(name: 'product-lead-reviewer', status: Status.working, runtime: 'claude-code', extra: 'Opus · feat-x', task: 'Reviewing the diff', mainMark: MainMarkOfSeat(main)),
              const AgentRow(name: 'product-lead-reviewer', status: Status.idle, runtime: 'claude-code', extra: 'Opus 5.5 · high', task: 'Idle'),
              AgentRow(name: 'lead', status: Status.working, runtime: 'claude-code', extra: 'Opus 5.5 · high', task: 'Working', mainMark: MainMarkOfSeat(main)),
            ]),
          ),
        );
      }, width: w);
    }
    // A loose agent in the Mac sidebar: its chat title as the name, the tmux session in the model's slot.
    _board('10_sidebar_loose_mac', '10 · Sidebar, agent outside a rig, Mac', () {
      showLoose = true; showLooseTitles = true;
      _markMain();
      return const AppShell();
    }, root: true, width: 1280, height: 800, before: _asDesktop);
    // A loose agent's chat: the title, and the session first in the subtitle; a long title gives way with an ellipsis.
    for (final w in [390.0, 320.0]) {
      _board('3g_chat_loose_title${w == 390 ? '' : '_320'}', '3 · Chat · agent outside a rig, long title, $w wide', () {
        showLoose = true; showLooseTitles = true;
        final a = scratchAgent()..title = 'Investigate why the nightly retry job times out after the queue sweep';
        // The frame's MediaQuery keeps its 390 width: say the real one, as the 320 overview board does.
        return Builder(
            builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(size: Size(w, 844)),
                child: ChatScreen(rigName: 'no team', seat: a.toSeat(), loose: a, rigs: rigsWithSeatsFromFixture(), asChat: true)));
      }, width: w);
    }
    // Messages other seats sent with rig send: blue lines like tool calls, one folded and one opened, between the person's own bubbles.
    for (final mac in [false, true]) {
      _board('3k_chat_seat_message${mac ? '_mac' : ''}', '3 · Chat · message from a seat${mac ? ', Mac' : ''}', () {
        const handoff = 'From: dev-build@acme\nTo: lead@acme\nSent: 12-28 13:50Z\n---\nQueue handoff: qitem-1 - check your queue. Summary: Review the login page\n---\n↩ Reply: rig send dev-build@acme "..."';
        const env = 'From: dev-build@acme\nTo: lead@acme\nSent: 12-28 13:52Z · gen 1a2b\n---\nThe tests pass. Two files changed, the plan is in the notes.\n---\n↩ Reply: rig send dev-build@acme "..."';
        return const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              UserBubble('Please run the tests'),
              UserBubble(handoff),
              UserBubble(env),
              UserBubble('From: dev-build@acme\nTo: lead@acme\nSent: 12-28 13:52Z\n---\nA partial one stays a bubble'),
            ]),
          ),
        );
      }, width: mac ? 700 : 390, height: mac ? 420 : 520, before: mac ? _asDesktop : null, after: (tester) async {
        final lines = find.textContaining('Message from dev-build', findRichText: true);
        for (var i = 0; i < lines.evaluate().length; i++) {
          await tester.tap(lines.at(i));
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
      });
    }
    // Messages on their way: just sent, sent but not read yet, and one that could not be sent.
    for (final mac in [false, true]) {
      _board('3l_chat_unsent${mac ? '_mac' : ''}', '3 · Chat · messages not read or not sent yet${mac ? ', Mac' : ''}', () => Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const UserBubble('Please run the tests'),
            Unread('Then update the notes', who: 'lead', onHide: () {}),
            const UserBubble('And open the page when you are done', pending: true),
            Unsent(OutMessage('Is it ready?', failed: true)..error = 'No route to the computer', onRetry: () {}, onDelete: () {}),
          ]),
        ),
      ), width: mac ? 700 : 390, height: mac ? 340 : 440, before: mac ? _asDesktop : null);
    }
    // The ⋯ menu as one action sheet: a loose agent's chat menu (terminal, details, red Kill agent) ...
    _board('3e_chat_menu_loose', '3 · Chat menu · agent outside a rig', () {
      showLoose = true; showLooseTitles = true;
      return ChatScreen(rigName: 'no team', seat: scratchAgent().toSeat(), loose: scratchAgent(), rigs: rigsWithSeatsFromFixture(), asChat: true);
    }, after: (tester) => _openMenu(tester, 'Menu'));
    // ... and ProjectScreen's rig menu (rows with subtitles, red Stop… / Delete…).
    _board('1b_rig_menu', '1a · Project · rig menu', () => const ProjectScreen(path: app), after: (tester) async {
      await _tabs(tester, 'Agents');
      await tester.pump(const Duration(milliseconds: 300));
      final names = find.text('conveyor');
      final n = names.evaluate().length;
      // Both places first: the light half's sheet adds another 'conveyor' to the finder.
      for (final at in [for (final i in [0, n ~/ 2]) tester.getCenter(names.at(i))]) {
        await tester.longPressAt(at);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    });
    _board('3b_seat_terminal', '3b · Seat terminal',
        () => TerminalScreen(target: SeatTarget('conveyor', seatFromFixture('r-conveyor', 'lead'))));
    // The seat sheet's page: its sections are hairline cards of rows.
    _board('3c_seat_details', '3c · Seat details',
        () => SeatDetailsScreen(
            details: AgentDetails(seat: seatFromFixture('r-conveyor', 'lead'), jobs: const []),
            rigName: 'conveyor',
            onJobs: () {}));
    // The team's Output tab with a shell running and one waiting (the feed's jobs by session).
    Widget output() {
      chatCache = _OutputCache();
      SshExec.debugConnect = (_) async => SshExec.fake((c) async => c.startsWith('readable ') ? [for (var i = 0; i < 5; i++) i].join('\n') : fakeShell(c));
      addTearDown(() => SshExec.debugConnect = null);
      addTearDown(() => chatCache = null);
      final seats = [seatFromFixture('r-conveyor', 'lead'), seatFromFixture('r-conveyor', 'impl')];
      String job(int pid, String stat, String cpu, String cmd) =>
          "J\t$pid\t$stat\t12:00\t$cpu\t0\t/bin/zsh -c source /h/.claude/shell-snapshots/s.sh && eval '$cmd' < /dev/null\n";
      fleet.feedFor(homelab).jobs = {
        seats[1].sessionName!: AgentJob.parse(job(11, 'S', '4.0', 'flutter test --no-pub') + job(12, 'S', '0.0', 'tail -f log/dev.log')),
      };
      return Scaffold(body: OutputTab(rigId: 'r-conveyor', seats: seats));
    }

    _board('3i_output_tab', '3i · Team Output tab', output, root: true);
    _board('3j_output_tab_mac', '3j · Team Output tab, Mac', output, root: true, width: 1000, height: 700, before: _asDesktop);
    // The Details card with data: a model, its mode, the account, two answered questions (the Mac dock's tab and the phone's sheet).
    Seat withData() => Seat.fromJson({
          ...nodes['r-conveyor']!.firstWhere((n) => n['logicalId'] == 'lead'),
          'model': 'claude-opus-5-5',
          'effort': 'high',
          'permissionMode': 'acceptEdits',
        });
    Future<void> answered(WidgetTester tester) async {
      final seat = withData();
      final asks = SeatAsks.of(homelab, seat.sessionName!);
      final q = CoreQuestion('q1', 'Which card for staging?', [(id: 'o1', label: 'The sandbox key', recommended: true), (id: 'o2', label: 'The real key', recommended: false)]);
      final r = CoreQuestion('q2', 'Retry on 409 or skip?', [(id: 'o1', label: 'Retry', recommended: true), (id: 'o2', label: 'Skip', recommended: false)]);
      AgentAsk ask(String id, CoreQuestion c, int hours) => AgentAsk(
          id: id, state: 'done', summary: c.text, body: '', asker: 'lead@conveyor', askedOf: 'person@external',
          askedAt: appNow().subtract(Duration(hours: hours)), updatedAt: appNow(), questions: [c], answers: {c.id: 'o1'});
      asks
        ..total = 2
        ..closed = [ask('a1', q, 3), ask('a2', r, 20)]
        ..closedTotal = 2
        ..error = null;
      // ignore: invalid_use_of_protected_member
      asks.notifyListeners();
      await tester.pump();
    }

    _board('3g_details_data_mac', '3g · Details with data, Mac',
        () {
          chatCache = _OwnMedia();
          addTearDown(() => chatCache = null);
          return Scaffold(body: Row(children: [const Spacer(), AgentPanelDock(seat: withData())]));
        },
        root: true, width: 1000, height: 1100, before: _asDesktop, after: answered);
    _board('3h_details_data_phone', '3h · Details with data, phone',
        () => SeatDetailsScreen(details: AgentDetails(seat: withData(), jobs: const []), rigName: 'conveyor', onJobs: () {}),
        after: answered);
    // The chat's question card: options edge to edge in the accent card, with Other.
    _board(
        '3d_question_card',
        '3d · Chat · questions',
        () => Scaffold(
              body: Padding(
                padding: const EdgeInsets.fromLTRB(16, 60, 16, 16),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: QuestionCard(
                    seatName: 'review',
                    onSend: (_, __) {},
                    onDecline: () {},
                    questions: const [
                      AskQuestion('Which branch should the fix land on?', 'Branch', false, [
                        ('main', 'Ships with the next release'),
                        ('release/2.4', 'Backport only'),
                      ]),
                      AskQuestion(
                          'What should it run?', 'Checks', true, [('Unit tests', null), ('Integration suite', null)]),
                    ],
                  ),
                ),
              ),
            ));
    _board('4_inbox', '4 · Inbox', () => const AppShell(), root: true, before: _withInboxLog);
    // The same rows on a phone: every card's footer has Dismiss left of Open agent.
    _board('4_inbox_updates_390', '4 · Needs you with an update, a missed call and a notice, phone 390', () {
      extraAttention = [
        {'id': 'queue-update:fyi1', 'kind': 'update', 'summary': 'Build 412 finished: all checks green', 'asker': 'lead@conveyor', 'at': _isoAgo(const Duration(minutes: 5))},
        {'id': 'queue:qitem-watchdog-missed-9', 'kind': 'action', 'summary': "A scheduled reminder for review didn't reach it. Look at the seat: answer its prompt or start it.", 'asker': 'review@conveyor', 'answer': {'verb': 'answer'}, 'at': _isoAgo(const Duration(minutes: 9))},
        {'id': 'queue:qitem-human-answer-0001', 'kind': 'action', 'summary': "Someone answered an ask: Checked on qitem-x: its owner couldn't be woken (2 minutes)", 'asker': 'human@host', 'answer': {'verb': 'approve'}, 'revision': 'r1', 'at': _isoAgo(const Duration(minutes: 7))},
        {'id': 'queue:qitem-ask-1', 'kind': 'action', 'summary': 'Which key should the staging run use?', 'asker': 'lead@conveyor', 'answer': {'verb': 'answer'}, 'revision': 'r2', 'at': _isoAgo(const Duration(minutes: 3))},
      ];
      return const AppShell();
    }, root: true, height: 2000, before: _withInboxLog);
    _board('4_inbox_tall', '4 · Inbox, tall (the foot: offline note, Task changes)', () => const AppShell(), root: true, height: 1500, before: _withInboxLog);
    // On a wide window the items are a one-line list on the left and the selected one is open on the right.
    _board('4_inbox_wide', '4 · Inbox, 1280 wide', () => const RecentScreen(visible: false), root: true, width: 1280, height: 720,
        before: _withInboxLog);
    // The Inbox below the Needs you cards: the agents at work.
    _board('4b_inbox_working', '4 · Inbox · working', () => const AppShell(), root: true,
        after: (tester) async {
      final lists = find.byType(Scrollable);
      for (var i = 0; i < lists.evaluate().length; i++) {
        await tester.drag(lists.at(i), const Offset(0, -120));
      }
    });
    // One seat's questions, as the Inbox card shows them: radio rows, then the Other field.
    _board(
        '4c_question_carousel',
        '4 · Inbox · questions',
        () => Scaffold(
              body: Padding(
                padding: const EdgeInsets.fromLTRB(16, 60, 16, 16),
                child: QuestionCarousel(
                  seatName: 'review',
                  onSend: (_, __) {},
                  onDecline: () {},
                  questions: const [
                    AskQuestion('Which branch should the fix land on?', 'Branch', false, [
                      ('main', 'Ships with the next release'),
                      ('release/2.4', 'Backport only'),
                      ('A new branch', null),
                    ]),
                    AskQuestion('What should it run?', 'Checks', true, [
                      ('Unit tests', null),
                      ('Integration suite', 'About four minutes'),
                    ]),
                  ],
                ),
              ),
            ));
    _board('7_projects_loose', '7 · Menu · agents outside a rig', () {
      showLoose = true; showLooseTitles = true;
      _markMain();
      return const AppShell();
    }, root: true, after: _openDrawer);
    // The sidebar's bars: rigs of one, two and six seats, a long name, and a rig with every seat idle (one row).
    _board('1b_menu_bars', '1b · Menu · bars', () {
      showBarRigs = true;
      return const AppShell();
    }, root: true, after: _openDrawer);
    // The same, tall enough for every rig; then with a seat on show (its rig and project marked), a rig on show, and
    // with a mouse (20dp bars, 36dp rows).
    Widget bars() {
      showBarRigs = true;
      return const AppShell();
    }
    // The six-seat rig with every seat listed (it shows only its working ones until unfolded).
    void unfoldSix() => fleet.toggleRig('r:${homelab.id}|r-six-seat-pipeline', allShown: false);
    _board('1b_menu_bars_tall', '1b · Menu · bars, tall', bars, root: true, height: 1500, after: (t) async {
      unfoldSix();
      await _openDrawer(t);
    });
    _board('1b_menu_bars_seat', '1b · Menu · bars, a seat on show', bars, root: true, height: 1500, after: (t) async {
      unfoldSix();
      panelShows.value = 'seat:r-six-seat-pipeline/planner';
      await _openDrawer(t);
    });
    _board('1b_menu_bars_rig', '1b · Menu · bars, a rig on show', bars, root: true, height: 1500, after: (t) async {
      unfoldSix();
      panelShows.value = 'rig:r-duo';
      await _openDrawer(t);
    });
    _board('1b_menu_bars_mouse', '1b · Menu · bars, mouse', bars, root: true, height: 1200, after: (t) async {
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      addTearDown(mouse.removePointer);
      unfoldSix();
      fleet.feedFor(homelab).subagents = {
        'sess-planner': [Subagent(sessionId: 'sess-planner', agentId: 'a1', description: 'Write the parser', type: 'general-purpose')],
      };
      await _openDrawer(t);
    });
    // A worktree's agents outside a rig: scratch waits on a permission, so its row carries the accent pill.
    _board('7d_worktree_loose', '7 · Worktree · agents outside a rig', () {
      showLoose = true; showLooseTitles = true;
      return WorktreeScreen.load(host: homelab, project: Project(path: app), name: null);
    });
    _board('7a_loose_agent', '7a · Agent outside a rig', () {
      showLoose = true; showLooseTitles = true;
      return LooseAgentScreen(agent: scratchAgent(), rigs: rigsWithSeatsFromFixture());
    });
    _board('6b_in_app_banner', '6b · In-app banner', () {
      // The banner for lead, over the Projects tab, as PocketRigApp shows it.
      needsYouAlerts.show(SeatAlert(
        host: homelab,
        rig: rigFromFixture('r-conveyor'),
        seat: seatFromFixture('r-conveyor', 'lead'),
        project: 'app',
      ));
      return const Stack(children: [
        AppShell(),
        Positioned(left: 10, right: 10, top: 53, child: NeedsYouBanner()),
      ]);
    }, root: true);
    _board('5_settings', '5 · Settings', () => const HostsScreen(), root: true);
    // The Computer page's Overview: a day of readings every 5 minutes (a rising CPU, a gap of 40 minutes), then the live numbers; the
    // sampler is a fake that does not answer, so nothing reads a real host.
    ComputerPage overview(Host h, {bool stale = false}) {
      final at = appNow();
      UsageReading w(String name, int pct, Duration left) =>
          UsageReading(window: name, windowSeconds: usageWindowSeconds[name]!, usedPercent: pct, resetsAt: at.add(left), asOf: at);
      // After this build: the value notifies the sidebar-style listeners, which cannot be marked dirty mid-build.
      Future.microtask(() => accountsNow.value = {
        h.id: [
          AccountReading(provider: 'claude', email: 'sam@example.com', key: 'claude|sam@example.com', windows: [w('five_hour', 71, const Duration(hours: 2)), w('weekly', 34, const Duration(days: 3))])
        ],
      });
      final now = appNow().toUtc();
      final newest = stale ? now.subtract(const Duration(hours: 3)) : now;
      hostStats.clear(h);
      for (var i = 288; i >= 0; i--) {
        if (i < 40 && i > 32) continue; // the app was closed
        final t = newest.subtract(Duration(minutes: 5 * i));
        final phase = (288 - i) / 288;
        hostStats.putForTest(
            h,
            HostSample(
                at: t,
                memUsed: ((8 + 4 * phase) * (1 << 30)).round(),
                memTotal: 16 * (1 << 30),
                diskUsed: 310 * (1 << 30),
                diskTotal: 460 * (1 << 30),
                cpu: 12 + 30 * (0.5 + 0.5 * (i % 24 / 24)),
                load: 1.2 + 2 * phase,
                cores: 8));
      }
      return ComputerPage(host: h, sampler: HostSampler(hostStats, () => const [], read: (_) async => throw StateError('no host in a board')));
    }
    _board('5_computer', '5 · Computer › Overview', () => overview(homelab), root: true);
    _board('5_computer_320', '5 · Computer › Overview · 320',
        () => Builder(builder: (context) => MediaQuery(data: MediaQuery.of(context).copyWith(size: const Size(320, 844)), child: overview(homelab))), root: true, width: 320);
    _board('5_computer_wide', '5 · Computer › Overview · 1280', () => overview(homelab), root: true, width: 1280, height: 720);
    _board('5_computer_offline', '5 · Computer › Overview · not answering', () => overview(homelab, stale: true), root: true);
    _board('5_computer_settings', '5 · Computer › Settings', () => ComputerPage(host: homelab, tab: ComputerTab.settings), root: true);
    _board('5_host_editor_tall', '5 · Host editor · tall, Advanced open', () => HostEditor(host: homelab), height: 2600, after: (tester) async {
      for (final e in find.text('SSH key, ports, pinned host key').evaluate().toList()) {
        await tester.tap(find.byWidget(e.widget));
      }
      await tester.pump();
    });
    // Priority tags and the identity palette: Critical solid, Urgent outlined; one tile per palette colour (the name picks it).
    _board('13_tags_and_tiles', '13 · Critical and Urgent cards, project tiles', () {
      QueueCard card(String id, String priority) {
        final q = QueueItem(id: id, summary: 'Integration suite on staging', state: 'in-progress', priority: priority, destinationSession: 'impl@conveyor');
        return QueueCard(q: q, line: stateLine(q, const {}, DateTime(2026, 12, 20, 12), const {}), column: BoardColumn.inProgress, onTap: () {}, onAnswer: () {});
      }
      String named(int i) {
        for (var n = 0; n < 4000; n++) {
          final name = 'p${String.fromCharCode(97 + n % 26)}$n';
          if (name.codeUnits.fold(0, (a, c) => a + c) % hostPalette.length == i) return name;
        }
        return 'x';
      }
      return Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: card('c1', 'critical')), const SizedBox(width: 12), Expanded(child: card('u1', 'urgent'))]),
            const SizedBox(height: 16),
            Wrap(spacing: 10, runSpacing: 10, children: [for (var i = 0; i < hostPalette.length; i++) ProjectTile(named(i), size: 32)]),
          ]),
        ),
      );
    }, width: 640, height: 220, before: _asDesktop);
    // The choice of main agent for a team (the card's Change): the current pick checked, then the team's default first.
    _board('14_main_pick', '14 · Choose a main agent', () => const Scaffold(
        body: OptionSheet<String?>(
          title: 'Choose a main agent',
          wrap: true,
          current: 'dev@t',
          options: [
            (null, 'Use the team\'s default', 'lead'),
            ('lead@t', 'lead', null),
            ('dev@t', 'dev', null),
            ('qa@t', 'qa', null),
          ],
        ))
    , width: 390, height: 330);
    _board('14_main_pick_320', '14 · Choose a main agent, 320 wide', () => const Scaffold(
        body: OptionSheet<String?>(
          title: 'Choose a main agent',
          wrap: true,
          current: 'dev@t',
          options: [
            (null, 'Use the team\'s default', 'lead'),
            ('lead@t', 'lead', null),
            ('dev@t', 'dev', null),
            ('qa@t', 'qa', null),
          ],
        )), width: 320, height: 330);
    // The agent's ⋯ with 'Set as main agent' (the seat knows its computer, as a read one does).
    for (final w in [390.0, 320.0]) {
      _board('14_main_pick_menu${w == 390 ? '' : '_320'}', '14 · Agent menu · Set as main agent, ${w.toInt()} wide', () => const Scaffold(body: SizedBox.expand()), width: w, after: (tester) async {
      final seat = seatFromFixture('r-conveyor', 'impl')..hostId = homelab.id; // a read seat knows its computer
      for (final context in find.byType(Scaffold).evaluate().toList()) { // the light half and the dark half
        unawaited(showActionRows(context, seat.logicalId, seatMenuRows(context, 'conveyor', seat)));
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Set as main agent'), findsWidgets);
    });
    }
    // A project's own icon in the tile: the same rounded square as the letter, at the three sizes; greyed when nothing runs.
    _board('13_project_icons', '13 · Project icons: solid, see-through, greyed, and the letter fallback', () {
      projectIcons.clear();
      Widget row(String label, String name, {bool gone = false}) => Row(children: [
            SizedBox(width: 130, child: Text(label)),
            for (final size in [18.0, 28.0, 40.0]) ...[
              ProjectTile(name, size: size, gone: gone, host: homelab, path: '/code/$name'),
              const SizedBox(width: 16),
            ],
          ]);
      return Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            row('solid icon', 'solid'),
            const SizedBox(height: 12),
            row('see-through icon', 'glyph'),
            const SizedBox(height: 12),
            row('solid, nothing running', 'solid', gone: true),
            const SizedBox(height: 12),
            row('no icon: letter', 'zebra'),
            const SizedBox(height: 12),
            row('letter, nothing running', 'zebra', gone: true),
          ]),
        ),
      );
    }, width: 440, height: 290, before: _asDesktop, after: (tester) async {
      await tester.runAsync(() async {
        // A glyph on a transparent ground, drawn here (deterministic).
        final rec = ui.PictureRecorder();
        Canvas(rec).drawCircle(const Offset(128, 128), 70, Paint()..color = const Color(0xFFE8590C));
        final img = await rec.endRecording().toImage(256, 256);
        final glyph = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
        projectIcons.put(homelab, '/code/solid', await ProjectIcon.read(File('macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_256.png').readAsBytesSync()));
        projectIcons.put(homelab, '/code/glyph', await ProjectIcon.read(glyph));
        projectIcons.put(homelab, '/code/zebra', null); // looked up: none
      });
      await tester.pump();
    });
    // Working now with more than 8 agents: collapsed ('See all', '+ 2 more working'), then opened in place ('Show less').
    for (final (name, w) in [('1280', 1280.0), ('390', 390.0)]) {
      Widget card() => Scaffold(
          body: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                      width: w == 1280 ? 720 : double.infinity,
                      child: SingleChildScrollView(
                          child: WorkingNowCard(rows: [
                        for (var i = 0; i < 10; i++)
                          WorkingRow(title: 'agent-$i', sub: 'conveyor · EDIT lib/ui/kit.dart', age: '${i + 1}m', onTap: () {})
                      ]))))));
      _board('13_working_now_$name', '13 · Working now, collapsed, $name', card, width: w, height: w == 1280 ? 700 : 844, before: w == 1280 ? _asDesktop : null);
      _board('13_working_now_open_$name', '13 · Working now, See all, $name', card, width: w, height: w == 1280 ? 760 : 844, before: w == 1280 ? _asDesktop : null,
          after: (t) async {
        for (var i = 0; i < find.text('See all').evaluate().length; i++) {
          await t.tap(find.text('See all').at(i));
        }
        await t.pump();
      });
    }
    _board('5_host_editor', '5 · Host editor', () => HostEditor(host: homelab));
    // A host with its own colour: the last swatch holds it, selected.
    _board('5_host_editor_custom', '5 · Host editor · custom colour', () => HostEditor(host: Host.fromJson({...homelab.toJson(), 'color': 0xFF1E88E5})));
    // The picker (a bottom sheet on a phone): a colour that reads, and one too close to the ground (pulled, with its note).
    _board('5c_colour_picker', '5 · Custom colour', () => const Scaffold(body: Align(alignment: Alignment.bottomCenter, child: CustomColourPicker(initial: Color(0xFF1E88E5), hostName: 'homelab'))));
    _board('5c_colour_picker_pulled', '5 · Custom colour · lightened/darkened', () => const Scaffold(body: Align(alignment: Alignment.bottomCenter, child: CustomColourPicker(initial: Color(0xFF7A7F9A), hostName: 'homelab'))));
    // The daemon's own hosts: the doctor results come from its fake `rig` command.
    _board('5b_registry_hosts', '5 · OpenRig hosts', () {
      SshExec.debugConnect = (_) async => SshExec.fake((cmd) async {
            if (cmd.contains('list')) {
              return '[{"id":"local","transport":"ssh","target":"localhost","selected":true},'
                  '{"id":"mini","transport":"ssh","target":"mini.ts.net","user":"me"},'
                  '{"id":"gpu","transport":"http","url":"http://gpu:7433"}]\npocketrig-host-ok\n';
            }
            if (cmd.contains('doctor') && cmd.contains('gpu')) return 'FAIL bearer token missing\npocketrig-host-ok\n';
            return 'ok reachable\npocketrig-host-ok\n';
          });
      addTearDown(() => SshExec.debugConnect = null);
      return RegistryHostsScreen(host: homelab);
    });
    // Every status mark, as the rows draw it: the circle, the tally's small one, and the rig and agent badges.
    _board('8_status_marks', '8 · Status marks', () => const _StatusMarks());
    // The one check row in its three layouts, every state: Health tiles, launch checks, checklists.
    _board('8b_check_rows', '8 · Check rows', () => const _CheckRows());
  });

  // News: Home's short section, the list by day (the post beside it on the Mac), a post's own page on the phone, and the states.
  // macbook is the fixture's offline computer.
  group('news', () {
    setUp(addNewsPosts);
    _board('news_home_phone', 'News on Home, phone', () => const RigsHome(), root: true, height: 1200);
    _board('news_home_mac', 'News on Home, Mac', () {
      AppShell.debugStartOnTeams = true;
      addTearDown(() => AppShell.debugStartOnTeams = false);
      return const AppShell();
    }, root: true, width: 1280, height: 1100, before: _asDesktop);
    _board('news_list_mac', 'News, Mac', () => const NewsScreen(), root: true, width: 1080, height: 800, before: _asDesktop);
    for (final w in [390, 320]) {
      _board('news_list_$w', 'News, phone $w', () => const NewsScreen(), root: true, width: w.toDouble());
    }
    _board('news_post_phone', 'A News post, phone', () => const NewsScreen(), height: 1000, after: (t) async {
      final row = find.textContaining('Refund endpoint');
      for (var i = row.evaluate().length - 1; i >= 0; i--) {
        await t.tap(row.at(i));
      }
      await t.pumpAndSettle();
    });
  });
  group('news states', () {
    setUp(() => pressFiles = {});
    _board('news_empty', 'News with no recent posts and a computer offline', () => const NewsScreen(), height: 600);
  });
  group('news unsupported', () {
    setUp(() => pressUnsupported = true);
    _board('news_unsupported', 'News from a computer that can\'t show posts', () => const NewsScreen(), height: 600);
  });
}

class _CheckRows extends StatelessWidget {
  const _CheckRows();
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 16), children: [
            const SectionLabel('Health'),
            BorderedList(children: [
              const CheckRow(CheckState.ok, 'Daemon', detail: 'direct · :7433', layout: CheckLayout.tile),
              const CheckRow(CheckState.bad, 'SSH', detail: 'refused: the host key changed', layout: CheckLayout.tile),
              const CheckRow(CheckState.off, 'Host key', detail: '—', layout: CheckLayout.tile),
              CheckRow(CheckState.ok, 'Watcher & hooks', detail: 'running · hooks in place', layout: CheckLayout.tile, onTap: () {}),
            ]),
            const SizedBox(height: 18),
            const SectionLabel('Launch checks'),
            const Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                CheckRow(CheckState.ok, 'Team file is valid', layout: CheckLayout.stacked),
                CheckRow(CheckState.bad, 'Runtimes installed', detail: 'failed · codex is not installed', layout: CheckLayout.stacked),
                CheckRow(CheckState.off, 'Installs', detail: 'skipped', layout: CheckLayout.stacked),
              ]),
            ),
            const SizedBox(height: 18),
            const SectionLabel('Checklist'),
            const Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                CheckRow(CheckState.ok, 'Design the backoff', struck: true),
                CheckRow(CheckState.todo, 'Implement it in the router'),
                CheckRow(CheckState.ok, 'Unit tests', indent: 16, struck: true),
                CheckRow(CheckState.bad, 'Staging run', indent: 16),
              ]),
            ),
          ]),
        ),
      );
}

class _StatusMarks extends StatelessWidget {
  const _StatusMarks();
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final s in Status.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(children: [
                      SizedBox(width: 24, child: Center(child: StatusShape(s, size: 12))),
                      const SizedBox(width: 12),
                      StatusCount(s, 2),
                      const SizedBox(width: 20),
                      StatusIcon.rig(s),
                      const SizedBox(width: 16),
                      const StatusIcon.agent(runtime: 'claude-code'),
                      const SizedBox(width: 16),
                      Expanded(child: Text(s.label, style: const TextStyle(fontSize: 14))),
                    ]),
                  ),
              ]),
            ),
          ),
        ),
      );
}

/// The reply box's states in one column: typed (Send ready), sent, not confirmed (locked), refused, an update with Reply and Dismiss, and the
/// Work card's detail with the box and with "Reply from Needs you".
class _ReplyStates extends StatelessWidget {
  const _ReplyStates();

  AttentionItem _item(String id, {String kind = 'action'}) => AttentionItem(
      id: kind == 'update' ? 'queue-update:$id' : 'queue:$id', kind: kind, summary: 's', asker: 'lead@conveyor', answerVerb: kind == 'update' ? null : 'approve', revision: 'r1', recipient: 'me@external');

  Widget _box(String id, Future<void> Function(String, String, String?) send, {String kind = 'action'}) =>
      PersonReplyBox(key: ValueKey(id), item: _item(id, kind: kind), send: send, dismiss: kind == 'update' ? () async {} : null);

  @override
  Widget build(BuildContext context) {
    final q = QueueItem(id: 'w1', summary: 'Ship 2.4 today or wait for the fix?', state: 'pending', sourceSession: 'lead@conveyor', destinationSession: 'me@external', body: 'The release is ready. The fix for the flaky login test lands tomorrow.');
    Widget card(String title, Widget box, {String text = 'Ship 2.4 today or wait for the fix?'}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: RequestCard(title: title, age: '12m', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(text), const SizedBox(height: 10), box])));
    return ScaffoldMessenger(child: Scaffold(
      body: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        card('lead asked you something', _box('typed', (t, i, r) async => throw OpenRigException('unused'))),
        card('lead asked you something', _box('sent', (t, i, r) async {})),
        card('lead asked you something', _box('locked', (t, i, r) async => throw OpenRigException('The daemon did not answer in time.', maybeSent: true))),
        card('lead asked you something', _box('refused', (t, i, r) async => throw OpenRigException('qitem is done, not waiting on an answer (it may already be answered).', status: 409))),
        card('lead sent you an update', _box('upd', (t, i, r) async {}, kind: 'update'), text: 'Build 412 passed on every runner.'),
        SizedBox(height: 400, child: Panel(child: HandoffDetail(item: q, padding: const EdgeInsets.all(16), actions: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.only(bottom: 8), child: _box('work', (t, i, r) async {})),
          Wrap(spacing: 8, children: [OutlinedButton(onPressed: () {}, style: compactAction, child: const Text('Reassign…')), OutlinedButton(onPressed: () {}, style: compactAction, child: const Text('Mark done…'))]),
        ])))),
        const SizedBox(height: 12),
        SizedBox(height: 260, child: Panel(child: HandoffDetail(item: q, padding: const EdgeInsets.all(16), actions: Text('Reply from Needs you', style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor))))),
      ])),
    ));
  }
}

/// Opens the Start team sheet over a page, once, after its first frame.
class _LaunchOpener extends StatefulWidget {
  const _LaunchOpener({this.newSheet = false});
  final bool newSheet;
  @override
  State<_LaunchOpener> createState() => _LaunchOpenerState();
}

class _LaunchOpenerState extends State<_LaunchOpener> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.newSheet) {
        showNew(context);
        return;
      }
      // The board's AppScope sits below its MaterialApp, so a Mac dialog (on the root navigator) is outside it: the app has it above.
      final store = AppScope.of(context);
      showDialogOrSheet<void>(context,
          child: Builder(
              builder: (_) => AppScope(
                  store: store,
                  child: LaunchSheet(
                      file: RigSpecFile(path: '$app/rigs/release/rig.yaml', projectPath: app),
                      spec: RigSpecSummary.parse(releaseSpec),
                      projectName: 'app'))),
          dialogTop: 20);
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.expand());
}

String _isoAgo(Duration d) => (debugClock ?? DateTime.now()).toUtc().subtract(d).toIso8601String();
