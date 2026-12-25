import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'eva_theme.dart';

/// Sealed site-wide 5-slot 2K CNC Hardware Tactical Dock (`首頁 / 對話 / ＋ / 指揮部 / 核心`).
/// Renders the actual 2K master render hardware plates (`assets/eva/plates/dark_dock_bar.png` &
/// `light_dock_bar.png` + pixel-aligned active keycaps) directly on GPU with crisp interactive
/// labels, notification dots, and center crosshair `+`.
class EvaBottomChamferBar extends StatelessWidget {
  const EvaBottomChamferBar({
    super.key,
    required this.tokens,
    required this.activeIndex,
    this.activeSlot,
    required this.chatPending,
    required this.hivePending,
    required this.onSelectHome,
    required this.onSelectChat,
    required this.onSelectHive,
    required this.onSelectCores,
    required this.onTapNew,
  });

  final EvaThemeTokens tokens;
  final int activeIndex;
  final int? activeSlot;
  final int chatPending;
  final int hivePending;
  final VoidCallback onSelectHome;
  final VoidCallback onSelectChat;
  final VoidCallback onSelectHive;
  final VoidCallback onSelectCores;
  final VoidCallback onTapNew;

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final isDark = tokens.isDark;
    final resolvedSlot = activeSlot ?? (activeIndex == 1 ? 2 : 1);

    return ColoredBox(
      color: isDark ? const Color(0xFF06080C) : tokens.canvasBg,
      child: Padding(
        padding: EdgeInsets.fromLTRB(10, 4, 10, bottomPad > 0 ? bottomPad + 4 : 8),
        child: Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 386),
            child: SizedBox(
              height: 62,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Actual 2K master render Dock chassis (100% authentic metallic/porcelain bevels!)
                  Image.asset(
                    isDark
                        ? 'assets/eva/plates/dark_dock_bar.png'
                        : 'assets/eva/plates/light_dock_bar.png',
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.high,
                    gaplessPlayback: true,
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isDark ? 9.5 : 9.0,
                      vertical: isDark ? 6.0 : 6.5,
                    ),
                    child: Row(
                      children: [
                        _slot(
                          isDark: isDark,
                          active: resolvedSlot == 0,
                          label: '首頁',
                          icon: Icons.home_outlined,
                          activeIcon: Icons.home_rounded,
                          hasDot: false,
                          edge: _DockEdge.left,
                          onTap: onSelectHome,
                        ),
                        _slot(
                          isDark: isDark,
                          active: resolvedSlot == 1,
                          label: '對話',
                          icon: Icons.textsms_outlined,
                          activeIcon: Icons.textsms_rounded,
                          hasDot: chatPending > 0,
                          edge: _DockEdge.mid,
                          onTap: onSelectChat,
                        ),
                        _centerPlus(isDark: isDark),
                        _slot(
                          isDark: isDark,
                          active: resolvedSlot == 2,
                          label: '指揮部',
                          icon: Icons.groups_outlined,
                          activeIcon: Icons.groups_rounded,
                          hasDot: hivePending > 0,
                          edge: _DockEdge.mid,
                          onTap: onSelectHive,
                        ),
                        _slot(
                          isDark: isDark,
                          active: resolvedSlot == 3,
                          label: '核心',
                          icon: Icons.hexagon_outlined,
                          activeIcon: Icons.hexagon_rounded,
                          hasDot: false,
                          edge: _DockEdge.right,
                          onTap: onSelectCores,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _slot({
    required bool isDark,
    required bool active,
    required String label,
    required IconData icon,
    required IconData activeIcon,
    required bool hasDot,
    required _DockEdge edge,
    required VoidCallback onTap,
  }) {
    final activeFg = isDark ? const Color(0xFF14171D) : const Color(0xFFFBF9F4);
    final idleFg = isDark ? const Color(0xFFA2ABB9) : const Color(0xFF4F4D47);
    final activePlate = isDark
        ? switch (edge) {
            _DockEdge.left => 'assets/eva/plates/dark_dock_active_left.png',
            _DockEdge.right => 'assets/eva/plates/dark_dock_active_right.png',
            _DockEdge.mid => 'assets/eva/plates/dark_dock_active_mid.png',
          }
        : 'assets/eva/plates/light_dock_active.png';

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Semantics(
          button: true,
          selected: active,
          label: label,
          child: SizedBox(
            height: 52,
            child: active
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.asset(
                        activePlate,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.high,
                        gaplessPlayback: true,
                      ),
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(activeIcon, size: 19.5, color: activeFg),
                          const SizedBox(height: 2),
                          Text(
                            label,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              height: 1.0,
                              color: activeFg,
                            ),
                          ),
                        ],
                      ),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(icon, size: 19.5, color: idleFg),
                          if (hasDot)
                            Positioned(
                              right: -3,
                              top: -2,
                              child: Container(
                                width: 5.5,
                                height: 5.5,
                                decoration: BoxDecoration(
                                  color: isDark ? const Color(0xFFFF2345) : const Color(0xFFCB190F),
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          height: 1.0,
                          color: idleFg,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _centerPlus({required bool isDark}) {
    final plusColor = isDark ? const Color(0xFFF3F4F6) : const Color(0xFFCB190F);
    final reticleColor = isDark
        ? Colors.white.withValues(alpha: 0.28)
        : const Color(0xFF17191E).withValues(alpha: 0.24);

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.mediumImpact();
          onTapNew();
        },
        child: Tooltip(
          message: '新建对话 / 作战核心',
          child: SizedBox(
            height: 52,
            child: Center(
              child: CustomPaint(
                painter: _CrosshairReticlePainter(color: reticleColor),
                child: SizedBox(
                  width: 34,
                  height: 34,
                  child: Center(
                    child: CustomPaint(
                      size: const Size(18, 18),
                      painter: _SharpPlusPainter(color: plusColor),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _DockEdge { left, mid, right }

class _CrosshairReticlePainter extends CustomPainter {
  const _CrosshairReticlePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 0.9
      ..style = PaintingStyle.stroke;
    const arm = 5.0;
    final w = size.width;
    final h = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(0, arm)
        ..lineTo(0, 0)
        ..lineTo(arm, 0)
        ..moveTo(w - arm, 0)
        ..lineTo(w, 0)
        ..lineTo(w, arm)
        ..moveTo(w, h - arm)
        ..lineTo(w, h)
        ..lineTo(w - arm, h)
        ..moveTo(arm, h)
        ..lineTo(0, h)
        ..lineTo(0, h - arm),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _CrosshairReticlePainter old) => old.color != color;
}

class _SharpPlusPainter extends CustomPainter {
  const _SharpPlusPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.square;
    final cx = size.width / 2;
    final cy = size.height / 2;
    canvas.drawLine(Offset(cx, 1), Offset(cx, size.height - 1), p);
    canvas.drawLine(Offset(1, cy), Offset(size.width - 1, cy), p);
  }

  @override
  bool shouldRepaint(covariant _SharpPlusPainter old) => old.color != color;
}
