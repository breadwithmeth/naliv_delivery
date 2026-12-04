import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../design/theme.dart';
import '../design/tokens.dart';
import 'frosted_surface.dart';
import 'glass_motion.dart';

/// A floating glass lens with a sharp, stationary foreground. Page content
/// remains visible around all four corners and under the system gesture area.
///
/// A foreground that projects above the bar (the cart stamp) declares how far
/// with [DockOverhang]; that strip belongs to the foreground's layout box, so
/// the projecting part stays hit-testable, but the bar starts below it.
///
/// Device tilt changes the lens, never the position of its controls. Nested
/// controls use [FrostedScope] to avoid a second backdrop pass. High contrast
/// replaces the lens with an opaque material.
/// There is no loading state: the first frame already has its final geometry.
class FrostedDock extends StatefulWidget {
  const FrostedDock({
    required this.content,
    required this.dock,
    this.tint,
    this.onDockHeightChanged,
    super.key,
  });

  final Widget content;
  final Widget? dock;

  /// Overrides the translucent fill; defaults to a theme-dependent tint.
  final Color? tint;

  /// Reports space to reserve above the bottom safe area, including the gap
  /// below the lens but excluding any declared [DockOverhang]. Zero when hidden.
  final ValueChanged<double>? onDockHeightChanged;

  static const double _gap = AppSpacing.md;
  static const double horizontalPadding = _gap + AppSpacing.xxxl;

  /// Space under the foreground, on top of the bottom safe-area inset.
  static const double basePadding = _gap + AppSpacing.md;

  @override
  State<FrostedDock> createState() => _FrostedDockState();
}

class _DockGeometry {
  double reportedHeight = 0;
}

/// Carries a foreground's declared overhang from [DockOverhang] to the layout.
class _DockScope extends InheritedWidget {
  const _DockScope({required this.overhang, required super.child});

  final ValueNotifier<double> overhang;

  @override
  bool updateShouldNotify(_DockScope oldWidget) =>
      overhang != oldWidget.overhang;
}

/// Declares that the surrounding [FrostedDock] foreground projects [extent]
/// logical pixels above the bar.
///
/// The foreground's own box includes that strip (so the projecting control is
/// hit-testable); the dock starts the bar [extent] below the top of the box.
/// Outside a [FrostedDock] this is transparent.
class DockOverhang extends StatefulWidget {
  const DockOverhang({required this.extent, required this.child, super.key});

  final double extent;
  final Widget child;

  @override
  State<DockOverhang> createState() => _DockOverhangState();
}

class _DockOverhangState extends State<DockOverhang> {
  ValueNotifier<double>? _target;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context
        .dependOnInheritedWidgetOfExactType<_DockScope>()
        ?.overhang;
    if (next == _target) return;
    _target?.value = 0;
    _target = next;
    _target?.value = widget.extent;
  }

  @override
  void didUpdateWidget(covariant DockOverhang oldWidget) {
    super.didUpdateWidget(oldWidget);
    _target?.value = widget.extent;
  }

  @override
  void dispose() {
    _target?.value = 0;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

enum _DockSlot { content, backdrop, dock }

class _FrostedDockState extends State<FrostedDock> {
  final _geometry = _DockGeometry();
  final _overhang = ValueNotifier<double>(0);

  @override
  void dispose() {
    _overhang.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.dock == null) return widget.content;
    return _DockScope(
      overhang: _overhang,
      child: CustomMultiChildLayout(
        delegate: _DockLayout(
          geometry: _geometry,
          overhang: _overhang,
          bottomInset: MediaQuery.paddingOf(context).bottom,
          onHeightChanged: _reportDockHeight,
        ),
        children: [
          LayoutId(
            id: _DockSlot.content,
            child: RepaintBoundary(
              child: ColoredBox(
                color: context.palette.background,
                child: widget.content,
              ),
            ),
          ),
          LayoutId(
            id: _DockSlot.backdrop,
            child: IgnorePointer(child: _FrostedBar(tint: widget.tint)),
          ),
          LayoutId(
            id: _DockSlot.dock,
            child: FrostedScope(child: widget.dock!),
          ),
        ],
      ),
    );
  }

  bool _heightReportScheduled = false;
  double _pendingHeight = 0;

  void _reportDockHeight(double height) {
    _pendingHeight = height;
    if (_heightReportScheduled || widget.onDockHeightChanged == null) return;
    _heightReportScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _heightReportScheduled = false;
      if (mounted) widget.onDockHeightChanged?.call(_pendingHeight);
    });
  }
}

/// Built under tight layout constraints so a collapsed cart never subscribes
/// to motion or allocates a backdrop filter.
class _FrostedBar extends StatelessWidget {
  const _FrostedBar({required this.tint});

  final Color? tint;
  static const _enableRefraction = bool.fromEnvironment(
    'GRADUSY_DOCK_REFRACTION',
    defaultValue: true,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      if (size.isEmpty) return const SizedBox.shrink();
      final radius = math.min(36.0, size.shortestSide / 2);
      if (MediaQuery.highContrastOf(context)) {
        return DecoratedBox(
          decoration: ShapeDecoration(
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(radius),
              side: BorderSide(color: Frost.edge(context)),
            ),
            color: Color.alphaBlend(
              tint ?? Frost.tint(context),
              context.palette.background,
            ),
          ),
        );
      }
      final dark = Theme.of(context).brightness == Brightness.dark;
      final shape = LiquidRoundedSuperellipse(borderRadius: radius);
      final mobile =
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS);
      final refract =
          mobile &&
          _enableRefraction &&
          !MediaQuery.disableAnimationsOf(context) &&
          ui.ImageFilter.isShaderFilterSupported;
      // Apple's iOS/macOS 27 regular material, as the glass package calibrated
      // it against native captures: a frost cloud with boosted saturation
      // instead of a flat tint, a darkened edge and two rim light lobes. Our
      // glyphs do not flip light/dark like Apple's, so the dark material dims
      // bright content under the white total a little more.
      // An unweighted frost (frostWeight 1) skips the package's extra
      // backdrop colour pass, which dominated the frost's cost on Android.
      final material = dark
          ? LiquidGlassSettings.ios27Dark.copyWith(
              glassColor: tint ?? const Color(0x47141416),
              bodyShade: 0.5,
              frostWeight: 1,
            )
          : LiquidGlassSettings.ios27Light.copyWith(
              glassColor: tint,
              frostWeight: 1,
              // Without the native frost the fallback's thin rim shade
              // vanishes on white; its meniscus absorption keeps the edge.
              edgeAbsorption: refract ? null : 0.42,
            );
      // Larger glass reads as thicker, with a stronger lens band at the rim.
      // Tilt moves only the light: a thickness change re-renders the lens
      // geometry on every motion frame.
      final depth = (size.height * 0.55).clamp(32.0, 52.0);
      Widget lens(BuildContext context, Offset tilt) => AdaptiveGlass(
        shape: shape,
        settings: material.copyWith(
          thickness: depth,
          lightAngle: material.lightAngle + tilt.dx * 0.9,
        ),
        quality: refract ? GlassQuality.premium : GlassQuality.standard,
        allowElevation: false,
        child: CustomPaint(
          painter: _KeyFillPainter(tilt: tilt, dark: dark, radius: radius),
          child: const SizedBox.expand(),
        ),
      );
      return refract
          ? GlassMotionBuilder(builder: lens)
          : lens(context, Offset.zero);
    },
  );
}

/// The broad key and fill light of the 27 material: a soft glow across the
/// lit half of the body and a weaker bounce opposite, so the whole surface
/// reads as a dome rather than a flat pane with a bright outline. The lobes
/// slide against device tilt like a reflection.
class _KeyFillPainter extends CustomPainter {
  const _KeyFillPainter({
    required this.tilt,
    required this.dark,
    required this.radius,
  });

  final Offset tilt;
  final bool dark;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas
      ..save()
      ..clipRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    void lobe(Offset centre, Size extent, double alpha, Color color) =>
        canvas.drawOval(
          Rect.fromCenter(
            center: centre,
            width: extent.width,
            height: extent.height,
          ),
          Paint()
            ..color = color.withValues(alpha: alpha)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.22),
        );
    // Curvature shading: the lower half turns away from the light.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.4, 1],
          colors: [
            const Color(0x00000000),
            Color.fromRGBO(0, 0, 0, dark ? 0.14 : 0.05),
          ],
        ).createShader(Offset.zero & size),
    );
    lobe(
      Offset(w * (0.5 - 0.28 * tilt.dx), h * (0.08 - 0.22 * tilt.dy)),
      Size(w * 0.78, h * 0.62),
      dark ? 0.15 : 0.32,
      const Color(0xFFFFFFFF),
    );
    lobe(
      Offset(w * (0.5 + 0.28 * tilt.dx), h * (1.02 + 0.22 * tilt.dy)),
      Size(w * 0.6, h * 0.42),
      dark ? 0.07 : 0.14,
      const Color(0xFFFFFFFF),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_KeyFillPainter old) =>
      tilt != old.tilt || dark != old.dark || radius != old.radius;
}

class _DockLayout extends MultiChildLayoutDelegate {
  _DockLayout({
    required this.geometry,
    required this.overhang,
    required this.bottomInset,
    required this.onHeightChanged,
  }) : super(relayout: overhang);

  final _DockGeometry geometry;
  final ValueNotifier<double> overhang;
  final double bottomInset;
  final ValueChanged<double> onHeightChanged;

  @override
  void performLayout(Size size) {
    final bottomPadding = bottomInset + FrostedDock.basePadding;
    final width = math.max(0.0, size.width - FrostedDock.horizontalPadding * 2);
    final dock = layoutChild(
      _DockSlot.dock,
      BoxConstraints(
        minWidth: width,
        maxWidth: width,
        maxHeight: math.max(0.0, size.height - bottomPadding),
      ),
    );
    // An empty foreground (a hidden cart button) has no material at all.
    final present = dock.height > 0.5;
    final projecting = present ? math.min(overhang.value, dock.height) : 0.0;
    final gapBelow = bottomInset + FrostedDock._gap;
    final reported = present
        ? dock.height - projecting + FrostedDock.basePadding
        : 0.0;
    final barHeight = present ? reported - FrostedDock._gap : 0.0;
    if ((reported - geometry.reportedHeight).abs() > 0.5) {
      geometry.reportedHeight = reported;
      onHeightChanged(reported);
    }
    positionChild(
      _DockSlot.dock,
      Offset(
        FrostedDock.horizontalPadding,
        size.height - bottomPadding - dock.height,
      ),
    );
    layoutChild(
      _DockSlot.backdrop,
      BoxConstraints.tight(
        Size(
          present ? math.max(0.0, size.width - 2 * FrostedDock._gap) : 0.0,
          barHeight,
        ),
      ),
    );
    positionChild(
      _DockSlot.backdrop,
      Offset(FrostedDock._gap, size.height - gapBelow - barHeight),
    );
    layoutChild(_DockSlot.content, BoxConstraints.tight(size));
    positionChild(_DockSlot.content, Offset.zero);
  }

  @override
  bool shouldRelayout(covariant _DockLayout oldDelegate) =>
      geometry != oldDelegate.geometry ||
      overhang != oldDelegate.overhang ||
      bottomInset != oldDelegate.bottomInset;
}
