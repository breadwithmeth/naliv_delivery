import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:naliv_delivery/ui/glass_motion.dart';

/// Sample with screen-space gravity direction ([ux] right, [uy] down) and
/// optional gyro; the accelerometer vector is unit length.
GlassMotionSample _g(
  double t,
  double ux,
  double uy, {
  double gx = 0,
  double gy = 0,
  double gz = 0,
}) {
  final az = math.sqrt(1 - ux * ux - uy * uy);
  return GlassMotionSample(
    time: t,
    ax: -ux,
    ay: uy,
    az: az,
    gx: gx,
    gy: gy,
    gz: gz,
  );
}

/// Feeds 30 Hz samples to a model while stepping frames at [fps].
class _Rig {
  _Rig({this.fps = 60});

  final int fps;
  final GlassMotionModel model = GlassMotionModel();
  double t = 0;
  double _nextSample = 0;

  /// Runs [seconds], sampling [sample] at 30 Hz; returns the offsets per frame.
  List<Offset> run(double seconds, GlassMotionSample Function(double) sample) {
    final out = <Offset>[];
    final end = t + seconds;
    while (t < end - 1e-9) {
      if (t >= _nextSample - 1e-9) {
        model.ingest(sample(t));
        _nextSample += 1 / 30;
      }
      t += 1 / fps;
      model.advance(1 / fps);
      out.add(model.offset);
    }
    return out;
  }
}

const double _rest = 0.2; // upright baseline: gravity mostly down the screen.

GlassMotionSample _held(double t) => _g(t, 0, _rest);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('GlassMotionModel', () {
    test('a phone held still stays neutral and idle', () {
      final rig = _Rig();
      final frames = rig.run(5, _held);
      expect(frames.every((o) => o == Offset.zero), isTrue);
      expect(rig.model.settled, isTrue);
    });

    test('accelerometer tilt moves the glass towards the gravity side', () {
      final right = _Rig()..run(0.5, _held);
      right.run(1, (t) => _g(t, 0.2, _rest));
      expect(right.model.offset.dx, inExclusiveRange(0.3, 0.6));
      expect(right.model.offset.dy.abs(), lessThan(0.01));

      final left = _Rig()..run(0.5, _held);
      left.run(1, (t) => _g(t, -0.2, _rest));
      expect(left.model.offset.dx, closeTo(-right.model.offset.dx, 1e-6));

      final top = _Rig()..run(0.5, _held);
      top.run(1, (t) => _g(t, 0, _rest - 0.2));
      expect(top.model.offset.dy, lessThan(-0.3));
      expect(top.model.offset.dx.abs(), lessThan(0.01));
    });

    test('moves with inertia, then settles at the target', () {
      final rig = _Rig()..run(0.5, _held);
      final frames = rig.run(1.5, (t) => _g(t, 0.2, _rest));
      final early = frames[2].dx; // ~50 ms after the tilt began
      final peak = frames.map((o) => o.dx).reduce(math.max);
      expect(early, greaterThan(0));
      expect(early, lessThan(0.25 * peak));
      // Slight overshoot is allowed, settling at rest is not optional.
      expect(peak, lessThan(1));
      // After the spring dies out, holding this angle holds the highlight.
      rig.run(2, (t) => _g(t, 0.2, _rest));
      final tail = rig.run(0.5, (t) => _g(t, 0.2, _rest));
      for (var i = 1; i < tail.length; i++) {
        expect((tail[i].dx - tail[i - 1].dx).abs(), lessThan(0.004));
      }
    });

    test('a held tilt keeps its reflection even with accelerometer noise', () {
      final rig = _Rig()..run(0.5, _held);
      var n = 0;
      rig.run(40, (t) => _g(t, 0.2 + ((n++).isEven ? 0.001 : -0.001), _rest));
      expect(rig.model.offset.dx, inExclusiveRange(0.4, 0.45));
      expect(rig.model.settled, isTrue);
      rig.run(2, _held);
      expect(rig.model.offset, Offset.zero);
    });

    test('gyro adds transient velocity that fades back to rest', () {
      for (final (gx, gy, gz, axis, sign) in [
        (0.0, 3.0, 0.0, 'x', 1),
        (0.0, -3.0, 0.0, 'x', -1),
        (3.0, 0.0, 0.0, 'y', 1),
        (0.0, 0.0, 8.0, 'x', -1), // spinning in the plane swings gravity
      ]) {
        final rig = _Rig()..run(0.5, _held);
        final swing = rig.run(
          0.3,
          (t) => _g(t, 0, _rest, gx: gx, gy: gy, gz: gz),
        );
        final peak = swing
            .map((o) => axis == 'x' ? o.dx : o.dy)
            .reduce((a, b) => a.abs() > b.abs() ? a : b);
        expect(peak.sign, sign.toDouble(), reason: '$gx $gy $gz');
        expect(peak.abs(), greaterThan(0.05), reason: '$gx $gy $gz');
        // Gravity is unchanged, so after the rotation stops it all returns.
        final after = rig.run(3, _held);
        expect(after.last, Offset.zero, reason: '$gx $gy $gz');
        expect(rig.model.settled, isTrue);
      }
    });

    test('gyro lead expires during a delayed frame', () {
      final model = GlassMotionModel()..ingest(_g(0, 0, _rest, gy: 3));
      model.advance(0.25);
      expect(model.offset, Offset.zero);
      expect(model.settled, isTrue);
    });

    test('gyro noise below the deadband does nothing', () {
      final rig = _Rig()..run(0.5, _held);
      final frames = rig.run(2, (t) => _g(t, 0, _rest, gx: 0.02, gy: -0.03));
      expect(frames.every((o) => o == Offset.zero), isTrue);
      expect(rig.model.settled, isTrue);
    });

    test('hand tremor under about 3 degrees leaves the glass still', () {
      final rig = _Rig()..run(0.5, _held);
      var k = 0;
      final frames = rig.run(5, (t) {
        final side = (k++).isEven ? 1.0 : -1.0;
        // ~2.3 degrees of sway and ~14 degrees/s of wrist jitter.
        return _g(t, 0.04 * side, _rest + 0.03 * side, gx: 0.25 * side, gy: -0.25 * side);
      });
      expect(frames.every((o) => o == Offset.zero), isTrue);
      expect(rig.model.settled, isTrue);
    });

    test('a deliberate tilt past the deadband still moves the glass', () {
      final rig = _Rig()..run(0.5, _held);
      rig.run(1, (t) => _g(t, 0.1, _rest)); // ~6 degrees
      expect(rig.model.offset.dx, greaterThan(0.1));
    });

    test('accelerometer jitter is rejected without waking the model', () {
      final rig = _Rig()..run(0.5, _held);
      var k = 0;
      final frames = rig.run(
        5,
        (t) => _g(t, (k++).isEven ? 0.004 : -0.004, _rest + 0.003),
      );
      expect(frames.every((o) => o == Offset.zero), isTrue);
      expect(rig.model.settled, isTrue);
    });

    test('shakes and free fall are not read as tilt', () {
      final rig = _Rig()..run(0.5, _held);
      final shake = rig.run(
        1,
        (t) => GlassMotionSample(time: t, ax: 2, ay: 2, az: 2),
      );
      final fall = rig.run(
        1,
        (t) => GlassMotionSample(time: t, ax: 0, ay: 0, az: 0),
      );
      expect([...shake, ...fall].every((o) => o == Offset.zero), isTrue);
    });

    test('output never leaves the unit square', () {
      final rig = _Rig()..run(0.5, _held);
      final all = <Offset>[
        ...rig.run(3, (t) => _g(t, 0.95, 0.1)),
        ...rig.run(3, (t) => _g(t, -0.5, -0.8, gx: 10, gy: 10, gz: 10)),
        ...rig.run(3, (t) => _g(t, 0, _rest, gx: 99, gy: -99, gz: 99)),
      ];
      for (final o in all) {
        expect(o.dx.isFinite && o.dy.isFinite, isTrue);
        expect(o.dx.abs(), lessThanOrEqualTo(1));
        expect(o.dy.abs(), lessThanOrEqualTo(1));
      }
      expect(all.any((o) => o.dx.abs() == 1 || o.dy.abs() == 1), isTrue);
    });

    test('the result does not depend on the frame rate', () {
      Offset at(int fps) {
        final rig = _Rig(fps: fps)..run(0.5, _held);
        return rig.run(1, (t) => _g(t, 0.2, _rest, gy: 0.5)).last;
      }

      expect((at(30) - at(120)).distance, lessThan(0.03));
      expect((at(60) - at(120)).distance, lessThan(0.02));
    });

    test('a long gap reseeds the baseline instead of jumping', () {
      final model = GlassMotionModel();
      for (var i = 0; i < 10; i++) {
        model.ingest(_held(i / 30));
      }
      model.ingest(_g(5, 0.3, _rest));
      expect(model.settled, isTrue);
      expect(model.offset, Offset.zero);
      for (var i = 1; i <= 30; i++) {
        model.ingest(_g(5 + i / 30, 0.3, _rest));
        model.advance(1 / 30);
        expect(model.offset, Offset.zero);
      }
    });

    test('the first free-fall sample after reset leaves the glass neutral', () {
      final rig = _Rig()..run(0.5, _held);
      rig.run(1, (t) => _g(t, 0.3, _rest + 0.2));
      expect(rig.model.offset, isNot(Offset.zero));
      rig.model.reset();
      expect(rig.model.offset, Offset.zero);
      expect(rig.model.settled, isTrue);
      rig.model.ingest(
        GlassMotionSample(time: rig.t, ax: 0, ay: 0, az: 0, gy: 3),
      );
      rig.model.advance(1 / 60);
      expect(rig.model.offset, Offset.zero);
      expect(rig.model.settled, isTrue);

      final after = rig.run(1, (t) => _g(t, -0.3, 0.1));
      expect(after.every((o) => o == Offset.zero), isTrue);
    });

    test('a shake after a sample gap does not restore the previous tilt', () {
      final rig = _Rig()..run(0.5, _held);
      rig.run(1, (t) => _g(t, 0.3, _rest + 0.2));
      expect(rig.model.offset, isNot(Offset.zero));

      rig.model.ingest(
        GlassMotionSample(time: rig.t + 5, ax: 2, ay: 2, az: 2, gy: 3),
      );
      expect(rig.model.settled, isFalse); // Publish the change to neutral.
      rig.model.advance(1 / 60);
      expect(rig.model.offset, Offset.zero);
      expect(rig.model.settled, isTrue);
    });

    test('gyro without a gravity reading is ignored', () {
      final model = GlassMotionModel()
        ..ingest(
          const GlassMotionSample(
            time: 0,
            ax: 0,
            ay: 0,
            az: 0,
            gx: 5,
            gy: 5,
            gz: 5,
          ),
        );
      model.advance(1 / 60);
      expect(model.offset, Offset.zero);
      expect(model.settled, isTrue);
    });
  });

  group('GlassMotionSample.tryParse', () {
    test('reads the seven-double wire format', () {
      final s = GlassMotionSample.tryParse(
        Float64List.fromList([1.5, 0, 0.5, 1, 2, 3, 4]),
      );
      expect(s, isNotNull);
      expect(
        [s!.time, s.ax, s.ay, s.az, s.gx, s.gy, s.gz],
        [1.5, 0, 0.5, 1, 2, 3, 4],
      );
    });

    test('rejects anything else', () {
      expect(GlassMotionSample.tryParse(null), isNull);
      expect(GlassMotionSample.tryParse('x'), isNull);
      expect(GlassMotionSample.tryParse(<dynamic>[1, 2, 3]), isNull);
      expect(
        GlassMotionSample.tryParse(<dynamic>[1, 2, 3, 4, 5, 6, 7, 8]),
        isNull,
      );
      expect(
        GlassMotionSample.tryParse(<dynamic>[1, 2, 3, 4, 5, 6, 'z']),
        isNull,
      );
      expect(
        GlassMotionSample.tryParse(<double>[1, 2, 3, double.nan, 5, 6, 7]),
        isNull,
      );
      expect(
        GlassMotionSample.tryParse(<double>[1, 2, 3, 4, 5, double.infinity, 7]),
        isNull,
      );
    });
  });

  group('GlassMotionBuilder', () {
    const channel = EventChannel('kz.gradusy24.app/glass_motion');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late int opened;
    late int cancelled;
    late Offset seen;
    late int builds;
    double t = 0;

    setUp(() {
      opened = 0;
      cancelled = 0;
      builds = 0;
      seen = Offset.zero;
      t = 0;
      messenger.setMockMethodCallHandler(
        MethodChannel(channel.name, channel.codec),
        (call) async {
          switch (call.method) {
            case 'listen':
              opened++;
            case 'cancel':
              cancelled++;
            default:
              throw StateError('Unexpected motion operation: ${call.method}');
          }
          return null;
        },
      );
    });

    Widget probe() => GlassMotionBuilder(
      builder: (context, offset) {
        builds++;
        seen = offset;
        return const SizedBox();
      },
    );

    Widget app(
      Widget child, {
      bool disableAnimations = false,
      bool highContrast = false,
      bool tickers = true,
    }) => MediaQuery(
      data: MediaQueryData(
        disableAnimations: disableAnimations,
        highContrast: highContrast,
      ),
      child: TickerMode(enabled: tickers, child: child),
    );

    void send(double ux, double uy, {double gx = 0, double gy = 0}) {
      t += 1 / 30;
      final s = _g(t, ux, uy, gx: gx, gy: gy);
      final bytes = channel.codec.encodeSuccessEnvelope(
        Float64List.fromList([s.time, s.ax, s.ay, s.az, s.gx, s.gy, s.gz]),
      );
      unawaited(messenger.handlePlatformMessage(channel.name, bytes, null));
    }

    Future<void> feed(
      WidgetTester tester,
      double seconds,
      double ux,
      double uy, {
      double gx = 0,
      double gy = 0,
    }) async {
      for (var i = 0; i < (seconds * 30).round(); i++) {
        send(ux, uy, gx: gx, gy: gy);
        await tester.pump(const Duration(milliseconds: 33));
      }
    }

    testWidgets('stays neutral and schedules no frames without sensors', (
      tester,
    ) async {
      await tester.pumpWidget(app(probe()));
      expect(opened, 1);
      await tester.pump(const Duration(seconds: 1));
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeErrorEnvelope(code: 'no-sensor'),
        null,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(seen, Offset.zero);
      expect(tester.binding.hasScheduledFrame, isFalse);
      final before = builds;
      await tester.pump(const Duration(seconds: 2));
      expect(builds, before);
    });

    testWidgets('tilting the phone moves the glass, then it rests', (
      tester,
    ) async {
      await tester.pumpWidget(app(probe()));
      await feed(tester, 0.5, 0, _rest);
      expect(seen, Offset.zero);
      await feed(tester, 1, 0.2, _rest);
      expect(seen.dx, greaterThan(0.3));
      expect(seen.dy.abs(), lessThan(0.01));

      // Motion advances on a 30 Hz timer, not on frame callbacks, so
      // pumpAndSettle could stop between two updates; give it time instead.
      await tester.pump(const Duration(seconds: 4));
      final resting = seen;
      expect(tester.binding.hasScheduledFrame, isFalse);
      final before = builds;
      await tester.pump(const Duration(seconds: 2));
      expect(builds, before);
      expect(seen, resting);
    });

    testWidgets('gyro swings the glass and it fades back', (tester) async {
      await tester.pumpWidget(app(probe()));
      await feed(tester, 0.5, 0, _rest);
      var peak = 0.0;
      for (var i = 0; i < 9; i++) {
        send(0, _rest, gy: 3);
        await tester.pump(const Duration(milliseconds: 33));
        peak = math.max(peak, seen.dx);
      }
      expect(peak, greaterThan(0.05));
      await feed(tester, 0.2, 0, _rest);
      await tester.pump(const Duration(seconds: 4));
      expect(seen, Offset.zero);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('all builders share one native subscription', (tester) async {
      await tester.pumpWidget(app(Column(children: [probe(), probe()])));
      expect(opened, 1);

      await tester.pumpWidget(app(Column(children: [probe()])));
      expect(cancelled, 0);

      await tester.pumpWidget(app(const SizedBox()));
      expect(cancelled, 1);
      expect(opened, 1);
    });

    testWidgets('leaves the sensors when not resumed and rebases on resume', (
      tester,
    ) async {
      await tester.pumpWidget(app(probe()));
      await feed(tester, 0.5, 0, _rest);
      await feed(tester, 1, 0.2, _rest);
      expect(seen.dx, greaterThan(0.3));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(cancelled, 1);
      expect(seen, Offset.zero);
      expect(tester.binding.hasScheduledFrame, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(opened, 2);
      // The phone is now held at a new angle: that is simply neutral.
      await feed(tester, 1, 0.4, 0.1);
      expect(seen, Offset.zero);
      await feed(tester, 1, -0.2, 0.1);
      expect(seen.dx, lessThan(-0.2));
    });

    testWidgets('reduced motion and high contrast keep it static', (
      tester,
    ) async {
      await tester.pumpWidget(app(probe(), disableAnimations: true));
      expect(opened, 0);
      await tester.pumpWidget(app(probe(), highContrast: true));
      expect(opened, 0);
      expect(seen, Offset.zero);

      await tester.pumpWidget(app(probe()));
      expect(opened, 1);
      await feed(tester, 0.5, 0, _rest);
      await feed(tester, 1, 0.2, _rest);
      expect(seen.dx, greaterThan(0.3));

      await tester.pumpWidget(app(probe(), disableAnimations: true));
      expect(cancelled, 1);
      expect(seen, Offset.zero);
    });

    testWidgets('muted tickers (covered route) release the sensors', (
      tester,
    ) async {
      await tester.pumpWidget(app(probe(), tickers: false));
      expect(opened, 0);
      await tester.pumpWidget(app(probe()));
      expect(opened, 1);
      await feed(tester, 0.5, 0, _rest);
      await feed(tester, 1, 0.2, _rest);
      await tester.pumpWidget(app(probe(), tickers: false));
      expect(cancelled, 1);
      expect(seen, Offset.zero);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('non-mobile platforms never subscribe', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await tester.pumpWidget(app(probe()));
        expect(opened, 0);
        expect(seen, Offset.zero);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('disposing stops listening and ticking', (tester) async {
      await tester.pumpWidget(app(probe()));
      await feed(tester, 0.5, 0, _rest);
      await feed(tester, 0.3, 0.2, _rest); // mid-motion, ticker running
      await tester.pumpWidget(app(const SizedBox()));
      expect(cancelled, 1);
      send(0.3, _rest);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('moves the glass at most 30 times a second', (tester) async {
      await tester.pumpWidget(app(probe()));
      await feed(tester, 0.5, 0, _rest);
      final before = builds;
      // 120 Hz frames while a strong tilt keeps the spring moving for 1 s.
      for (var i = 0; i < 30; i++) {
        send(0.3, _rest);
        for (var f = 0; f < 4; f++) {
          await tester.pump(const Duration(microseconds: 8333));
        }
      }
      expect(seen.dx, greaterThan(0.3));
      expect(builds - before, inInclusiveRange(20, 32));
    });

    testWidgets('holds still while hold is on, then catches up', (
      tester,
    ) async {
      final hold = ValueNotifier(false);
      addTearDown(hold.dispose);
      await tester.pumpWidget(
        app(
          GlassMotionBuilder(
            hold: hold,
            builder: (context, offset) {
              builds++;
              seen = offset;
              return const SizedBox();
            },
          ),
        ),
      );
      await feed(tester, 0.5, 0, _rest);
      hold.value = true;
      await tester.pump();
      final before = builds;
      await feed(tester, 1, 0.2, _rest);
      expect(seen, Offset.zero);
      expect(builds, before);
      expect(tester.binding.hasScheduledFrame, isFalse);

      hold.value = false;
      await feed(tester, 1, 0.2, _rest);
      expect(seen.dx, greaterThan(0.3));
    });
  });
}
