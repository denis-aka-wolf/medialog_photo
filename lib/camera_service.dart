import 'dart:io';

import 'package:camera/camera.dart' as plugin;
import 'package:flutter/widgets.dart';

import 'app_logger.dart';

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
  PluginCameraGateway();

  List<plugin.CameraDescription> _cameras = [];

  @override
  Future<List<CameraDevice>> availableDevices() async {
    await AppLogger.info('camera.availableCameras called');
    _cameras = await plugin.availableCameras();
    await AppLogger.info('camera.availableCameras returned', {'count': _cameras.length, 'devices': _cameras.map((camera) => camera.name).join('; ')});
    return [
      for (var index = 0; index < _cameras.length; index++)
        CameraDevice(id: '$index', name: _cameras[index].name),
    ];
  }

  @override
  Future<CameraSession> open(CameraDevice device) async {
    final index = int.tryParse(device.id);
    if (index == null || index < 0 || index >= _cameras.length) {
      throw StateError('Выбранная веб-камера больше недоступна.');
    }

    await AppLogger.info('Creating CameraController', {'camera': _cameras[index].name, 'resolution': 'medium'});
    final controller = plugin.CameraController(
      _cameras[index],
      plugin.ResolutionPreset.medium,
      enableAudio: false,
    );
    final session = _PluginCameraSession(controller);
    try {
      await controller.initialize();
      await AppLogger.info('CameraController.initialize succeeded', {'camera': _cameras[index].name, 'previewSize': controller.value.previewSize?.toString()});
      return session;
    } catch (error, stackTrace) {
      await AppLogger.error('CameraController.initialize failed', error: error, stackTrace: stackTrace, data: {'camera': _cameras[index].name});
      await session.dispose();
      rethrow;
    }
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
    await AppLogger.debug('Camera takePicture started');
    final shot = await _controller.takePicture();
    await AppLogger.debug('Camera takePicture returned', {'path': shot.path});
    final bytes = await File(shot.path).readAsBytes();
    await AppLogger.debug('Captured image read', {'bytes': bytes.length});
    return bytes;
  }

  @override
  Future<void> dispose() => _controller.dispose();
}

/// Returns true only for camera errors that explicitly report denied access.
bool isCameraAccessDenied(Object error) {
  if (error is! plugin.CameraException) return false;
  final code = error.code.toLowerCase().replaceAll('_', '').replaceAll('-', '');
  return code.contains('denied') || code.contains('notauthorized');
}

/// Keeps the existing user-friendly permission message at the plugin boundary.
String cameraErrorMessage(Object error) {
  if (error is StateError) {
    return error.message.toString();
  }
  if (error is plugin.CameraException) {
    if (isCameraAccessDenied(error)) {
      return 'Нет доступа к камере. Проверьте разрешения Windows.';
    }
    return error.description ?? error.code;
  }
  return error.toString();
}
