import 'package:dsh_app/ui/eva/eva_hive_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EvaHiveLogoWall', () {
    test('uses black in light mode and red in dark mode', () {
      final light = evaHiveLogoColors(isDark: false);
      final dark = evaHiveLogoColors(isDark: true);

      expect(light.primary, const Color(0xFF17191E));
      expect(light.accent, const Color(0xFF17191E));
      expect(dark.primary, const Color(0xFFE0281E));
      expect(dark.accent, const Color(0xFFCB190F));
    });

    testWidgets('tints NERV emblem black in light mode and red in dark mode', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EvaHiveLogoWall(isDark: false, enableMotion: false),
          ),
        ),
      );

      final lightImage = tester.widget<Image>(find.byType(Image));
      expect(lightImage.color, const Color(0xFF17191E));
      expect(lightImage.colorBlendMode, BlendMode.srcIn);
      final lightTitle = tester.widget<Text>(find.text('NERV ONLY'));
      expect(lightTitle.style?.color, const Color(0xFF17191E));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EvaHiveLogoWall(isDark: true, enableMotion: false),
          ),
        ),
      );

      final darkImage = tester.widget<Image>(find.byType(Image));
      expect(darkImage.color, const Color(0xFFE0281E));
      expect(darkImage.colorBlendMode, BlendMode.srcIn);
      final darkTitle = tester.widget<Text>(find.text('NERV ONLY'));
      expect(darkTitle.style?.color, const Color(0xFFE0281E));
    });
  });
}
