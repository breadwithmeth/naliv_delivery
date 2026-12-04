import 'dart:ui' show FrameTiming;

import 'package:flutter_test/flutter_test.dart';
import 'package:naliv_delivery/ui/scroll_jank_monitor.dart';

/// A frame whose UI and raster stages take [buildUs] and [rasterUs].
FrameTiming _frame({int buildUs = 2000, int rasterUs = 3000}) => FrameTiming(
  vsyncStart: 0,
  buildStart: 100,
  buildFinish: 100 + buildUs,
  rasterStart: 200 + buildUs,
  rasterFinish: 200 + buildUs + rasterUs,
  rasterFinishWallTime: 200 + buildUs + rasterUs,
);

void main() {
  const hz = 120.0; // 8.33 ms budget

  test('a device that keeps up stays strong', () {
    final monitor = ScrollJankMonitor();
    monitor.record([
      for (var i = 0; i < 400; i++)
        // A few isolated misses (1.25 %) are normal on any phone.
        i % 80 == 0 ? _frame(rasterUs: 12000) : _frame(),
    ], hz);
    expect(monitor.weak.value, isFalse);
  });

  test('regular budget misses during scrolls mark the device weak', () {
    final monitor = ScrollJankMonitor();
    monitor.record([
      for (var i = 0; i < 200; i++)
        i % 10 == 0 ? _frame(rasterUs: 9500) : _frame(),
    ], hz);
    expect(monitor.weak.value, isTrue);
  });

  test('a slow UI stage counts as a miss too', () {
    final monitor = ScrollJankMonitor();
    monitor.record([
      for (var i = 0; i < 200; i++)
        i % 10 == 0 ? _frame(buildUs: 9000) : _frame(),
    ], hz);
    expect(monitor.weak.value, isTrue);
  });

  test('a single bad first scroll does not decide alone', () {
    final monitor = ScrollJankMonitor();
    monitor.record([for (var i = 0; i < 30; i++) _frame(rasterUs: 20000)], hz);
    expect(monitor.weak.value, isFalse);
  });

  test('the verdict is sticky for the session', () {
    final monitor = ScrollJankMonitor();
    monitor.record([for (var i = 0; i < 200; i++) _frame(rasterUs: 12000)], hz);
    monitor.record([for (var i = 0; i < 5000; i++) _frame()], hz);
    expect(monitor.weak.value, isTrue);
  });

  test('the budget follows the display refresh rate', () {
    final monitor = ScrollJankMonitor();
    // 12 ms is over budget at 120 Hz but within it at 60 Hz.
    monitor.record([for (var i = 0; i < 200; i++) _frame(rasterUs: 12000)], 60);
    expect(monitor.weak.value, isFalse);
  });
}
