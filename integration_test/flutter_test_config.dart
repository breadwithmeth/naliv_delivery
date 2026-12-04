import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

import '../test/support/design_surfaces.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // The generated native launcher would otherwise install its own binding.
  _FixtureBinding();
  await testMain();
}

class _FixtureBinding extends IntegrationTestWidgetsFlutterBinding {
  @override
  Future<void> runTest(
    Future<void> Function() testBody,
    VoidCallback invariantTester, {
    String description = '',
    Duration? timeout,
  }) =>
      // Live frames and input re-enter the binding's test zone, not the zone
      // of the test body. Install the client before that zone is created.
      http.runWithClient(
        () => super.runTest(testBody, invariantTester, description: description),
        SurfaceFixtureClient.new,
      );
}
