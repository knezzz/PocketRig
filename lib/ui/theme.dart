import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../data/host_store.dart' show isDesktop;

/// The app's one motion curve: a strong ease-out. It starts fast, so a change answers at once, and settles gently.
const kEaseOut = Cubic(0.23, 1, 0.32, 1);

/// The width of a dialog on the Mac that has fields or a list (the palette, New, the folder browser, the colour picker); their
/// corners are square. A plain confirmation is [kDialogNarrow].
const kDialogWidth = 560.0;
const kDialogNarrow = 480.0;

/// The app's motion lengths: 200ms in, 150ms out (what leaves goes faster than what arrives), 120ms for a state flip (a tab's
/// underline, a segment's fill). All on [kEaseOut]. [motionOf] is zero when the system asks for no animation.
const kMotion = Duration(milliseconds: 200);
const kMotionOut = Duration(milliseconds: 150);
const kMotionFlip = Duration(milliseconds: 120);
Duration motionOf(BuildContext context, [Duration d = kMotion]) => MediaQuery.disableAnimationsOf(context) ? Duration.zero : d;

/// Desktop screens: the new one fades in over a short 8px slide, 200ms in, 150ms back. The phone keeps the platform's
/// own transitions (iOS swipe-back). With reduced motion it only fades.
class DesktopPageTransitions extends PageTransitionsBuilder {
  const DesktopPageTransitions();

  @override
  Duration get transitionDuration => kMotion;

  @override
  Duration get reverseTransitionDuration => kMotionOut;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final a = CurvedAnimation(parent: animation, curve: kEaseOut, reverseCurve: kEaseOut.flipped);
    final fade = FadeTransition(opacity: a, child: child);
    if (MediaQuery.disableAnimationsOf(context)) return fade;
    return LayoutBuilder(
      builder: (context, box) => SlideTransition(
        position: Tween(begin: Offset(box.maxWidth > 0 ? 8 / box.maxWidth : 0, 0), end: Offset.zero).animate(a),
        child: fade,
      ),
    );
  }
}

/// The colors of docs/redesign-2026-12-08.md section 3. Colour is spent on one thing: amber (the wait tokens) means an
/// agent is waiting for you, and nothing else is amber. Blue means you can press it.
@immutable
class Tokens extends ThemeExtension<Tokens> {
  const Tokens({
    required this.ink,
    required this.ground,
    required this.muted,
    required this.faint,
    required this.border,
    required this.divider,
    required this.fill,
    required this.headerFill,
    required this.selected,
    required this.accent,
    required this.onAccent,
    required this.wait,
    required this.waitFill,
    required this.waitLine,
    required this.waitDot,
    required this.kill,
    required this.onInk,
    required this.termBg,
    required this.termFg,
    required this.termDim,
    required this.added,
    required this.removed,
    required this.addedFill,
    required this.removedFill,
    required this.shell,
    required this.terminal,
    required this.surface,
    required this.control,
    required this.isDark,
  });

  /// Main text.
  final Color ink;

  /// Content background.
  final Color ground;

  /// Supporting text.
  final Color muted;

  /// Chevrons, dashed outlines, gone rows.
  final Color faint;

  /// Borders and dividers.
  final Color border;
  final Color divider;

  /// Sidebar, tab bar, segmented control, code boxes.
  final Color fill;
  final Color headerFill;

  /// Selected row, your chat bubble.
  final Color selected;

  /// Primary button and links.
  final Color accent;
  final Color onAccent;

  /// Needs you only: text, fill, border, dot.
  final Color wait;
  final Color waitFill;
  final Color waitLine;
  final Color waitDot;

  /// Destructive actions: red text.
  final Color kill;
  final Color onInk;

  /// Terminal and commands.
  final Color termBg;
  final Color termFg;
  final Color termDim;

  /// Working and added lines; failed, removed lines and near-full context.
  final Color added;
  final Color removed;
  final Color addedFill;
  final Color removedFill;

  /// Shells and monitors, and an agent waiting on one: the accent's blue. The word is still Working.
  final Color shell;

  /// The graph's lines to what an agent started.
  final Color terminal;

  /// Buttons, fields, cards.
  final Color surface;

  /// Buttons, fields and the selected segment, a step above cards in dark.
  final Color control;

  final bool isDark;

  static const light = Tokens(
    ink: Color(0xFF161B22),
    ground: Color(0xFFF5F6F9),
    muted: Color(0xFF4C5666),
    faint: Color(0xFF4C5666),
    border: Color(0xFFD3D9E3),
    divider: Color(0xFFD3D9E3),
    fill: Color(0xFFECEFF4),
    headerFill: Color(0xFFECEFF4),
    selected: Color(0xFFDCE6FA),
    accent: Color(0xFF1D57C9),
    onAccent: Color(0xFFFFFFFF),
    wait: Color(0xFF7A4300),
    waitFill: Color(0xFFFFF0D1),
    waitLine: Color(0xFFD9A441),
    waitDot: Color(0xFF7A4300),
    kill: Color(0xFFA8231C),
    onInk: Color(0xFFFFFFFF),
    termBg: Color(0xFF12151A),
    termFg: Color(0xFFE6E9EF),
    termDim: Color(0xFFADB6C5),
    added: Color(0xFF17693A),
    removed: Color(0xFFA8231C),
    addedFill: Color(0xFFE3F4E8),
    removedFill: Color(0xFFFBE7E5),
    shell: Color(0xFF1D57C9),
    terminal: Color(0xFF4C5666),
    surface: Color(0xFFFFFFFF),
    control: Color(0xFFEEF1F6),
    isDark: false,
  );

  static const dark = Tokens(
    ink: Color(0xFFE9ECF1),
    ground: Color(0xFF15181E),
    muted: Color(0xFFADB6C5),
    faint: Color(0xFFADB6C5),
    border: Color(0xFF3D4553),
    divider: Color(0xFF3D4553),
    fill: Color(0xFF1C2028),
    headerFill: Color(0xFF1C2028),
    selected: Color(0xFF2C3A57),
    accent: Color(0xFF8AB0FF),
    onAccent: Color(0xFF0C1424),
    wait: Color(0xFFFFC266),
    waitFill: Color(0xFF3A2D14),
    waitLine: Color(0xFF9C7024),
    waitDot: Color(0xFFFFC266),
    kill: Color(0xFFFF9188),
    onInk: Color(0xFF15181E),
    termBg: Color(0xFF0D0F13),
    termFg: Color(0xFFE6E9EF),
    termDim: Color(0xFFADB6C5),
    added: Color(0xFF6BD197),
    removed: Color(0xFFFF9188),
    addedFill: Color(0xFF173523),
    removedFill: Color(0xFF40201F),
    shell: Color(0xFF8AB0FF),
    terminal: Color(0xFFADB6C5),
    surface: Color(0xFF232833),
    control: Color(0xFF2E3543),
    isDark: true,
  );

  static Tokens of(BuildContext context) => Theme.of(context).extension<Tokens>() ?? light;

  @override
  Tokens copyWith() => this;

  @override
  Tokens lerp(ThemeExtension<Tokens>? other, double t) => t < 0.5 || other is! Tokens ? this : other;
}

/// Off in tests: a running spinner never lets pumpAndSettle finish.
bool animateStatusSpinners = true;

/// Corners: control, card, dialog.
double get kRadius => isDesktop ? 7 : 10;
const kCardRadius = 10.0;
const kDialogRadius = 14.0;
/// A panel or card that stands on its own (a group card, the details card, a permission ask).
const kPanelRadius = 14.0;

/// The muted red of a seat at its usage limit ("at usage limit · resets 2h"): not the alarm red, not working green.
Color limitColor(Tokens k) => Color.lerp(k.removed, k.muted, 0.4)!;

/// False while the window is not the focused, visible one: the looping
/// animations stop, so an idle app draws no frames.
final windowActive = ValueNotifier<bool>(true);

/// Reading text (the canvas's Inter) and code: paths, ids, commands, diffs and terminals stay in [fontMono]. Inter lacks some
/// symbols the app writes (the usage blocks, arrows): those fall back to the mono font, then the glyph fonts.
const fontText = 'Inter';
const fontMono = 'JetBrains Mono';
const fontTextFallback = [fontMono, 'PocketRig Glyphs'];

/// Type sizes, Mac and phone: text and row names, supporting text, page titles.
double get kText => isDesktop ? 12 : 14;
double get kSmall => 12;
double get kTitle => isDesktop ? 18 : 22;

/// Code, commands and diffs, on both.
const kCode = 12.0;

/// Small grey reading text (meta lines, ages, counts, percentages, PR and check words, labels): Inter at the small size.
/// Code, paths, branches and ids use [mono].
TextStyle metaText(BuildContext context, {double? size, Color? color, FontWeight weight = FontWeight.w400}) =>
    TextStyle(fontSize: size ?? kSmall, fontWeight: weight, color: color ?? Tokens.of(context).muted, height: 1.4);

/// Monospace text (paths, branches, ids), JetBrains Mono like the boards.
TextStyle mono(BuildContext context, {double size = 11, Color? color, FontWeight weight = FontWeight.w400}) =>
    TextStyle(
        fontFamily: fontMono,
        fontSize: size,
        fontWeight: weight,
        fontFeatures: _noLigatures,
        color: color ?? Tokens.of(context).muted,
        height: 1.4);

const _noLigatures = [FontFeature.disable('liga'), FontFeature.disable('calt')];

ThemeData buildTheme(Tokens k, Brightness b) {
  final scheme = ColorScheme(
    brightness: b,
    primary: k.accent,
    onPrimary: k.onAccent,
    secondary: k.ink,
    onSecondary: k.onInk,
    error: k.removed,
    onError: k.onAccent,
    surface: k.ground,
    onSurface: k.ink,
    onSurfaceVariant: k.muted,
    outline: k.border,
    outlineVariant: k.divider,
    surfaceContainerLowest: k.ground,
    surfaceContainerLow: k.headerFill,
    surfaceContainer: k.fill,
    surfaceContainerHigh: k.fill,
    surfaceContainerHighest: k.fill,
    inverseSurface: k.ink,
    onInverseSurface: k.ground,
    shadow: Colors.black,
  );
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: fontText,
    fontFamilyFallback: fontTextFallback,
    // An icon with no colour of its own takes the ink, not Material's black (or white) default.
    iconTheme: IconThemeData(color: k.ink),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.macOS: DesktopPageTransitions(),
      TargetPlatform.windows: DesktopPageTransitions(),
      TargetPlatform.linux: DesktopPageTransitions(),
    }),
  );
  // Spacing is never null: MaterialApp merges the M3 text geometry under this
  // theme, and a null would pick up its 0.5 tracking on body text.
  TextStyle s(double size, FontWeight w, {Color? color, double? height, double spacing = 0}) => TextStyle(
      fontFamily: fontText,
      fontFamilyFallback: fontTextFallback,
      fontSize: size,
      fontWeight: w,
      fontFeatures: _noLigatures,
      color: color ?? k.ink,
      height: height,
      letterSpacing: spacing);
  final text = base.textTheme.copyWith(
    displaySmall: s(kTitle, FontWeight.w600),
    headlineSmall: s(kTitle, FontWeight.w600),
    titleLarge: s(kText, FontWeight.w600),
    titleMedium: s(kText, FontWeight.w600),
    titleSmall: s(kText, FontWeight.w600),
    bodyLarge: s(kText, FontWeight.w400, height: 1.5),
    bodyMedium: s(kText, FontWeight.w400, height: 1.45),
    bodySmall: s(kSmall, FontWeight.w400, color: k.muted),
    labelLarge: s(kText, FontWeight.w600),
    labelMedium: s(kSmall, FontWeight.w400, color: k.muted),
    labelSmall: s(kSmall, FontWeight.w600, color: k.muted),
  );
  final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius));
  return base.copyWith(
    scaffoldBackgroundColor: k.ground,
    // Focus is the root's [FocusRing], not a fill: a fill was faint, and a focused chip filled its whole tile.
    focusColor: Colors.transparent,
    textTheme: text,
    extensions: [k],
    dividerTheme: DividerThemeData(color: k.divider, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: k.ground,
      foregroundColor: k.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: s(kText, FontWeight.w600),
      shape: Border(bottom: BorderSide(color: k.border)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: k.fill,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      elevation: 0,
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith(
          (st) => st.contains(WidgetState.selected) ? s(11, FontWeight.w600, color: k.accent) : s(11, FontWeight.w400, color: k.muted)),
      iconTheme: WidgetStateProperty.resolveWith(
          (st) => IconThemeData(size: 22, color: st.contains(WidgetState.selected) ? k.accent : k.muted)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        // Flutter makes buttons 8dp shorter on desktop by default; the sizes in sheetAction and compactAction are the real ones.
        visualDensity: VisualDensity.standard,
        backgroundColor: k.accent,
        foregroundColor: k.onAccent,
        // M3's disabled look (the ink at 38% on 12%) is under 2:1 in the dark theme: muted on the fill reads, and is not ink.
        disabledBackgroundColor: k.fill,
        disabledForegroundColor: k.muted,
        minimumSize: const Size(44, 44),
        shape: rounded,
        textStyle: s(kText, FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.standard,
        foregroundColor: k.ink,
        backgroundColor: k.control,
        disabledForegroundColor: k.muted,
        minimumSize: const Size(44, 44),
        side: BorderSide(color: k.border),
        shape: rounded,
        textStyle: s(kText, FontWeight.w400),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
          visualDensity: VisualDensity.standard, foregroundColor: k.accent, disabledForegroundColor: k.muted, minimumSize: const Size(44, 44), textStyle: s(kText, FontWeight.w500)),
    ),
    iconButtonTheme:
        IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: k.ink, minimumSize: const Size(44, 44))),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      errorMaxLines: 3,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      labelStyle: s(kSmall, FontWeight.w400, color: k.muted),
      floatingLabelStyle: s(kSmall, FontWeight.w400, color: k.muted),
      hintStyle: s(kText, FontWeight.w400, color: k.muted),
      filled: true,
      fillColor: k.control,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(kRadius), borderSide: BorderSide(color: k.border)),
      enabledBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(kRadius), borderSide: BorderSide(color: k.border)),
      focusedBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(kRadius), borderSide: BorderSide(color: k.accent, width: 1.5)),
    ),
    cardTheme: CardThemeData(
      color: k.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kCardRadius), side: BorderSide(color: k.border)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: k.ground,
      side: BorderSide(color: k.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
      labelStyle: s(kText, FontWeight.w500),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: k.accent,
      foregroundColor: k.onAccent,
      elevation: 0,
      highlightElevation: 0,
      extendedTextStyle: s(kText, FontWeight.w600),
      shape: rounded,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: k.surface,
      modalBarrierColor: Colors.black.withValues(alpha: k.isDark ? 0.7 : 0.4),
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: k.border,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(kDialogRadius))),
    ),
    dialogTheme: DialogThemeData(
        backgroundColor: k.surface, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kDialogRadius))),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: k.ink,
      contentTextStyle: s(kText, FontWeight.w400, color: k.onInk),
      behavior: SnackBarBehavior.floating,
      shape: rounded,
      actionTextColor: k.onInk,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    ),
    // Material paints a focused or hovered switch's knob in primaryContainer, which here is the accent: knob and track become one.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
          (st) => st.contains(WidgetState.selected) && !st.contains(WidgetState.disabled) ? k.onAccent : null),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? k.accent : null),
      checkColor: WidgetStatePropertyAll(k.onAccent),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: k.accent, linearTrackColor: k.divider),
    listTileTheme: ListTileThemeData(
      titleTextStyle: s(kText, FontWeight.w500),
      subtitleTextStyle: s(kSmall, FontWeight.w400, color: k.muted),
      iconColor: k.ink,
    ),
  );
}

/// The two button sizes beyond the theme's 44: a full-width sheet action is 48 tall, an inline or desktop action 32
/// (its tap area still pads out to 48 on touch). Pass as `style:`; the theme supplies the rest.
const sheetAction = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size.fromHeight(48)));
const compactAction = ButtonStyle(
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)), minimumSize: WidgetStatePropertyAll(Size(44, 32)), tapTargetSize: MaterialTapTargetSize.padded);
