import 'dart:io';

import 'package:dsh_app/launch/custom_launch.dart';
import 'package:dsh_app/state/launch_screen_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('adopt stores the incoming splash and removes the previous files', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('eva-splash-adopt-');
    addTearDown(() => dir.deleteSync(recursive: true));

    CustomLaunch launch(String name) {
      final file = File('${dir.path}/$name')..createSync();
      return CustomLaunch(kind: LaunchMediaKind.animation, path: file.path, width: 32, height: 64);
    }

    final old = launch('old.gif');
    final next = launch('next.gif');
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await container.read(customLaunchProvider.future);
    final controller = container.read(customLaunchProvider.notifier);

    expect(await controller.adopt(old), isTrue);
    expect(container.read(customLaunchProvider).value!.path, old.path);
    expect(container.read(customLaunchProvider).value!.on, isTrue);

    expect(await controller.adopt(next), isTrue);
    final applied = container.read(customLaunchProvider).value!;
    expect(applied.path, next.path);
    expect(applied.on, isTrue);
    expect(File(old.path).existsSync(), isFalse);
    expect(File(next.path).existsSync(), isTrue);

    final stored = await CustomLaunch.load();
    expect(stored?.path, next.path);
    expect(stored?.on, isTrue);
  });
}
