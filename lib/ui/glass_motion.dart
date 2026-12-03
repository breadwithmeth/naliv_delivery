import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// One motion reading from the native `glass_motion` event channel.
///
/// Wire format: seven doubles `[monotonicSeconds, ax, ay, az, gx, gy, gz]`.
/// Acceleration is in g with the Android convention (a stationary screen
/// facing up reads `+z`), the gyroscope in rad/s (right-hand rule), both in
/// the screen's axes (`x` right, `y` up, `z` out of the screen).
/// Accelerometer-only devices send zero gyro values.
@immutable
class GlassMotionSample {
  const GlassMotionSample({
    required this.time,
    required this.ax,
    required this.ay,
    required this.az,
    this.gx = 0,
    this.gy = 0,
    this.gz = 0,
  });

  final double time;
  final double ax;
  final double ay;
  final double az;
  final double gx;
  final double gy;
  final double gz;

  /// Decodes a channel event, or null when it is not a finite 7-number list.
  static GlassMotionSample? tryParse(Object? event) {
    if (event is! List<double> || event.length != 7) return null;
    for (var i = 0; i < event.length; i++) {
      if (!event[i].isFinite) return null;
    }
    return GlassMotionSample(
      time: event[0],
      ax: event[1],
      ay: event[2],
      az: event[3],
      gx: event[4],
      gy: event[5],
      gz: event[6],
    );
  }
}

/// Turns device motion into a damped, dimensionless glass offset.
///
/// * The accelerometer gives the direction of gravity in screen space
///   (`x` right, `y` down). The initial grip defines neutral. Holding a new
///   angle holds the reflection in place, without a continuously running ticker.
/// * The gyroscope contributes a transient velocity: the rate at which the
///   rotation is swinging gravity across the screen. It leads the motion and
///   fades as soon as the rotation stops.
/// * A dt-based damped spring chases the tilt target, so the glass moves
///   with inertia, overshoots slightly and settles. Once at rest the model
///   reports [settled] and needs no further [advance] calls.
///
/// Output [offset] is clamped to the unit square; `+x` when gravity pulls
/// towards the screen's right edge, `+y` towards its bottom edge.
class GlassMotionModel {
  /// Gravity fraction (sin of the tilt angle) that maps to a full offset of 1.
  static const double fullTilt = 0.35;

  /// Share of the full offset a gyro-reported rotation leads the glass by.
  static const double gyroLead = 0.3;

  // Samples outside this |a| (in g) are shakes or free fall, not gravity.
  static const double _minG = 0.7;
  static const double _maxG = 1.3;

  // Coarse noise rejection: ignore tilt changes below ~0.7 degrees and
  // rotation below ~2.3 degrees per second.
  static const double _tiltDeadband = 0.012;
  static const double _gyroDeadband = 0.04;
  static const double _gyroMax = 10;

  static const double _accelTau = 0.10;
  static const double _gyroStale = 0.1;
  static const double _gap = 1;
  static const double _minSampleDt = 1 / 120;
  static const double _maxSampleDt = 0.2;

  // Underdamped spring: ~1.8 Hz, damping ratio 0.5.
  static const double _omega = 2 * math.pi * 1.8;
  static const double _stiffness = _omega * _omega;
  static const double _damping = 2 * 0.5 * _omega;
  static const double _maxStep = 1 / 120;
  static const double _maxFrameDt = 1 / 15;
  static const double _restPosition = 0.002;
  static const double _restVelocity = 0.02;

  double _x = 0;
  double _y = 0;
  double _vx = 0;
  double _vy = 0;
  double _targetX = 0;
  double _targetY = 0;
  double _driveX = 0;
  double _driveY = 0;
  double _sinceSample = 0;

  bool _seeded = false;
  double _fx = 0;
  double _fy = 0;
  double _bx = 0;
  double _by = 0;
  // Latest unit specific-force vector, used to project gyro onto gravity.
  bool _hasGravity = false;
  double _nx = 0;
  double _ny = 0;
  double _nz = 0;
  double? _lastTime;

  bool _settled = true;

  Offset get offset => Offset(_x, _y);

  /// True when [advance] would change nothing until the next sample.
  bool get settled => _settled;

  /// Back to neutral, forgetting the gravity baseline.
  void reset() {
    _x = _y = _vx = _vy = 0;
    _targetX = _targetY = 0;
    _driveX = _driveY = 0;
    _sinceSample = 0;
    _seeded = false;
    _fx = _fy = _bx = _by = 0;
    _hasGravity = false;
    _lastTime = null;
    _settled = true;
  }

  void ingest(GlassMotionSample s) {
    var dt = 0.0;
    final last = _lastTime;
    if (last != null) {
      dt = s.time - last;
      if (dt < 0 || dt > _gap) {
        final wasNeutral = _x == 0 && _y == 0;
        reset();
        _settled = wasNeutral; // otherwise publish the new neutral pose
      }
    }
    _lastTime = s.time;

    final m = math.sqrt(s.ax * s.ax + s.ay * s.ay + s.az * s.az);
    if (m >= _minG && m <= _maxG) {
      final ux = -s.ax / m;
      final uy = s.ay / m;
      if (!_seeded) {
        _fx = _bx = ux;
        _fy = _by = uy;
        _seeded = true;
      } else {
        final h = math.min(math.max(dt, _minSampleDt), _maxSampleDt);
        final f = 1 - math.exp(-h / _accelTau);
        _fx += (ux - _fx) * f;
        _fy += (uy - _fy) * f;
      }
      _nx = s.ax / m;
      _ny = s.ay / m;
      _nz = s.az / m;
      _hasGravity = true;
    }

    final tx = _unit(_deadband(_fx - _bx, _tiltDeadband) / fullTilt);
    final ty = _unit(_deadband(_fy - _by, _tiltDeadband) / fullTilt);
    // Hysteresis also at non-neutral angles: a stationary sensor's noise must
    // not repaint the optical layer at its sample rate.
    if ((tx - _targetX).abs() > 0.008 ||
        (ty - _targetY).abs() > 0.008 ||
        (tx == 0 && _targetX != 0) ||
        (ty == 0 && _targetY != 0)) {
      _targetX = tx;
      _targetY = ty;
      _settled = false;
    }

    var dx = 0.0;
    var dy = 0.0;
    if (_hasGravity) {
      final wx = _gyro(s.gx);
      final wy = _gyro(s.gy);
      final wz = _gyro(s.gz);
      // d(gravity direction on screen)/dt = -omega x a, in screen axes.
      const scale = gyroLead / fullTilt;
      dx = (wy * _nz - wz * _ny) * scale;
      dy = (wx * _nz - wz * _nx) * scale;
    }
    _driveX = dx;
    _driveY = dy;
    _sinceSample = 0;
    if (dx != 0 || dy != 0) _settled = false;
  }

  /// Steps the spring by [dt] seconds (frame time, not sample time).
  void advance(double dt) {
    if (_settled || dt <= 0) return;
    _sinceSample += dt;
    if (_sinceSample > _gyroStale) _driveX = _driveY = 0;

    final frame = math.min(dt, _maxFrameDt);

    final steps = (frame / _maxStep).ceil();
    final h = frame / steps;
    for (var i = 0; i < steps; i++) {
      _vx += (_stiffness * (_targetX - _x) - _damping * _vx) * h;
      _vy += (_stiffness * (_targetY - _y) - _damping * _vy) * h;
      _x += (_vx + _driveX) * h;
      _y += (_vy + _driveY) * h;
    }
    if (_x.abs() > 1) {
      _x = _x.sign;
      if (_vx * _x > 0) _vx = 0;
    }
    if (_y.abs() > 1) {
      _y = _y.sign;
      if (_vy * _y > 0) _vy = 0;
    }

    if (_driveX == 0 &&
        _driveY == 0 &&
        (_targetX - _x).abs() < _restPosition &&
        (_targetY - _y).abs() < _restPosition &&
        _vx.abs() < _restVelocity &&
        _vy.abs() < _restVelocity) {
      _x = _targetX;
      _y = _targetY;
      _vx = _vy = 0;
      _settled = true;
    }
  }

  static double _unit(double v) => math.min(1.0, math.max(-1.0, v));

  static double _deadband(double v, double band) {
    final a = v.abs();
    return a <= band ? 0 : (a - band) * v.sign;
  }

  static double _gyro(double w) {
    final v = _deadband(w, _gyroDeadband);
    return math.min(_gyroMax, math.max(-_gyroMax, v));
  }
}

// EventChannel's broadcast controller starts native collection on the first
// listener and cancels it on the last. Reuse the stream across route changes.
final _motionEvents = const EventChannel(
  'kz.gradusy24.app/glass_motion',
).receiveBroadcastStream();

/// Builds with a damped, dimensionless device-tilt offset `(x, y)` in roughly
/// `-1..1`; `Offset.zero` is neutral.
///
/// Motion follows the phone's physical tilt (see [GlassMotionModel]) and is
/// delivered only to [builder], so wrap just the moving material in it. The
/// offset stays neutral, with no sensor subscription and no frames, when
/// the platform is not a phone, the app is not resumed, the route's tickers
/// are muted, or reduced motion / high contrast is on. Between movements the
/// widget schedules no frames at all.
class GlassMotionBuilder extends StatefulWidget {
  const GlassMotionBuilder({required this.builder, super.key});

  final Widget Function(BuildContext context, Offset offset) builder;

  @override
  State<GlassMotionBuilder> createState() => _GlassMotionBuilderState();
}

class _GlassMotionBuilderState extends State<GlassMotionBuilder>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final GlassMotionModel _model = GlassMotionModel();
  final ValueNotifier<Offset> _offset = ValueNotifier(Offset.zero);
  late final Ticker _ticker;
  StreamSubscription<dynamic>? _subscription;
  Duration _last = Duration.zero;
  bool _resumed = true;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    WidgetsBinding.instance.addObserver(this);
    _resumed = _isResumed(WidgetsBinding.instance.lifecycleState);
  }

  static bool _isResumed(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = _isResumed(state);
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  bool get _eligible =>
      _resumed &&
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) &&
      TickerMode.valuesOf(context).enabled &&
      !MediaQuery.disableAnimationsOf(context) &&
      !MediaQuery.highContrastOf(context);

  void _sync() {
    if (_eligible) {
      _subscription ??= _motionEvents.listen(
        (event) {
          final sample = GlassMotionSample.tryParse(event);
          if (sample != null) _onSample(sample);
        },
        onError: (Object error, StackTrace stack) {
          if (error is! PlatformException) {
            FlutterError.reportError(
              FlutterErrorDetails(exception: error, stack: stack),
            );
          }
          _resetPose();
        },
      );
      return;
    }
    unawaited(_subscription?.cancel());
    _subscription = null;
    _resetPose();
  }

  void _resetPose() {
    if (_ticker.isActive) _ticker.stop();
    _model.reset();
    if (_offset.value != Offset.zero) _offset.value = Offset.zero;
  }

  void _onSample(GlassMotionSample sample) {
    _model.ingest(sample);
    if (!_model.settled && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final dt =
        (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    _model.advance(dt);
    _offset.value = _model.offset;
    if (_model.settled) _ticker.stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    _ticker.dispose();
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Offset>(
      valueListenable: _offset,
      builder: (context, offset, _) => widget.builder(context, offset),
    );
  }
}
