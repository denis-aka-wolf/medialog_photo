import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:medialog_photo/camera_service.dart';
import 'package:medialog_photo/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpFrames(WidgetTester tester, {int frames = 10}) async {
  for (var frame = 0; frame < frames; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('captures and saves JPEG plus patient XML', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('medialog-photo-widget-'),
    ))!;
    addTearDown(() async {
      await tester.runAsync(() => directory.delete(recursive: true));
    });

    await tester.pumpWidget(
      MedialogPhotoApp(
        launchConfig: AppLaunchConfig(
          patientId: 42,
          outputDirectory: directory.path,
        ),
        cameraGateway: FakeCameraGateway(),
      ),
    );
    await _pumpFrames(tester);

    await tester.tap(find.text('Сделать фото'));
    await _pumpFrames(tester);
    await tester.tap(find.text('Сохранить'));

    final files = await tester.runAsync(() async {
      // File writes use real asynchronous I/O, outside the widget test's
      // fake-async clock.
      for (var attempt = 0; attempt < 50; attempt++) {
        final current = await directory.list().toList();
        final names = current.whereType<File>().map((file) => file.path).toList();
        final hasJpeg = names.any((name) => name.endsWith('.jpg'));
        final hasXml = names.any((name) => name.endsWith('.xml'));
        if (current.length == 2 && hasJpeg && hasXml) return current;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return directory.list().toList();
    });
    // Wait until the temporary XML file has been renamed to its final .xml name,
    // then allow the save handler to update the interface.
    await _pumpFrames(tester, frames: 20);

    final visibleTexts = tester
        .widgetList<Text>(find.byType(Text))
        .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
        .toList();
    expect(
      find.textContaining('Фото и XML сохранены для пациента 42'),
      findsOneWidget,
      reason: 'Visible UI texts after save: $visibleTexts',
    );

    expect(files, hasLength(2));
    final xmlFile = files!.whereType<File>().singleWhere(
      (file) => file.path.endsWith('.xml'),
    );
    final xml = await tester.runAsync(() => xmlFile.readAsString());
    expect(xml, contains('<PATIENTS_ID>42</PATIENTS_ID>'));
    expect(xml, contains('<PHOTO_BLOB>'));
  });

  testWidgets('shows a useful error when no camera is available', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MedialogPhotoApp(
        launchConfig: const AppLaunchConfig(),
        cameraGateway: EmptyCameraGateway(),
      ),
    );
    await _pumpFrames(tester);

    expect(find.text('Веб-камера не найдена.'), findsOneWidget);
    expect(find.text('Повторить подключение'), findsOneWidget);
  });

  testWidgets('captures a photo through the injected camera gateway', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MedialogPhotoApp(
        launchConfig: const AppLaunchConfig(),
        cameraGateway: FakeCameraGateway(),
      ),
    );
    await _pumpFrames(tester);

    expect(find.text('Тестовая камера'), findsOneWidget);
    await tester.tap(find.text('Сделать фото'));
    await _pumpFrames(tester);

    expect(find.text('ФОТОГРАФИЯ'), findsOneWidget);
    expect(find.text('Переснять'), findsOneWidget);

    await tester.tap(find.text('Переснять'));
    await _pumpFrames(tester);

    expect(find.text('ПРЕДПРОСМОТР КАМЕРЫ'), findsOneWidget);
  });

  testWidgets('defaults to light and restores the selected theme', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(
      MedialogPhotoApp(
        launchConfig: const AppLaunchConfig(),
        cameraGateway: FakeCameraGateway(),
      ),
    );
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
    await tester.pumpWidget(
      MedialogPhotoApp(
        launchConfig: const AppLaunchConfig(),
        cameraGateway: FakeCameraGateway(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      Theme.of(tester.element(find.text('Медиалог Фото'))).brightness,
      Brightness.dark,
    );
  });
}

class FakeCameraGateway implements CameraGateway {
  @override
  Future<List<CameraDevice>> availableDevices() async => const [
    CameraDevice(id: 'fake-0', name: 'Тестовая камера'),
  ];

  @override
  Future<CameraSession> open(CameraDevice device) async =>
      FakeCameraSession(_testJpeg());
}

class FakeCameraSession implements CameraSession {
  FakeCameraSession(this.bytes);

  final List<int> bytes;

  @override
  bool get isInitialized => true;

  @override
  double get aspectRatio => 4 / 3;

  @override
  Widget buildPreview() => const ColoredBox(color: Color(0xFF202830));

  @override
  Future<List<int>> capture() async => bytes;

  @override
  Future<void> dispose() async {}
}

List<int> _testJpeg() {
  final image = img.Image(width: 8, height: 8);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      image.setPixelRgb(x, y, 90, 110, 130);
    }
  }
  return img.encodeJpg(image);
}

class EmptyCameraGateway implements CameraGateway {
  @override
  Future<List<CameraDevice>> availableDevices() async => const [];

  @override
  Future<CameraSession> open(CameraDevice device) {
    throw StateError('No camera should be opened when the device list is empty.');
  }
}
