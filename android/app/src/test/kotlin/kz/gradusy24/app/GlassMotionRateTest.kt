package kz.gradusy24.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GlassMotionRateTest {
  private val second = 1_000_000_000L

  /** Feeds a still phone (face up, tiny noise) at 30 Hz from [from] for [seconds]. */
  private fun GlassMotionRate.still(from: Long, seconds: Double): List<Boolean> {
    val changes = mutableListOf<Boolean>()
    var t = from
    var k = 0
    while (t < from + (seconds * second).toLong()) {
      val noise = if (k++ % 2 == 0) 0.004 else -0.004
      if (onAccel(t, noise, 0.0, 1.0)) changes += fast
      if (onGyro(t, 0.01, -0.01, 0.0)) changes += fast
      t += second / 30
    }
    return changes
  }

  @Test
  fun startsFastAndSlowsDownAfterThreeStillSeconds() {
    val rate = GlassMotionRate()
    assertTrue(rate.fast)
    assertEquals(emptyList<Boolean>(), rate.still(0, 2.9))
    assertTrue(rate.fast)
    assertEquals(listOf(false), rate.still((2.9 * second).toLong(), 0.3))
    assertFalse(rate.fast)
  }

  @Test
  fun tiltWakesUpAtOnce() {
    val rate = GlassMotionRate()
    rate.still(0, 4.0)
    assertFalse(rate.fast)
    assertTrue(rate.onAccel(4 * second, 0.1, 0.0, 0.995))
    assertTrue(rate.fast)
  }

  @Test
  fun rotationWakesUpAtOnce() {
    val rate = GlassMotionRate()
    rate.still(0, 4.0)
    assertTrue(rate.onGyro(4 * second, 0.0, 0.5, 0.0))
    assertTrue(rate.fast)
  }

  @Test
  fun resetStartsFastWithANewReference() {
    val rate = GlassMotionRate()
    rate.still(0, 4.0)
    rate.reset()
    assertTrue(rate.fast)
    // The first reading after a reset is the new reference, not motion.
    assertFalse(rate.onAccel(10 * second, 0.5, 0.0, 0.866))
    assertTrue(rate.fast)
  }
}
