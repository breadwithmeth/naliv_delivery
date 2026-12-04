package kz.gradusy24.app

import android.app.Activity
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Surface
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.window.SplashScreenView
import androidx.annotation.NonNull
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs

class MainActivity : FlutterActivity() {
  private var launchChannel: MethodChannel? = null
  private var errorReportingChannel: MethodChannel? = null
  private var motionChannel: EventChannel? = null
  private var motionStream: GlassMotionStream? = null
  private var activityResumed = false
  private var windowWaiter: MethodChannel.Result? = null
  private var flutterUiDisplayed = false
  private var entranceReady = false
  private var fallbackScheduled = false
  private var waitingForDraw = false

  private val entranceFallback = Runnable {
    // An already-visible window may not get an enter-complete callback on relaunch.
    entranceReady = true
    awaitVisibleDraw()
  }
  private val afterDraw = Runnable(::onVisibleWindowDrawn)
  private val visibleDrawListener = ViewTreeObserver.OnDrawListener {
    val decor = window.decorView
    if (!hasSplashOverlay(decor)) decor.postOnAnimation(afterDraw)
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val fallbackNavigationBarColor = window.navigationBarColor
    WindowCompat.enableEdgeToEdge(window)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      window.isNavigationBarContrastEnforced = true
    } else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
      // These versions cannot draw dark navigation buttons over light content.
      window.navigationBarColor = fallbackNavigationBarColor
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      splashScreen.setOnExitAnimationListener { splash ->
        splash.remove()
        awaitVisibleDraw()
      }
    }
  }

  override fun onResume() {
    super.onResume()
    activityResumed = true
    motionStream?.setForeground(true)
  }

  override fun onPause() {
    activityResumed = false
    motionStream?.setForeground(false)
    super.onPause()
  }

  override fun onPostResume() {
    super.onPostResume()
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
      // Flutter restores legacy visibility flags here; reapply the inset flags.
      WindowCompat.setDecorFitsSystemWindows(window, false)
    }
  }

  override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    errorReportingChannel = AndroidErrorReporting.attach(
      applicationContext, flutterEngine.dartExecutor.binaryMessenger
    )
    launchChannel = MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger, "kz.gradusy24.app/launch"
    ).also { channel ->
      channel.setMethodCallHandler { call, result ->
        when {
          call.method != "waitForVisibleWindow" -> result.notImplemented()
          windowWaiter != null -> result.error("launch_wait_pending", null, null)
          else -> {
            windowWaiter = result
            fallbackScheduled = false
            awaitVisibleDraw()
          }
        }
      }
    }
    val stream = GlassMotionStream(this, activityResumed)
    motionStream = stream
    motionChannel = EventChannel(
      flutterEngine.dartExecutor.binaryMessenger, "kz.gradusy24.app/glass_motion"
    ).also { it.setStreamHandler(stream) }
  }

  override fun onFlutterUiDisplayed() {
    super.onFlutterUiDisplayed()
    flutterUiDisplayed = true
    awaitVisibleDraw()
  }

  override fun onFlutterUiNoLongerDisplayed() {
    super.onFlutterUiNoLongerDisplayed()
    flutterUiDisplayed = false
  }

  override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    if (hasFocus) awaitVisibleDraw()
  }

  override fun onEnterAnimationComplete() {
    super.onEnterAnimationComplete()
    entranceReady = true
    window.peekDecorView()?.removeCallbacks(entranceFallback)
    awaitVisibleDraw()
  }

  private fun awaitVisibleDraw() {
    if (windowWaiter == null) return
    val decor = window.decorView
    if (!canSeeFlutter(decor)) return
    if (!entranceReady) {
      if (!fallbackScheduled) {
        fallbackScheduled = true
        decor.postDelayed(entranceFallback, 3_000L)
      }
      return
    }
    if (waitingForDraw || hasSplashOverlay(decor)) return

    // Flutter can raster before the Android window draws. Wait for a window draw after
    // the entrance/exit signals; window focus alone can precede splash removal.
    waitingForDraw = true
    decor.viewTreeObserver.addOnDrawListener(visibleDrawListener)
    decor.invalidate()
  }

  private fun onVisibleWindowDrawn() {
    val decor = window.decorView
    stopWaitingForDraw(decor)
    val result = windowWaiter ?: return
    if (!canSeeFlutter(decor) || hasSplashOverlay(decor)) return

    windowWaiter = null
    result.success(null)
  }

  private fun canSeeFlutter(decor: View): Boolean =
    flutterUiDisplayed && decor.hasWindowFocus() && decor.windowVisibility == View.VISIBLE

  private fun hasSplashOverlay(decor: View): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || decor !is ViewGroup) return false
    // The platform attaches the transferred splash to the decor before the exit callback.
    for (index in 0 until decor.childCount) {
      if (decor.getChildAt(index) is SplashScreenView) return true
    }
    return false
  }

  private fun stopWaitingForDraw(decor: View) {
    if (!waitingForDraw) return
    val observer = decor.viewTreeObserver
    if (observer.isAlive) observer.removeOnDrawListener(visibleDrawListener)
    decor.removeCallbacks(afterDraw)
    waitingForDraw = false
  }

  override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
    motionChannel?.setStreamHandler(null)
    motionChannel = null
    motionStream?.dispose()
    motionStream = null
    launchChannel?.setMethodCallHandler(null)
    launchChannel = null
    errorReportingChannel?.setMethodCallHandler(null)
    errorReportingChannel = null
    window.peekDecorView()?.let { decor ->
      decor.removeCallbacks(entranceFallback)
      stopWaitingForDraw(decor)
    }
    windowWaiter?.error("launch_window_detached", null, null)
    windowWaiter = null
    super.cleanUpFlutterEngine(flutterEngine)
  }

  override fun onDestroy() {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      splashScreen.clearOnExitAnimationListener()
    }
    super.onDestroy()
  }
}

/**
 * Streams `[monotonicSeconds, ax, ay, az, gx, gy, gz]` (g and rad/s, current
 * screen axes) at most ~30 Hz while a Dart listener exists and the
 * activity is resumed, and at ~5 Hz once the phone has rested (see
 * [GlassMotionRate]). Sensors are read in place: no permissions, no threads;
 * callbacks arrive on the main looper, which is also what EventSink requires.
 */
internal class GlassMotionStream(
  private val activity: Activity,
  private var foreground: Boolean,
) : EventChannel.StreamHandler, SensorEventListener {
  private val sensors = activity.getSystemService(Context.SENSOR_SERVICE) as SensorManager
  private val accelerometer = sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
  private val gyroscope = sensors.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
  private val handler = Handler(Looper.getMainLooper())
  private val values = DoubleArray(7)
  private var sink: EventChannel.EventSink? = null
  private var running = false
  private var lastEmitNanos = 0L
  private var gyroNanos = 0L
  private var gyroX = 0.0
  private var gyroY = 0.0
  private var gyroZ = 0.0
  private val rate = GlassMotionRate()
  private val applyRate = Runnable {
    if (!running) return@Runnable
    sensors.unregisterListener(this)
    register()
  }

  override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
    sink = events
    update()
  }

  override fun onCancel(arguments: Any?) {
    sink = null
    update()
  }

  fun setForeground(value: Boolean) {
    foreground = value
    update()
  }

  fun dispose() {
    sink = null
    update()
  }

  private fun update() {
    val shouldRun = sink != null && foreground && accelerometer != null
    if (shouldRun == running) return
    running = shouldRun
    if (shouldRun) {
      lastEmitNanos = 0L
      gyroNanos = 0L
      rate.reset()
      register()
    } else {
      handler.removeCallbacks(applyRate)
      sensors.unregisterListener(this)
    }
  }

  // The rate is a hint: Android may keep delivering at another client's
  // faster rate, so resting mode also decimates in onSensorChanged and lets
  // the hardware batch events to wake the app less often.
  private fun register() {
    val period = if (rate.fast) SAMPLING_PERIOD_US else REST_PERIOD_US
    val latency = if (rate.fast) 0 else REST_BATCH_US
    sensors.registerListener(this, accelerometer, period, latency, handler)
    gyroscope?.let { sensors.registerListener(this, it, period, latency, handler) }
  }

  override fun onSensorChanged(event: SensorEvent) {
    if (!running) return
    val out = sink ?: return
    val v = event.values
    when (event.sensor.type) {
      Sensor.TYPE_GYROSCOPE -> {
        gyroX = v[0].toDouble()
        gyroY = v[1].toDouble()
        gyroZ = v[2].toDouble()
        gyroNanos = event.timestamp
        if (rate.onGyro(event.timestamp, gyroX, gyroY, gyroZ)) handler.post(applyRate)
      }
      Sensor.TYPE_ACCELEROMETER -> {
        val now = event.timestamp
        val g = SensorManager.GRAVITY_EARTH.toDouble()
        if (rate.onAccel(now, v[0] / g, v[1] / g, v[2] / g)) handler.post(applyRate)
        val interval = if (rate.fast) MIN_INTERVAL_NANOS else REST_INTERVAL_NANOS
        if (lastEmitNanos != 0L && now - lastEmitNanos < interval) return
        val rotation = activity.window.decorView.display?.rotation ?: return
        lastEmitNanos = now
        val gyroFresh = gyroNanos != 0L && abs(now - gyroNanos) <= GYRO_STALE_NANOS
        values[0] = now / 1e9
        writeScreenVector(1, rotation, v[0] / g, v[1] / g, v[2] / g)
        if (gyroFresh) {
          writeScreenVector(4, rotation, gyroX, gyroY, gyroZ)
        } else {
          values[4] = 0.0
          values[5] = 0.0
          values[6] = 0.0
        }
        out.success(values)
      }
    }
  }

  // Sensors keep the natural device axes, even for a portrait-only activity
  // on a landscape-native tablet. Apply the display rotation to both vectors:
  // ROTATION_90 means the device turned CCW, so screen right is device -Y.
  private fun writeScreenVector(index: Int, rotation: Int, x: Double, y: Double, z: Double) {
    when (rotation) {
      Surface.ROTATION_90 -> {
        values[index] = -y
        values[index + 1] = x
      }
      Surface.ROTATION_180 -> {
        values[index] = -x
        values[index + 1] = -y
      }
      Surface.ROTATION_270 -> {
        values[index] = y
        values[index + 1] = -x
      }
      else -> {
        values[index] = x
        values[index + 1] = y
      }
    }
    values[index + 2] = z
  }

  override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit

  private companion object {
    const val SAMPLING_PERIOD_US = 33_000
    const val REST_PERIOD_US = 200_000
    const val REST_BATCH_US = 400_000
    const val MIN_INTERVAL_NANOS = 30_000_000L
    const val REST_INTERVAL_NANOS = 190_000_000L
    const val GYRO_STALE_NANOS = 250_000_000L
  }
}
