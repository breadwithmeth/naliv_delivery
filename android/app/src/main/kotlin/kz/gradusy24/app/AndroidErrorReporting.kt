package kz.gradusy24.app

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.sentry.Sentry
import io.sentry.android.core.SentryAndroid
import io.sentry.android.core.SentryAndroidOptions

internal object AndroidErrorReporting {
  fun attach(context: Context, messenger: BinaryMessenger): MethodChannel =
    MethodChannel(messenger, "kz.gradusy24.app/error_reporting").also { channel ->
      channel.setMethodCallHandler { call, result ->
        when (call.method) {
          "start" -> {
            val dsn = requireNotNull(call.argument<String>("dsn"))
            SentryAndroid.init(context) { options ->
              options.dsn = dsn
              options.environment = call.argument<String>("environment")
              options.release = call.argument<String>("release")
              configure(options)
            }
            if (Sentry.isEnabled()) {
              result.success(null)
            } else {
              result.error("sentry_init_failed", null, null)
            }
          }
          "stop" -> {
            Sentry.close()
            result.success(null)
          }
          else -> result.notImplemented()
        }
      }
    }

  internal fun configure(options: SentryAndroidOptions) {
    options.logs.setEnabled(false)
    options.metrics.setEnabled(false)
    options.setEnableAutoSessionTracking(false)
    options.setSendDefaultPii(false)
    options.setSendClientReports(false)
    options.tracesSampleRate = 0.0
  }
}
