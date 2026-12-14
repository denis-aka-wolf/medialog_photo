import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:medialog_photo/main.dart';

void main() {
  testWidgets('defaults to light and restores the selected theme', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(const MedialogPhotoApp(launchConfig: AppLaunchConfig()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Медиалог Фото'), findsOneWidget);
    expect(find.text('Сделать фото'), findsOneWidget);
    expect(find.text('КОРРЕКЦИЯ'), findsOneWidget);
    expect(
      Theme.of(tester.element(find.text('Медиалог Фото'))).brightness,
      Brightness.light,
    );

    await tester.tap(find.byTooltip('Переключить на тёмную тему'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      Theme.of(tester.element(find.text('Медиалог Фото'))).brightness,
      Brightness.dark,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const MedialogPhotoApp(launchConfig: AppLaunchConfig()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      Theme.of(tester.element(find.text('Медиалог Фото'))).brightness,
      Brightness.dark,
    );
  });
}
