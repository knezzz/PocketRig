import 'package:flutter/material.dart';

import '../data/fleet.dart';
import '../main.dart' show navigatorKey;
import '../models.dart';
import 'action_rows.dart';
import 'desktop_shell.dart' show detailNavigator;
import 'restore_all.dart';
import 'computer_page.dart' show ComputerPage, ComputerTab;

/// The one ⋯ list for a host, whichever row asks. Rescan is the only manual rescan of what's running there.
/// [schedules] false on the computer's own page, where Schedules is a tab: its row would push a second page of the same computer.
ActionRows hostActionRows(Host host, [BuildContext? context, bool schedules = true]) => (
      items: [
        // Opens a page, so only from a menu that has one to open it from (not ⌘K).
        if (context != null && schedules)
          (
            Icons.schedule,
            'Schedules',
            null,
            () => detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => ComputerPage(host: host, tab: ComputerTab.schedules)))
          ),
        (
          Icons.refresh_outlined,
          'Rescan',
          'Look again for the agents running on ${host.name}',
          () => fleet.feedFor(host).refresh(scan: true).ignore()
        ),
        // One row per host that has stopped rigs, here and in ⌘K.
        if (stoppedRigs(host).length case final n when n > 0)
          (
            Icons.restore_outlined,
            'Restore all stopped teams…',
            '$n stopped on ${host.name}',
            () {
              if (navigatorKey.currentContext case final c? when c.mounted) restoreAllStopped(c, host);
            }
          ),
      ],
      danger: const [],
    );

Future<void> showHostActions(BuildContext context, Host host, {bool schedules = true}) =>
    showActionRows(context, host.name, hostActionRows(host, context, schedules));
