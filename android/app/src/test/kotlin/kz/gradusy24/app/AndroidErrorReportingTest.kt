package kz.gradusy24.app

import io.sentry.android.core.SentryAndroidOptions
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidErrorReportingTest {
  @Test
  fun disablesLogsAndMetricsWithoutDisablingCrashReporting() {
    val options = SentryAndroidOptions().apply {
      logs.setEnabled(true)
      metrics.setEnabled(true)
      setEnableUncaughtExceptionHandler(true)
    }

    AndroidErrorReporting.configure(options)

    assertFalse(options.logs.isEnabled)
    assertFalse(options.metrics.isEnabled)
    assertTrue(options.isEnableUncaughtExceptionHandler)
  }
}
