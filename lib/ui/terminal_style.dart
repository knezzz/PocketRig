import 'package:flutter/painting.dart' show Color;
import 'package:xterm/xterm.dart';

import 'theme.dart' show Tokens, fontMono;

/// xterm's own fallback families (its default list is private), kept after ours.
const _xtermFallbacks = [
  'Menlo',
  'Monaco',
  'Consolas',
  'Liberation Mono',
  'Courier New',
  'Noto Sans Mono CJK SC',
  'Noto Sans Mono CJK TC',
  'Noto Sans Mono CJK KR',
  'Noto Sans Mono CJK JP',
  'Noto Sans Mono CJK HK',
  'Noto Color Emoji',
  'Noto Sans Symbols',
  'monospace',
  'sans-serif',
];

/// The one terminal text style (the single terminal and the tiles). JetBrains Mono has no braille (U+2800-28FF: the spinners)
/// and no ⏺ U+23FA, ⏸ U+23F8 or ✨ U+2728, which fall to a system font that differs by platform (tofu on iOS; on the Mac colour
/// emoji wider than a cell and braille with every dot drawn). Our two small fonts come first, so they draw the same
/// everywhere, one cell each (the sparkles two); xterm's defaults follow for anything else.
TerminalStyle terminalStyle(double size) => TerminalStyle(
      fontSize: size,
      fontFamily: fontMono,
      fontFamilyFallback: const ['PocketRig Glyphs', 'PocketRig Emoji', ..._xtermFallbacks],
    );

final _themes = <Color, TerminalTheme>{};

/// The one terminal palette. The terminal is dark in both app themes. It is xterm's default except where that was under
/// 4.5:1 as text: the grey of dim lines, and red, blue and magenta, which take their bright values.
TerminalTheme terminalTheme(Tokens k) => _themes[k.termBg] ??= TerminalTheme(
      cursor: TerminalThemes.defaultTheme.cursor,
      selection: TerminalThemes.defaultTheme.selection,
      foreground: k.termFg,
      background: k.termBg,
      black: TerminalThemes.defaultTheme.black,
      red: TerminalThemes.defaultTheme.brightRed,
      green: TerminalThemes.defaultTheme.green,
      yellow: TerminalThemes.defaultTheme.yellow,
      blue: TerminalThemes.defaultTheme.brightBlue,
      magenta: TerminalThemes.defaultTheme.brightMagenta,
      cyan: TerminalThemes.defaultTheme.cyan,
      white: TerminalThemes.defaultTheme.white,
      brightBlack: const Color(0xFF9AA4B4),
      brightRed: TerminalThemes.defaultTheme.brightRed,
      brightGreen: TerminalThemes.defaultTheme.brightGreen,
      brightYellow: TerminalThemes.defaultTheme.brightYellow,
      brightBlue: TerminalThemes.defaultTheme.brightBlue,
      brightMagenta: TerminalThemes.defaultTheme.brightMagenta,
      brightCyan: TerminalThemes.defaultTheme.brightCyan,
      brightWhite: TerminalThemes.defaultTheme.brightWhite,
      searchHitBackground: TerminalThemes.defaultTheme.searchHitBackground,
      searchHitBackgroundCurrent: TerminalThemes.defaultTheme.searchHitBackgroundCurrent,
      searchHitForeground: TerminalThemes.defaultTheme.searchHitForeground,
    );
