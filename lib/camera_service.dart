import 'dart:io';

import 'package:camera/camera.dart' as plugin;
import 'package:flutter/widgets.dart';

/// Camera metadata exposed to the UI without leaking plugin-specific types.
class CameraDevice {
  const CameraDevice({required this.id, required this.name});

  final String id;
  final String name;
}

/// A connected camera session. Implementations may use a real or fake camera.
abstract interface class CameraSession {
  bool get isInitialized;
  double get aspectRatio;
  Widget buildPreview();
  Future<List<int>> capture();
  Future<void> dispose();
}

/// Boundary between the workspace and the camera implementation.
abstract interface class CameraGateway {
  Future<List<CameraDevice>> availableDevices();
  Future<CameraSession> open(CameraDevice device);
}

/// Production implementation backed by the camera plugin.
class PluginCameraGateway implements CameraGateway {
  const PluginCameraGateway();

  @override
  Future<List<CameraDevice>> availableDevices() async {
    final cameras = await plugin.availableCameras();
    return [
      for (var index = 0; index < cameras.length; index++)
        CameraDevice(id: '$index', name: cameras[index].name),
    ];
  }

  @override
  Future<CameraSession> open(CameraDevice device) async {
    final cameras = await plugin.availableCameras();
    final index = int.tryParse(device.id);
    if (index == null || index < 0 || index >= cameras.length) {
      throw StateError('Выбранная веб-камера больше недоступна.');
    }

    final controller = plugin.CameraController(
      cameras[index],
      plugin.ResolutionPreset.veryHigh,
      enableAudio: false,
    );
    final session = _PluginCameraSession(controller);
    await controller.initialize();
    return session;
  }
}

class _PluginCameraSession implements CameraSession {
  _PluginCameraSession(this._controller);

  final plugin.CameraController _controller;

  @override
  bool get isInitialized => _controller.value.isInitialized;

  @override
  double get aspectRatio => _controller.value.aspectRatio;

  @override
  Widget buildPreview() => plugin.CameraPreview(_controller);

  @override
  Future<List<int>> capture() async {
    final shot = await _controller.takePicture();
    return File(shot.path).readAsBytes();
  }

  @override
  Future<void> dispose() => _controller.dispose();
}

/// Keeps the existing user-friendly permission message at the plugin boundary.
String cameraErrorMessage(Object error) {
  if (error is plugin.CameraException) {
    if (error.code.toLowerCase().contains('denied')) {
      return 'Нет доступа к камере. Проверьте разрешения Windows.';
    }
    return error.description ?? error.code;
  }
  return error.toString();
}
