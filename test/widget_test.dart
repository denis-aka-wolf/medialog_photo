import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:medialog_photo/camera_service.dart';
import 'package:medialog_photo/main.dart';
import 'package:medialog_photo/photo_saving.dart';
import 'package:medialog_photo/patient_photo_xml.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpFrames(WidgetTester tester, {int frames = 10}) async {
  for (var frame = 0; frame < frames; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('captures and reports successful XML-only save', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const outputDirectory = 'test-output';
    final savingService = ImmediatePhotoSavingService();

    await tester.pumpWidget(
      MedialogPhotoApp(
        launchConfig: const AppLaunchConfig(
          patientId: 42,
          outputDirectory: outputDirectory,
        ),
        cameraGateway: FakeCameraGateway(),
        photoSavingService: savingService,
      ),
    );
    await _pumpFrames(tester);

    await tester.tap(find.text('Сделать фото'));
    await _pumpFrames(tester);
    await tester.tap(find.text('Сохранить'));
    await tester.pump();
    expect(find.text('BMP / Base64'), findsOneWidget);
    await tester.tap(find.text('Сохранить').last);
    await _pumpFrames(tester, frames: 2);

    expect(savingService.called, isTrue);
    expect(savingService.lastDirectory, outputDirectory);
    expect(savingService.lastPatientId, 42);
    expect(find.text('PATIENTS_ID'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('Каталог задан параметром запуска Medialog'), findsOneWidget);
    expect(find.text('Выбрать папку'), findsNothing);
    expect(
      find.textContaining('XML (BMP / Base64) сохранён для пациента 42'),
      findsOneWidget,
    );
    expect(find.textContaining('test-output/medialog_photo.xml'), findsOneWidget);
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

class ImmediatePhotoSavingService extends PhotoSavingService {
  bool called = false;
  String? lastDirectory;
  int? lastPatientId;

  @override
  Future<PhotoSaveResult> save({
    required String directory,
    required List<int> bmpBytes,
    int? patientId,
    XmlPhotoPayloadFormat payloadFormat = XmlPhotoPayloadFormat.bmpBase64,
  }) async {
    called = true;
    lastDirectory = directory;
    lastPatientId = patientId;
    return PhotoSaveResult(xmlFile: File('$directory/medialog_photo.xml'));
  }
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
