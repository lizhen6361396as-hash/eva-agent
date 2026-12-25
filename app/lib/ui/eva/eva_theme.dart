import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';

/// Unified NERV Dual-Mode ThemeExtension for EVA Agent.
/// - Light mode = `NERV ARCHIVE` (archival gallery white `#F6F5F0` + carbon ink `#121419` + NERV vermilion `#C91E1A`)
/// - Dark mode  = `NERV COMMAND` (matte obsidian `#0B0D12` + graphite `#13161E` + NERV crimson `#E22B23` + molten amber `#F5A623`)
/// Guarantees >= 10:1 primary text contrast in both modes for long-form coding & reading.
@immutable
class EvaThemeTokens extends ThemeExtension<EvaThemeTokens> {
  const EvaThemeTokens({
    required this.character,
    required this.isDark,
    required this.displayTitle,
    required this.codeBadge,
    required this.emptyGreeting,
    required this.emptySubtitle,
    required this.canvasBg,
    required this.surface,
    required this.surfaceSoft,
    required this.glassFill,
    required this.hairline,
    required this.rimStart,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accentPrimary,
    required this.accentSecondary,
    required this.semanticDanger,
    required this.semanticSuccess,
    required this.semanticWarning,
    required this.sceneTop,
    required this.sceneMid,
    required this.sceneBottom,
    required this.sceneGlow,
    this.bubbleRadius = 16.0,
  });

  final EvaCharacter character;
  final bool isDark;
  final String displayTitle;
  final String codeBadge;
  final String emptyGreeting;
  final String emptySubtitle;
  final Color canvasBg;
  final Color surface;
  final Color surfaceSoft;
  final Color glassFill;
  final Color hairline;
  final Color rimStart;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accentPrimary;
  final Color accentSecondary;
  final Color semanticDanger;
  final Color semanticSuccess;
  final Color semanticWarning;
  final Color sceneTop;
  final Color sceneMid;
  final Color sceneBottom;
  final Color sceneGlow;
  final double bubbleRadius;

  String hiveTitle({bool standard = false}) => standard ? '多模型协作' : 'NERV 指挥部';

  LinearGradient get userBubbleGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: isDark
        ? [const Color(0xFFE22B23), const Color(0xFFB91C1C)]
        : [const Color(0xFFC91E1A), const Color(0xFFA61714)],
  );

  /// Reads the active [EvaThemeTokens] from [ThemeData.extensions], falling back
  /// cleanly to the current brightness's unified NERV dual-mode palette.
  static EvaThemeTokens of(BuildContext context) {
    final ext = Theme.of(context).extension<EvaThemeTokens>();
    if (ext != null) return ext;
    return resolve(EvaCharacter.asuka, isDark: Theme.of(context).brightness == Brightness.dark);
  }

  /// Unified 02×00 dual-pilot identity label (keeps enum compatibility cleanly).
  static String characterLabel(EvaCharacter c) => 'NERV · 02×00 双机联勤';

  static String characterShortLabel(EvaCharacter c) => '02×00';

  static Color characterSwatch(EvaCharacter c, {InstalledEvaPack? pack, bool isDark = false}) {
    final override = isDark
        ? (pack?.manifest.accentDark ?? pack?.manifest.accentLight)
        : (pack?.manifest.accentLight ?? pack?.manifest.accentDark);
    if (override != null) return override;
    return isDark ? const Color(0xFFE22B23) : const Color(0xFFC91E1A);
  }

  static EvaThemeTokens resolve(EvaCharacter character, {required bool isDark, InstalledEvaPack? pack}) {
    final base = isDark ? _nervCommandDark(character) : _nervArchiveLight(character);
    if (pack == null) return base;
    final m = pack.manifest;
    final accent = isDark ? (m.accentDark ?? m.accentLight) : (m.accentLight ?? m.accentDark);
    return base.copyWith(
      displayTitle: m.name,
      emptyGreeting: m.greeting ?? base.emptyGreeting,
      emptySubtitle: m.subtitle ?? '${base.codeBadge} · ${m.name}',
      accentPrimary: accent ?? base.accentPrimary,
      sceneGlow: accent ?? base.sceneGlow,
      rimStart: accent?.withValues(alpha: isDark ? 0.36 : 0.28) ?? base.rimStart,
      bubbleRadius: m.bubbleRadius ?? base.bubbleRadius,
    );
  }

  /// Light mode = `NERV ARCHIVE` Warm Museum Linen `#F1EEE5` & Archival Vermilion `#C61712`
  static EvaThemeTokens _nervArchiveLight(EvaCharacter character) => EvaThemeTokens(
    character: character,
    isDark: false,
    displayTitle: 'NERV // ARCHIVE',
    codeBadge: '02×00',
    emptyGreeting: '终端链路就绪，请下达指令',
    emptySubtitle: 'NERV // 02×00 · 统一作战核心与多模型协作',
    canvasBg: const Color(0xFFF4F1E9),
    surface: const Color(0xFFFFFEFA),
    surfaceSoft: const Color(0xFFEBE6DC),
    glassFill: const Color(0xFFFFFEFA).withValues(alpha: 0.96),
    hairline: const Color(0xFF17191E).withValues(alpha: 0.10),
    rimStart: const Color(0xFFCB190F).withValues(alpha: 0.24),
    textPrimary: const Color(0xFF17191E),
    textSecondary: const Color(0xFF54524C),
    textMuted: const Color(0xFF837F77),
    accentPrimary: const Color(0xFFCB190F),
    accentSecondary: const Color(0xFFD98218),
    semanticDanger: const Color(0xFFCB190F),
    semanticSuccess: const Color(0xFF15803D),
    semanticWarning: const Color(0xFFD98218),
    sceneTop: const Color(0xFFF4F1E9),
    sceneMid: const Color(0xFFF4F1E9),
    sceneBottom: const Color(0xFFF4F1E9),
    sceneGlow: const Color(0xFFD98218),
  );

  /// Dark mode = `NERV COMMAND` Pure Matte Obsidian `#090B0F`, Molten Amber & Crimson Console
  static EvaThemeTokens _nervCommandDark(EvaCharacter character) => EvaThemeTokens(
    character: character,
    isDark: true,
    displayTitle: 'NERV // COMMAND',
    codeBadge: '02×00',
    emptyGreeting: '指令终端在线，等待同步下达',
    emptySubtitle: 'NERV // 02×00 · MAGI 三联与全作战核心就绪',
    canvasBg: const Color(0xFF06080C),
    surface: const Color(0xFF0E1219),
    surfaceSoft: const Color(0xFF151B24),
    glassFill: const Color(0xFF0E1219).withValues(alpha: 0.92),
    hairline: Colors.white.withValues(alpha: 0.09),
    rimStart: const Color(0xFFFFB32B).withValues(alpha: 0.32),
    textPrimary: const Color(0xFFF3F4F6),
    textSecondary: const Color(0xFF9EA6B4),
    textMuted: const Color(0xFF6B7382),
    accentPrimary: const Color(0xFFFF2345),
    accentSecondary: const Color(0xFFFFB32B),
    semanticDanger: const Color(0xFFFF2345),
    semanticSuccess: const Color(0xFF34D399),
    semanticWarning: const Color(0xFFFFB32B),
    sceneTop: const Color(0xFF06080C),
    sceneMid: const Color(0xFF06080C),
    sceneBottom: const Color(0xFF06080C),
    sceneGlow: const Color(0xFFF5A623),
  );

  @override
  EvaThemeTokens copyWith({
    EvaCharacter? character,
    bool? isDark,
    String? displayTitle,
    String? codeBadge,
    String? emptyGreeting,
    String? emptySubtitle,
    Color? canvasBg,
    Color? surface,
    Color? surfaceSoft,
    Color? glassFill,
    Color? hairline,
    Color? rimStart,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accentPrimary,
    Color? accentSecondary,
    Color? semanticDanger,
    Color? semanticSuccess,
    Color? semanticWarning,
    Color? sceneTop,
    Color? sceneMid,
    Color? sceneBottom,
    Color? sceneGlow,
    double? bubbleRadius,
  }) => EvaThemeTokens(
    character: character ?? this.character,
    isDark: isDark ?? this.isDark,
    displayTitle: displayTitle ?? this.displayTitle,
    codeBadge: codeBadge ?? this.codeBadge,
    emptyGreeting: emptyGreeting ?? this.emptyGreeting,
    emptySubtitle: emptySubtitle ?? this.emptySubtitle,
    canvasBg: canvasBg ?? this.canvasBg,
    surface: surface ?? this.surface,
    surfaceSoft: surfaceSoft ?? this.surfaceSoft,
    glassFill: glassFill ?? this.glassFill,
    hairline: hairline ?? this.hairline,
    rimStart: rimStart ?? this.rimStart,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    textMuted: textMuted ?? this.textMuted,
    accentPrimary: accentPrimary ?? this.accentPrimary,
    accentSecondary: accentSecondary ?? this.accentSecondary,
    semanticDanger: semanticDanger ?? this.semanticDanger,
    semanticSuccess: semanticSuccess ?? this.semanticSuccess,
    semanticWarning: semanticWarning ?? this.semanticWarning,
    sceneTop: sceneTop ?? this.sceneTop,
    sceneMid: sceneMid ?? this.sceneMid,
    sceneBottom: sceneBottom ?? this.sceneBottom,
    sceneGlow: sceneGlow ?? this.sceneGlow,
    bubbleRadius: bubbleRadius ?? this.bubbleRadius,
  );

  @override
  EvaThemeTokens lerp(covariant ThemeExtension<EvaThemeTokens>? other, double t) {
    if (other is! EvaThemeTokens) return this;
    return EvaThemeTokens(
      character: t < 0.5 ? character : other.character,
      isDark: t < 0.5 ? isDark : other.isDark,
      displayTitle: t < 0.5 ? displayTitle : other.displayTitle,
      codeBadge: t < 0.5 ? codeBadge : other.codeBadge,
      emptyGreeting: t < 0.5 ? emptyGreeting : other.emptyGreeting,
      emptySubtitle: t < 0.5 ? emptySubtitle : other.emptySubtitle,
      canvasBg: Color.lerp(canvasBg, other.canvasBg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSoft: Color.lerp(surfaceSoft, other.surfaceSoft, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      rimStart: Color.lerp(rimStart, other.rimStart, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accentPrimary: Color.lerp(accentPrimary, other.accentPrimary, t)!,
      accentSecondary: Color.lerp(accentSecondary, other.accentSecondary, t)!,
      semanticDanger: Color.lerp(semanticDanger, other.semanticDanger, t)!,
      semanticSuccess: Color.lerp(semanticSuccess, other.semanticSuccess, t)!,
      semanticWarning: Color.lerp(semanticWarning, other.semanticWarning, t)!,
      sceneTop: Color.lerp(sceneTop, other.sceneTop, t)!,
      sceneMid: Color.lerp(sceneMid, other.sceneMid, t)!,
      sceneBottom: Color.lerp(sceneBottom, other.sceneBottom, t)!,
      sceneGlow: Color.lerp(sceneGlow, other.sceneGlow, t)!,
      bubbleRadius: lerpDouble(bubbleRadius, other.bubbleRadius, t) ?? bubbleRadius,
    );
  }
}
