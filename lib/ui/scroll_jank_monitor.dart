import 'dart:math' as math;
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';

/// Decides once per session whether this device misses its frame budget
/// while content scrolls. Optional decoration (the dock's tilt highlight)
/// then stands still during scrolls so the GPU serves the scroll first.
///
/// Only frames recorded during scrolls are fed in, so the cost is nil at
/// rest. The verdict waits for [minFrames] frames and then sticks.
class ScrollJankMonitor {
  ScrollJankMonitor({this.minFrames = 120, this.missRatio = 0.05});

  /// The app-wide verdict.
  static final ScrollJankMonitor instance = ScrollJankMonitor();

  /// Scroll frames needed before deciding.
  final int minFrames;

  /// Share of frames whose UI or raster stage exceeds the budget.
  final double missRatio;

  /// Whether the device was found too slow during scrolls.
  final ValueNotifier<bool> weak = ValueNotifier(false);

  int _frames = 0;
  int _missed = 0;

  /// Adds scroll frames rendered at [refreshRate] Hz.
  void record(Iterable<FrameTiming> timings, double refreshRate) {
    if (weak.value) return;
    final budget = Duration.microsecondsPerSecond / refreshRate;
    for (final timing in timings) {
      _frames++;
      final stage = math.max(
        timing.buildDuration.inMicroseconds,
        timing.rasterDuration.inMicroseconds,
      );
      if (stage > budget) _missed++;
    }
    if (_frames >= minFrames && _missed >= _frames * missRatio) {
      weak.value = true;
    }
  }
}
