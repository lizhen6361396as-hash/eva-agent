import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/launch/custom_launch.dart';
import 'package:dsh_app/launch/launch_state.dart';
import 'package:dsh_app/state/eva_ui_state.dart' show evaUiBuild;
import 'package:dsh_app/ui/launch/launch_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../launch/support.dart' show FakeLaunchChannel;

Future<LaunchController> _cold({required bool dark, CustomLaunch? stored}) async {
  SharedPreferences.setMockInitialValues({if (stored != null) CustomLaunch.prefsKey: jsonEncode(stored.toJson())});
  final channel = FakeLaunchChannel(
    answer: {'active': true, 'sdk': 37, 'systemSplash': true, 'dark': dark, 'background': 0xff111111, 'iconPx': 96},
  );
  final launch = (await LaunchController.begin(channel: channel, screen: const Size(480, 1066)))!;
  final loaded = Completer<void>();
  void check() {
    if (!loaded.isCompleted && (launch.media != null || launch.mediaFailed)) loaded.complete();
  }

  launch.addListener(check);
  check();
  await loaded.future.timeout(const Duration(seconds: 10));
  launch.removeListener(check);
  expect(launch.mediaFailed, isFalse);
  return launch;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final dark in [false, true]) {
    testWidgets('cold launch draws the ${dark ? "command" : "archive"} animation after handover', (tester) async {
      final launch = (await tester.runAsync(() => _cold(dark: dark)))!;
      expect(launch.custom!.path, dark ? 'assets/eva/eva-splash-command.gif' : 'assets/eva/eva-splash-archive.gif');
      await tester.pumpWidget(const MaterialApp(home: LaunchLayer()));
      launch.ready();
      expect(launch.phase, LaunchPhase.cover);
      await launch.handOver(null, removed: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(launch.phase, LaunchPhase.playing);
      expect(tester.widget<CustomLaunchView>(find.byType(CustomLaunchView)).media, same(launch.media));
      expect(find.byKey(LaunchOverlay.whaleKey), findsNothing);
      await tester.tap(find.byKey(LaunchOverlay.skipKey));
      await tester.pumpAndSettle();
      expect(LaunchController.active.value, isNull);
    }, skip: !evaUiBuild);
  }

  testWidgets('upgrade respects explicit media, off returns to the new default', (tester) async {
    final file = File('assets/eva/eva-splash-archive.gif').absolute;
    final choice = CustomLaunch(kind: LaunchMediaKind.animation, path: file.path, width: 480, height: 1066);
    for (final on in [true, false]) {
      final launch = (await tester.runAsync(() => _cold(dark: true, stored: choice.copyWith(on: on))))!;
      expect(launch.custom!.path, on ? file.path : 'assets/eva/eva-splash-command.gif');
      launch.gone();
      await tester.pump();
    }
  }, skip: !evaUiBuild);

  test('warm launch does not create an overlay', () async {
    SharedPreferences.setMockInitialValues({});
    final launch = await LaunchController.begin(channel: FakeLaunchChannel(answer: {'active': false}));
    expect(launch, isNull);
    expect(LaunchController.active.value, isNull);
  });
}
