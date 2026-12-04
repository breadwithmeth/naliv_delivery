package kz.gradusy24.app

import kotlin.math.sqrt

/**
 * Chooses the motion sensor rate for the glass highlight: full while the phone
 * moves, low once it has rested for [restNanos]. A resting phone on a table then
 * costs a few sensor wakeups a second instead of thirty; the first movement
 * switches back at once.
 *
 * Accelerometer values are in g, gyroscope values in rad/s, times in sensor
 * nanoseconds.
 */
internal class GlassMotionRate(
  private val restNanos: Long = 3_000_000_000L,
  private val accelThreshold: Double = 0.03,
  private val gyroThreshold: Double = 0.1,
) {
  /** Whether the sensors should run at full rate. */
  var fast = true
    private set

  private var hasReference = false
  private var refX = 0.0
  private var refY = 0.0
  private var refZ = 0.0
  private var lastMotion = 0L

  /** Back to full rate; the next accelerometer reading is the new reference. */
  fun reset() {
    fast = true
    hasReference = false
  }

  /** Returns true when [fast] changed. */
  fun onAccel(time: Long, x: Double, y: Double, z: Double): Boolean {
    val dx = x - refX
    val dy = y - refY
    val dz = z - refZ
    if (!hasReference || sqrt(dx * dx + dy * dy + dz * dz) > accelThreshold) {
      refX = x
      refY = y
      refZ = z
      hasReference = true
      lastMotion = time
    }
    return update(time)
  }

  /** Returns true when [fast] changed. */
  fun onGyro(time: Long, x: Double, y: Double, z: Double): Boolean {
    if (!hasReference) return false
    if (sqrt(x * x + y * y + z * z) > gyroThreshold) lastMotion = time
    return update(time)
  }

  private fun update(time: Long): Boolean {
    val wanted = time - lastMotion < restNanos
    if (wanted == fast) return false
    fast = wanted
    return true
  }
}
