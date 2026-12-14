import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/fleet.dart';
import '../../data/home_order.dart';
import '../../data/host_store.dart' show isDesktop;
import '../../main.dart' show AppScope;
import '../../models.dart';
import '../app_icon.dart';
import '../chat_screen.dart' show seatScreen;
import '../common.dart';
import '../desktop_menu.dart' show anchorNextMenu;
import '../desktop_shell.dart' show detailNavigator;
import '../kit.dart' show DashedBorder;
import '../project_tally.dart';
import '../rigs_home.dart' show homeNow, seatTier;
import '../status_shape.dart';
import '../theme.dart';
import '../questions_tab.dart' show seatStatusOf;

/// Running teams as tiles, one column, two where there is room: the ones that need you first, then the working ones.
class TeamTiles extends StatelessWidget {
  const TeamTiles({super.key, required this.host, required this.rigs, required this.busy, required this.onOpen, required this.onMenu});
  final Host host;
  final List<RigWithSeats> rigs;

  /// The ids of the rigs an action is running on.
  final Set<String> busy;
  final void Function(RigWithSeats) onOpen, onMenu;

  @override
  Widget build(BuildContext context) {
    int tier(RigWithSeats r) {
      final t = SeatTally(host, [r], const []);
      return t.needs > 0 ? 0 : (t.working > 0 ? 1 : 2);
    }

    final ordered = [for (final (i, r) in rigs.indexed) (tier(r), i, r)]
      ..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    final tiles = [
      for (final e in ordered)
        _Tile(
            key: ValueKey('team-tile:${e.$3.rig.id}'),
            host: host,
            rig: e.$3,
            busy: busy.contains(e.$3.rig.id),
            onOpen: () => onOpen(e.$3),
            onMenu: () => onMenu(e.$3)),
    ];
    return LayoutBuilder(builder: (context, box) {
      final two = box.maxWidth >= 812;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < tiles.length; i += two ? 2 : 1)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
            child: !two
                ? tiles[i]
                : IntrinsicHeight(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(child: tiles[i]),
                      const SizedBox(width: 12),
                      Expanded(child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox()),
                    ]),
                  ),
          ),
      ]);
    });
  }
}

class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.host, required this.rig, required this.busy, required this.onOpen, required this.onMenu});
  final Host host;
  final RigWithSeats rig;
  final bool busy;
  final VoidCallback onOpen, onMenu;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final t = SeatTally(host, [rig], const []);
    final name = host.rigLabel(rig.rig.name);
    final needs = t.needs > 0;
    // The sidebar's team mark: needs you, else working, else none.
    final mark = needs ? Status.needsYou : (t.working > 0 ? Status.working : null);
    final ground = needs ? k.waitFill : k.surface;
    // The same seats as the sidebar lists, in its order.
    final now = homeNow();
    final seats = homeOrder.sorted<Seat>(rig.seats.where((s) => s.isAgent || s.state != SeatState.stopped),
        key: (s) => '${Fleet.rigKey(host, rig)}/${s.logicalId}',
        raw: seatTier,
        name: (s) => s.logicalId,
        asked: (s) => s.waitingSince ?? now);
    final nameRow = isDesktop ? 32.0 : 40.0;
    // The menu with no pointer behind it (a key, a screen reader): under the name row, or under the chip that has the focus.
    void menuHere() {
      if (busy) return;
      final box = context.findRenderObject()! as RenderBox;
      final tile = box.localToGlobal(Offset.zero) & box.size;
      final f = FocusManager.instance.primaryFocus?.rect;
      final onChip = f != null && f.height < tile.height && tile.contains(f.center);
      if (!onChip) anchorNextMenu(tile.topLeft & Size(tile.width, 8 + nameRow));
      onMenu();
    }

    return Semantics(
      container: true,
      explicitChildNodes: true,
      button: true,
      label: [name, host.name, if (needs) '${t.needs} ${t.needs == 1 ? 'needs' : 'need'} you' else if (mark != null) mark.label].join(', '),
      onTap: onOpen,
      onLongPress: busy ? null : menuHere,
      // The tile has no menu button: the keyboard's menu keys open it, from the tile or one of its chips.
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.contextMenu): menuHere,
          const SingleActivator(LogicalKeyboardKey.f10, shift: true): menuHere,
        },
        child: Material(
        color: ground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: needs ? k.waitLine : k.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          excludeFromSemantics: true,
          onTap: onOpen,
          onLongPress: busy ? null : onMenu,
          onSecondaryTap: busy ? null : onMenu,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              ExcludeSemantics(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: nameRow),
                  child: Row(children: [
                    AppIcon(AppIconKind.rig, size: isDesktop ? 18 : 20, color: rigIconColor(k, rig, host)),
                    const SizedBox(width: 8),
                    Expanded(child: RigName(name)),
                    if (busy)
                      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    else if (mark != null) ...[
                      if (needs) ...[
                        Text('${t.needs}', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.wait)),
                        const SizedBox(width: 4),
                      ],
                      StatusShape(mark, size: 14, semantics: false),
                    ],
                  ]),
                ),
              ),
              ExcludeSemantics(
                child: Text(host.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted)),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final s in seats)
                  _AgentChip(
                      seat: s,
                      onTap: () {
                        useHost(context, host);
                        detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => seatScreen(rig.rig.name, s)));
                      }),
              ]),
            ]),
          ),
        ),
      ),
      ),
    );
  }
}

/// An agent's name in its state's colour over a wash of it; a stopped one has a dashed edge, so it is not told by colour alone.
/// The state's word is the tooltip and what a screen reader hears.
class _AgentChip extends StatelessWidget {
  const _AgentChip({required this.seat, required this.onTap});
  final Seat seat;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final host = AppScope.read(context).active;
    final status = host == null ? Status.of(seat.state) : seatStatusOf(seat, fleet.feedFor(host));
    final c = status.textColor(k);
    final height = isDesktop ? 28.0 : 32.0;
    // Over the plain surface on an amber tile too, so an idle chip stays grey and is not taken for one that needs you.
    final edge = Color.alphaBlend(c.withValues(alpha: 0.45), k.surface);
    final dashed = status == Status.stopped;
    final chip = Material(
      color: Color.alphaBlend(c.withValues(alpha: 0.16), k.surface),
      shape: StadiumBorder(side: dashed ? BorderSide.none : BorderSide(color: edge)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        excludeFromSemantics: true,
        onTap: onTap,
        child: Container(
          height: height,
          padding: EdgeInsets.symmetric(horizontal: isDesktop ? 10 : 12),
          child: Center(
            widthFactor: 1,
            child: Text(seat.logicalId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: kSmall, fontWeight: FontWeight.w500, color: c)),
          ),
        ),
      ),
    );
    return Tooltip(
      message: status.label,
      // Hover only: a finger's long press stays the tile's.
      triggerMode: TooltipTriggerMode.manual,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        button: true,
        label: '${seat.logicalId}, ${status.label}',
        excludeSemantics: true,
        onTap: onTap,
        child: dashed ? CustomPaint(foregroundPainter: DashedBorder(edge, radius: height / 2, width: 1), child: chip) : chip,
      ),
    );
  }
}
