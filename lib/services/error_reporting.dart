import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'telemetry_consent_service.dart';

void configureErrorReporting(
  SentryFlutterOptions options, {
  required String dsn,
  required String environment,
  required String release,
}) {
  options.dsn = dsn;
  options.environment = environment;
  options.release = release;
  options.traceLifecycle = SentryTraceLifecycle.static;
  options.tracesSampleRate = 0;
  options.enableAutoSessionTracking = false;
  options.sendDefaultPii = false;
  options.sendClientReports = false;
  options.beforeSend = (event, hint) =>
      TelemetryConsentService.cachedConsent ? event : null;
  options.beforeSendTransaction = (event, hint) => null;
  options.beforeSendLog = (log, hint) => null;
  options.beforeSendMetric = (metric, hint) => null;
  if (kIsWeb) {
    // Keep browser error reports behind the Dart consent hook.
    options.autoInitializeNativeSdk = false;
    options.transport = SentryOptions().transport;
  } else if (defaultTargetPlatform == TargetPlatform.android) {
    // The Flutter SDK's Android initializer unconditionally enables logs and
    // metrics. Start the native SDK only with our errors-only options.
    options.autoInitializeNativeSdk = false;
    options.addIntegration(_AndroidErrorReporting());
  }
}

class _AndroidErrorReporting extends Integration<SentryFlutterOptions> {
  static const _channel = MethodChannel('kz.gradusy24.app/error_reporting');
  bool _closeRequired = false;

  @override
  Future<void> call(Hub hub, SentryFlutterOptions options) async {
    _closeRequired = true;
    try {
      await _channel.invokeMethod<void>('start', {
        'dsn': options.dsn,
        'environment': options.environment,
        'release': options.release,
      });
    } on MissingPluginException {
      _closeRequired = false;
      debugPrint('Android error reporting channel unavailable.');
    } on PlatformException catch (error) {
      debugPrint('Android error reporting could not start: ${error.code}');
    }
  }

  @override
  Future<void> close() async {
    if (_closeRequired) await _channel.invokeMethod<void>('stop');
  }
}
