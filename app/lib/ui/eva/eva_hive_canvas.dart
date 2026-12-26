import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart' show RoomTask, RoomTaskState;
import 'package:flutter/material.dart';

import '../../state/hive_state.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';

/// Unified NERV Command Center palette derived from [EvaThemeTokens].
class EvaHivePalette {
  const EvaHivePalette({required this.tokens, required this.standard});

  final EvaThemeTokens tokens;
  final bool standard;

  bool get isDark => tokens.isDark;
  Color get bg => standard ? (isDark ? const Color(0xFF0B0F17) : const Color(0xFFF5F7FB)) : tokens.sceneMid;
  Color get bgTop => standard ? (isDark ? const Color(0xFF0E1420) : const Color(0xFFF8FAFC)) : tokens.sceneTop;
  Color get bgBottom => standard ? (isDark ? const Color(0xFF090D14) : const Color(0xFFEDF2F7)) : tokens.sceneBottom;
  Color get cardBg => tokens.glassFill;
  Color get cardBorder => tokens.hairline;
  Color get hexGridStroke => isDark
      ? const Color(0xFF7B8BA8).withValues(alpha: standard ? 0.34 : 0.44)
      : const Color(0xFF8A7C66).withValues(alpha: standard ? 0.36 : 0.48);
  Color get hexNodeFill => isDark ? const Color(0xFF10141C) : const Color(0xFFFFFEFA);
  Color get hexNodeBusyFill => isDark ? const Color(0xFF1A1610) : const Color(0xFFFFFBF2);
  Color get hexNodeStroke => isDark
      ? Colors.white.withValues(alpha: 0.14)
      : const Color(0xFF17191E).withValues(alpha: 0.08);
  Color get amber => isDark ? const Color(0xFFF59E0B) : const Color(0xFFD98218);
  Color get amberGlow => const Color(0xFFFFB32B);
  Color get nervRed => tokens.semanticDanger;
  Color get nervGreen => tokens.semanticSuccess;
  Color get accent => tokens.accentPrimary;
  Color get textPrimary => tokens.textPrimary;
  Color get textSecondary => tokens.textSecondary;
  Color get textMuted => tokens.textMuted;
}

/// Unit-03 segmented amber/crimson/muted task progress bar (1:1 velon-06a/06b).
class EvaSegmentedProgress extends StatelessWidget {
  const EvaSegmentedProgress({
    super.key,
    required this.tasks,
    required this.pal,
    this.height = 5.5,
  });

  final List<RoomTask> tasks;
  final EvaHivePalette pal;
  final double height;

  // Each slot represents a contiguous group, including tasks beyond the first ten.
  RoomTaskState _state(int i, int count) {
    var state = RoomTaskState.done;
    for (var j = i * tasks.length ~/ count; j < (i + 1) * tasks.length ~/ count; j++) {
      switch (tasks[j].state) {
        case RoomTaskState.need:
          return RoomTaskState.need;
        case RoomTaskState.doing:
          state = RoomTaskState.doing;
        case RoomTaskState.open:
          if (state == RoomTaskState.done) state = RoomTaskState.open;
        case RoomTaskState.done:
          break;
      }
    }
    return state;
  }

  @override
  Widget build(BuildContext context) {
    final slotCount = tasks.isEmpty ? 5 : tasks.length.clamp(1, 10);
    return Row(
      children: [
        for (int i = 0; i < slotCount; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(
            child: Container(
              height: height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: tasks.isEmpty
                    ? (pal.isDark
                        ? Colors.white.withValues(alpha: 0.09)
                        : const Color(0xFF17191E).withValues(alpha: 0.08))
                    : switch (_state(i, slotCount)) {
                        RoomTaskState.done => pal.amber,
                        RoomTaskState.doing => pal.amber.withValues(alpha: 0.72),
                        RoomTaskState.need => pal.nervRed,
                        RoomTaskState.open => pal.isDark
                            ? Colors.white.withValues(alpha: 0.10)
                            : const Color(0xFF17191E).withValues(alpha: 0.09),
                      },
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _AxialSlot {
  const _AxialSlot(this.q, this.r);
  final int q;
  final int r;
}

List<_AxialSlot> _allocateTightSlots(int count) {
  if (count <= 0) return const [];
  // Tight organic Unit-03 cluster coordinates (exact geometry of velon-06a/06b)
  const presets = [
    _AxialSlot(0, 0),
    _AxialSlot(1, 0),
    _AxialSlot(0, -1),
    _AxialSlot(1, -1),
    _AxialSlot(-1, 0),
    _AxialSlot(0, 1),
    _AxialSlot(-1, 1),
    _AxialSlot(2, -1),
    _AxialSlot(2, 0),
    _AxialSlot(-1, -1),
  ];
  if (count <= presets.length) return presets.sublist(0, count);
  final out = List<_AxialSlot>.from(presets);
  var ring = 2;
  const dirs = [
    _AxialSlot(1, -1),
    _AxialSlot(1, 0),
    _AxialSlot(0, 1),
    _AxialSlot(-1, 1),
    _AxialSlot(-1, 0),
    _AxialSlot(0, -1),
  ];
  while (out.length < count) {
    var q = -ring;
    var r = ring;
    for (final d in dirs) {
      for (int s = 0; s < ring; s++) {
        final cand = _AxialSlot(q, r);
        if (!out.any((e) => e.q == cand.q && e.r == cand.r)) {
          out.add(cand);
          if (out.length >= count) break;
        }
        q += d.q;
        r += d.r;
      }
      if (out.length >= count) break;
    }
    ring++;
  }
  return out;
}

class _PlacedHex {
  const _PlacedHex({required this.cell, required this.center, required this.radius});
  final HiveCell cell;
  final Offset center;
  final double radius;
}

class _ClusterLayout {
  const _ClusterLayout({
    required this.deviceIndex,
    required this.deviceName,
    required this.isDirect,
    required this.anchor,
    required this.hexNodes,
    required this.labelPos,
  });

  final int deviceIndex;
  final String deviceName;
  final bool isDirect;
  final Offset anchor;
  final List<_PlacedHex> hexNodes;
  final Offset labelPos;
}

/// Unit-03 Borderless Pointy-Top Hexagonal Honeycomb Topology Canvas
/// (1:1 faithful to velon-06a-hive-light-v2.png & velon-06b-hive-dark-v3.png).
/// - Soft radial-fading hex lattice with zero outer border.
/// - Device clusters with rounded hexagonal tiles & official full-color brand icons.
/// - Dashed golden conduits with floating link pills & travelling light pulse.
/// - Floating amber speech-bubble pill beneath active working node + crimson badge on pending nodes.
class EvaHiveHexCanvas extends StatefulWidget {
  const EvaHiveHexCanvas({
    super.key,
    required this.model,
    required this.pal,
    this.selectedCellId,
    this.enableMotion = true,
    required this.onTapCell,
  });

  final HiveModel model;
  final EvaHivePalette pal;
  final String? selectedCellId;
  final bool enableMotion;
  final ValueChanged<HiveCell> onTapCell;

  @override
  State<EvaHiveHexCanvas> createState() => _EvaHiveHexCanvasState();
}

class _EvaHiveHexCanvasState extends State<EvaHiveHexCanvas>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );
  bool _tickerEnabled = true;
  bool _appActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (_appActive == active) return;
    _appActive = active;
    _syncAnimation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant EvaHiveHexCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final busy = widget.model.cells.values.any((c) => c.busy);
    final multi = widget.model.devices.length > 1;
    final shouldRun = widget.enableMotion && (busy || multi) && _tickerEnabled && _appActive;
    if (shouldRun) {
      if (!_anim.isAnimating) _anim.repeat();
    } else if (_anim.isAnimating) {
      _anim.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _anim.dispose();
    super.dispose();
  }

  static const double _latticeR = 27.5;

  static int _floorDiv2(int v) => v >= 0 ? v ~/ 2 : (v - 1) ~/ 2;

  static Offset _latticeCellCenter(int row, int col, Offset origin, double gdx, double gdy) => Offset(
    origin.dx + (row.abs().isOdd ? gdx / 2.0 : 0.0) + col * gdx,
    origin.dy + row * gdy,
  );

  List<_ClusterLayout> _computeLayout(Size size, Offset latticeOrigin) {
    final devices = widget.model.devices;
    final deviceCount = math.max(1, devices.length);
    const hexR = _latticeR - 1.5;
    final gdx = _latticeR * math.sqrt(3);
    final gdy = _latticeR * 1.5;

    final grouped = <int, List<HiveCell>>{};
    for (final c in widget.model.cells.values) {
      final idx = c.device.clamp(0, deviceCount - 1);
      grouped.putIfAbsent(idx, () => []).add(c);
    }

    Offset anchorFor(int i) {
      if (deviceCount <= 1) return latticeOrigin;
      if (deviceCount == 2) {
        return i == 0
            ? Offset(size.width * 0.28, latticeOrigin.dy + gdy)
            : Offset(size.width * 0.72, latticeOrigin.dy - gdy);
      }
      if (deviceCount == 3) {
        return switch (i) {
          0 => Offset(size.width * 0.24, latticeOrigin.dy + gdy),
          1 => Offset(size.width * 0.42, latticeOrigin.dy - gdy),
          _ => Offset(size.width * 0.76, latticeOrigin.dy),
        };
      }
      final angle = -math.pi / 2 + (2 * math.pi * i) / deviceCount;
      return Offset(
        size.width * (0.50 + 0.28 * math.cos(angle)),
        latticeOrigin.dy + size.height * 0.26 * math.sin(angle),
      );
    }

    final out = <_ClusterLayout>[];
    for (int i = 0; i < deviceCount; i++) {
      final target = anchorFor(i);
      final list = grouped[i] ?? const <HiveCell>[];
      final slots = _allocateTightSlots(list.length);

      // Snap cluster origin to an exact even lattice row so every axial neighbor
      // lands 1:1 on an exact honeycomb background cell with 0.0px drift.
      var baseRow = (((target.dy - latticeOrigin.dy) / gdy) / 2.0).round() * 2;
      var baseCol = ((target.dx - latticeOrigin.dx) / gdx).round();

      // Re-center single-device cluster cleanly around viewport horizontal center
      if (deviceCount <= 1 && slots.isNotEmpty) {
        final rawXs = [
          for (final s in slots)
            _latticeCellCenter(baseRow + s.r, baseCol + s.q + _floorDiv2(s.r), latticeOrigin, gdx, gdy).dx,
        ];
        final avgX = rawXs.reduce((a, b) => a + b) / rawXs.length;
        baseCol += ((size.width * 0.5 - avgX) / gdx).round();
      }

      // Ensure all cells fit horizontally inside the canvas while staying on-grid
      if (slots.isNotEmpty) {
        final rawXs = [
          for (final s in slots)
            _latticeCellCenter(baseRow + s.r, baseCol + s.q + _floorDiv2(s.r), latticeOrigin, gdx, gdy).dx,
        ];
        final minRawX = rawXs.reduce(math.min);
        final maxRawX = rawXs.reduce(math.max);
        if (minRawX < hexR + 8) {
          baseCol += ((hexR + 8 - minRawX) / gdx).ceil();
        } else if (maxRawX > size.width - hexR - 8) {
          baseCol -= ((maxRawX - (size.width - hexR - 8)) / gdx).ceil();
        }
        final rawYs = [
          for (final s in slots)
            _latticeCellCenter(baseRow + s.r, baseCol + s.q + _floorDiv2(s.r), latticeOrigin, gdx, gdy).dy,
        ];
        final minRawY = rawYs.reduce(math.min);
        if (minRawY < hexR + 10) {
          baseRow += (((hexR + 10 - minRawY) / gdy) / 2.0).ceil() * 2;
        }
      }

      final placed = <_PlacedHex>[];
      var maxY = target.dy + hexR;
      var minX = target.dx;
      var maxX = target.dx;
      for (int j = 0; j < list.length; j++) {
        final s = slots[j];
        final row = baseRow + s.r;
        final col = baseCol + s.q + _floorDiv2(s.r);
        final pos = _latticeCellCenter(row, col, latticeOrigin, gdx, gdy);
        placed.add(_PlacedHex(cell: list[j], center: pos, radius: hexR));
        maxY = math.max(maxY, pos.dy + hexR);
        minX = math.min(minX, pos.dx);
        maxX = math.max(maxX, pos.dx);
      }
      final labelX = placed.isEmpty ? target.dx : (minX + maxX) / 2;
      final devName = i < devices.length && devices[i].name.isNotEmpty ? devices[i].name : '这台手机';
      final isDirect = i < devices.length ? devices[i].direct : true;
      out.add(_ClusterLayout(
        deviceIndex: i,
        deviceName: devName,
        isDirect: isDirect,
        anchor: placed.isEmpty ? target : Offset(labelX, (placed.first.center.dy + placed.last.center.dy) / 2),
        hexNodes: placed,
        labelPos: Offset(labelX, maxY + 14),
      ));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final isSingle = widget.model.devices.length <= 1;
    final baseHeight = isSingle ? 176.0 : 252.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final latticeOrigin = Offset(width * 0.5, isSingle ? 88.0 : 122.0);
        final clusters = _computeLayout(Size(width, baseHeight), latticeOrigin);
        final allPlaced = [for (final c in clusters) ...c.hexNodes];
        final showClusterLabels = clusters.length > 1;
        var maxBottom = baseHeight - 10;
        for (final c in clusters) {
          if (showClusterLabels && c.deviceName != '本机') {
            maxBottom = math.max(maxBottom, c.labelPos.dy + 16);
          }
          for (final p in c.hexNodes) {
            maxBottom = math.max(maxBottom, p.center.dy + p.radius + 16);
            if (p.cell.busy) {
              maxBottom = math.max(maxBottom, p.center.dy + p.radius + 36);
            }
          }
        }
        final hexHeight = maxBottom.clamp(172.0, 290.0);

        return SizedBox(
          height: hexHeight,
          width: double.infinity,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              final tap = details.localPosition;
              for (final p in allPlaced) {
                if ((tap - p.center).distance <= p.radius * 1.12) {
                  widget.onTapCell(p.cell);
                  return;
                }
              }
            },
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    size: Size(width, hexHeight),
                    painter: _EvaHiveCanvasPainter(
                      clusters: clusters,
                      latticeOrigin: latticeOrigin,
                      latticeR: _latticeR,
                      pal: widget.pal,
                      selectedCellId: widget.selectedCellId,
                      animation: _anim,
                    ),
                  ),
                ),

                // Floating conduit link pills between devices (exact match to velon-06a/06b)
                if (clusters.length > 1)
                  for (int i = 1; i < clusters.length; i++)
                    _conduitPill(
                      a: clusters.first.anchor,
                      b: clusters[i].anchor,
                      label: clusters[i].isDirect ? '直连' : 'Mesh',
                      width: width,
                    ),

                // Official full-color brand icons inside each rounded hex tile + pending crimson badge
                for (final p in allPlaced)
                  Positioned(
                    left: p.center.dx - p.radius * 0.56,
                    top: p.center.dy - p.radius * 0.56,
                    width: p.radius * 1.12,
                    height: p.radius * 1.12,
                    child: IgnorePointer(
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          if (p.cell.isYou)
                            Icon(
                              Icons.person_outline_rounded,
                              size: p.radius * 0.92,
                              color: widget.pal.isDark ? const Color(0xFFDDE3EE) : const Color(0xFF3F4550),
                            )
                          else
                            EvaModelBrandIcon(
                              kind: p.cell.agent,
                              size: p.radius * 1.06,
                              showBg: false,
                              isDark: widget.pal.isDark,
                            ),
                          if (p.cell.waiting || p.cell.asks.isNotEmpty)
                            Positioned(
                              right: -4,
                              top: -6,
                              child: Container(
                                width: 17,
                                height: 17,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFDC2626),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: widget.pal.isDark ? const Color(0xFF06080C) : const Color(0xFFF4F1E9),
                                    width: 1.5,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  p.cell.asks.length > 1 ? '${p.cell.asks.length}' : '!',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                // Device cluster labels only in multi-device mesh mode (never show floating 「本机」)
                if (showClusterLabels)
                  for (final c in clusters)
                    if (c.deviceName != '本机')
                      Positioned(
                        left: (c.labelPos.dx - 60).clamp(4.0, math.max(4.0, width - 124)),
                        top: c.labelPos.dy - 2,
                        width: 120,
                        child: IgnorePointer(
                          child: Text(
                            c.deviceName,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w600,
                              color: widget.pal.textPrimary.withValues(alpha: 0.86),
                            ),
                          ),
                        ),
                      ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _conduitPill({
    required Offset a,
    required Offset b,
    required String label,
    required double width,
  }) {
    final mid = Offset.lerp(a, b, 0.5)!;
    return Positioned(
      left: (mid.dx - 26).clamp(6.0, math.max(6.0, width - 58)),
      top: mid.dy - 11,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
          decoration: BoxDecoration(
            color: widget.pal.isDark ? const Color(0xFF1A1710) : const Color(0xFFFFFEFA),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: widget.pal.amber.withValues(alpha: widget.pal.isDark ? 0.34 : 0.24),
              width: 0.8,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontSize: 9.8,
              fontWeight: FontWeight.w700,
              color: widget.pal.isDark ? widget.pal.amber : widget.pal.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _EvaHiveCanvasPainter extends CustomPainter {
  _EvaHiveCanvasPainter({
    required this.clusters,
    required this.latticeOrigin,
    required this.latticeR,
    required this.pal,
    required this.selectedCellId,
    required this.animation,
  }) : super(repaint: animation);

  final List<_ClusterLayout> clusters;
  final Offset latticeOrigin;
  final double latticeR;
  final EvaHivePalette pal;
  final String? selectedCellId;
  final Animation<double> animation;

  double get phase => animation.value;

  Path _roundedHexPath(Offset c, double r, {double cornerFrac = 0.20}) {
    final verts = List<Offset>.generate(6, (i) {
      final angle = (math.pi / 3.0) * i - math.pi / 2.0;
      return Offset(c.dx + r * math.cos(angle), c.dy + r * math.sin(angle));
    });
    final p = Path();
    for (int i = 0; i < 6; i++) {
      final prev = verts[(i + 5) % 6];
      final curr = verts[i];
      final next = verts[(i + 1) % 6];
      final start = Offset.lerp(curr, prev, cornerFrac)!;
      final end = Offset.lerp(curr, next, cornerFrac)!;
      if (i == 0) {
        p.moveTo(start.dx, start.dy);
      } else {
        p.lineTo(start.dx, start.dy);
      }
      p.quadraticBezierTo(curr.dx, curr.dy, end.dx, end.dy);
    }
    p.close();
    return p;
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    final total = (b - a).distance;
    if (total < 4) return;
    final dir = (b - a) / total;
    const dash = 5.5;
    const gap = 4.5;
    double d = 0;
    while (d < total) {
      final end = math.min(d + dash, total);
      canvas.drawLine(a + dir * d, a + dir * end, paint);
      d += dash + gap;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final gridR = latticeR;
    final gdx = gridR * math.sqrt(3);
    final gdy = gridR * 1.5;
    final center = latticeOrigin;
    final maxR = math.max(size.width, size.height) * 0.72;
    final startRow = ((-center.dy - gridR) / gdy).floor();
    final endRow = ((size.height - center.dy + gridR) / gdy).ceil();
    final startCol = ((-center.dx - gridR) / gdx).floor();
    final endCol = ((size.width - center.dx + gridR) / gdx).ceil();

    // 1) Crisp radial-fading Unit-03 hexagonal honeycomb lattice (1:1 shared with agent hex tiles)
    for (int row = startRow; row <= endRow; row++) {
      final y = center.dy + row * gdy;
      final xShift = row.abs().isOdd ? gdx / 2.0 : 0.0;
      for (int col = startCol; col <= endCol; col++) {
        final x = center.dx + xShift + col * gdx;
        if (x < -gdx || x > size.width + gdx || y < -gdy || y > size.height + gdy) continue;
        final dist = (Offset(x, y) - center).distance;
        final radialFade = (1.0 - (dist / maxR)).clamp(0.0, 1.0);
        if (radialFade <= 0.08) continue;
        final hexPath = _roundedHexPath(Offset(x, y), gridR - 1.5, cornerFrac: 0.16);
        canvas.drawPath(
          hexPath,
          Paint()
            ..color = (pal.isDark ? const Color(0xFF1A2233) : const Color(0xFFE6DEC9))
                .withValues(alpha: (pal.isDark ? 0.30 : 0.24) * radialFade)
            ..style = PaintingStyle.fill,
        );
        canvas.drawPath(
          hexPath,
          Paint()
            ..color = pal.hexGridStroke.withValues(alpha: pal.hexGridStroke.a * radialFade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.15,
        );
      }
    }

    // 2) Cross-device dashed amber conduits with travelling pulse dot (1:1 velon-06a/06b)
    if (clusters.length > 1) {
      final linePaint = Paint()
        ..color = pal.amber.withValues(alpha: pal.isDark ? 0.58 : 0.74)
        ..strokeWidth = 1.25
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < clusters.length; i++) {
        final nextIdx = (i + 1) % clusters.length;
        if (clusters.length == 2 && i == 1) break;
        final a = clusters[i].anchor;
        final b = clusters[nextIdx].anchor;
        _drawDashedLine(canvas, a, b, linePaint);
        final t = (phase + i * 0.31) % 1.0;
        final pos = Offset.lerp(a, b, t)!;
        canvas.drawCircle(
          pos,
          5.0,
          Paint()
            ..color = pal.amberGlow.withValues(alpha: 0.35)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
        canvas.drawCircle(pos, 2.8, Paint()..color = pal.amberGlow);
      }
    }

    // 3) Rounded hex agent tiles locked 1:1 into exact honeycomb cells
    for (final cluster in clusters) {
      for (final p in cluster.hexNodes) {
        final path = _roundedHexPath(p.center, p.radius, cornerFrac: 0.16);
        final isSelected = p.cell.id == selectedCellId;
        final isBusy = p.cell.busy;
        final isWaiting = p.cell.waiting || p.cell.asks.isNotEmpty;

        // Grounded soft shadow on light mode; warm amber aura on busy dark/light
        if (!pal.isDark) {
          canvas.save();
          canvas.translate(0, 3);
          canvas.drawPath(
            path,
            Paint()
              ..color = const Color(0xFF1A1610).withValues(alpha: 0.08)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
          );
          canvas.restore();
        }
        if (isBusy) {
          final pulse = 0.55 + 0.45 * math.sin(phase * math.pi * 2);
          canvas.drawPath(
            path,
            Paint()
              ..color = pal.amber.withValues(alpha: (pal.isDark ? 0.32 : 0.22) + 0.14 * pulse)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 6.5
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
          );
        }

        // Hex fill
        canvas.drawPath(
          path,
          Paint()
            ..color = isBusy ? pal.hexNodeBusyFill : pal.hexNodeFill
            ..style = PaintingStyle.fill,
        );

        // Crisp rim
        final rimColor = isWaiting
            ? pal.nervRed.withValues(alpha: 0.85)
            : isSelected
                ? pal.accent
                : isBusy
                    ? pal.amber
                    : pal.hexNodeStroke;
        canvas.drawPath(
          path,
          Paint()
            ..color = rimColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSelected || isBusy || isWaiting ? 1.85 : 1.0,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _EvaHiveCanvasPainter old) =>
      old.clusters != clusters ||
      old.selectedCellId != selectedCellId ||
      old.pal.isDark != pal.isDark ||
      old.latticeOrigin != latticeOrigin ||
      old.latticeR != latticeR;
}
