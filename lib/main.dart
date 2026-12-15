import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/legacy.dart';
import 'package:window_manager/window_manager.dart' show DragToMoveArea;

import 'app_logger.dart';
import 'camera_service.dart';
import 'photo_workflow.dart';
import 'photo_saving.dart';
import 'patient_photo_xml.dart';

const _darkThemePreferenceKey = 'darkThemeEnabled';
const _resizeEnabledPreferenceKey = 'resizePhotoEnabled';
const _resizeWidthPreferenceKey = 'resizePhotoWidth';
const _resizeHeightPreferenceKey = 'resizePhotoHeight';
const _closeAfterSavePreferenceKey = 'closeAfterPhotoSave';
const _photoFrameAspectRatio = 3 / 4;
const _defaultResizeWidth = 900;
const _defaultResizeHeight = 1200;
const _maxResizeHeight = 20000;
const _maxResizeWidth = 15000;

Future<void> main(List<String> arguments) async {
  await AppLogger.initialize();

  await runZonedGuarded<Future<void>>(() async {
    WidgetsFlutterBinding.ensureInitialized();

    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      unawaited(AppLogger.fatal(
        'Uncaught Flutter framework error',
        error: details.exception,
        stackTrace: details.stack,
        data: {'library': details.library, 'context': details.context?.toString()},
      ));
    };

    ui.PlatformDispatcher.instance.onError = (error, stackTrace) {
      unawaited(AppLogger.fatal(
        'Uncaught platform error',
        error: error,
        stackTrace: stackTrace,
      ));
      return true;
    };

    await AppLogger.info('Application startup', {
      'argumentCount': arguments.length,
      'executable': Platform.resolvedExecutable,
    });
    await windowManager.ensureInitialized();
    windowManager.waitUntilReadyToShow(
      const WindowOptions(titleBarStyle: TitleBarStyle.hidden),
      () async {
        await windowManager.show();
        await windowManager.focus();
        await AppLogger.info('Main window shown');
      },
    );
    final launchConfig = AppLaunchConfig.parse(arguments);
    if (launchConfig.error != null) {
      await AppLogger.warning('Invalid launch arguments', {'error': launchConfig.error});
    }
    await AppLogger.info('Launch configuration parsed', {
      'hasPatientId': launchConfig.patientId != null,
      'hasOutputDirectory': launchConfig.outputDirectory != null,
      'medialogMode': launchConfig.isMedialogMode,
    });
    runApp(MedialogPhotoApp(launchConfig: launchConfig));
  }, (error, stackTrace) {
    unawaited(AppLogger.fatal(
      'Uncaught Dart zone error',
      error: error,
      stackTrace: stackTrace,
    ));
  });
}

class AppLaunchConfig {
  const AppLaunchConfig({this.patientId, this.outputDirectory, this.error});

  final int? patientId;
  final String? outputDirectory;
  final String? error;

  bool get isMedialogMode => patientId != null || outputDirectory != null;

  factory AppLaunchConfig.parse(List<String> arguments) {
    if (arguments.isEmpty) return const AppLaunchConfig();
    if (arguments.length > 2) {
      return const AppLaunchConfig(
        error: 'Неверные параметры запуска. Ожидаются PATIENTS_ID и каталог.',
      );
    }

    final patientIdText = arguments[0].trim();
    final patientId = int.tryParse(patientIdText);
    final isDigitsOnly =
        patientIdText.isNotEmpty &&
        patientIdText.codeUnits.every((code) => code >= 48 && code <= 57);
    if (!isDigitsOnly || patientId == null || patientId <= 0) {
      return const AppLaunchConfig(
        error:
            'Первый параметр должен быть положительным числовым PATIENTS_ID.',
      );
    }

    String? directory;
    if (arguments.length == 2) {
      directory = arguments[1].trim();
      if (directory.isEmpty) {
        return const AppLaunchConfig(error: 'Не указан каталог для сохранения.');
      }
    }

    return AppLaunchConfig(patientId: patientId, outputDirectory: directory);
  }
}

class MedialogPhotoApp extends StatefulWidget {
  const MedialogPhotoApp({
    super.key,
    required this.launchConfig,
    this.cameraGateway,
    this.photoSavingService,
  });

  final AppLaunchConfig launchConfig;
  final CameraGateway? cameraGateway;
  final PhotoSavingService? photoSavingService;

  @override
  State<MedialogPhotoApp> createState() => _MedialogPhotoAppState();
}

class _MedialogPhotoAppState extends State<MedialogPhotoApp> {
  SharedPreferences? _preferences;
  ThemeMode _themeMode = ThemeMode.light;
  String? _themeError;
  int _themeModeRevision = 0;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final revision = _themeModeRevision;
    try {
      final preferences = await SharedPreferences.getInstance();
      final isDark = preferences.getBool(_darkThemePreferenceKey) ?? false;
      if (mounted && revision == _themeModeRevision) {
        setState(() {
          _preferences = preferences;
          _themeMode = isDark ? ThemeMode.dark : ThemeMode.light;
        });
      }
    } catch (error) {
      if (mounted && revision == _themeModeRevision) {
        setState(
          () => _themeError = 'Не удалось загрузить сохранённую тему: $error',
        );
      }
    }
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    _themeModeRevision++;
    setState(() => _themeMode = mode);
    try {
      final preferences = _preferences ?? await SharedPreferences.getInstance();
      final saved = await preferences.setBool(
        _darkThemePreferenceKey,
        mode == ThemeMode.dark,
      );
      if (!saved) throw StateError('Не удалось сохранить выбор темы.');
      _preferences = preferences;
      if (mounted) setState(() => _themeError = null);
    } catch (error) {
      if (mounted) {
        setState(() => _themeError = 'Не удалось сохранить тему: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Медиалог Фото',
    debugShowCheckedModeBanner: false,
    theme: _buildTheme(Brightness.light),
    darkTheme: _buildTheme(Brightness.dark),
    themeMode: _themeMode,
    home: CameraWorkspace(
      launchConfig: widget.launchConfig,
      cameraGateway: widget.cameraGateway,
      photoSavingService: widget.photoSavingService,
      isDarkTheme: _themeMode == ThemeMode.dark,
      onThemeModeChanged: _setThemeMode,
      themeError: _themeError,
    ),
  );
}

ThemeData _buildTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  return ThemeData(
    brightness: brightness,
    scaffoldBackgroundColor: isDark
        ? const Color(0xFF0B1020)
        : const Color(0xFFF3F6FB),
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF3488F5),
      brightness: brightness,
      surface: isDark ? const Color(0xFF151D2E) : Colors.white,
    ),
    useMaterial3: true,
  );
}

class CameraWorkspace extends StatefulWidget {
  const CameraWorkspace({
    super.key,
    required this.launchConfig,
    required this.isDarkTheme,
    required this.onThemeModeChanged,
    this.themeError,
    this.cameraGateway,
    this.photoSavingService,
  });

  final AppLaunchConfig launchConfig;
  final CameraGateway? cameraGateway;
  final PhotoSavingService? photoSavingService;
  final bool isDarkTheme;
  final Future<void> Function(ThemeMode mode) onThemeModeChanged;
  final String? themeError;

  @override
  State<CameraWorkspace> createState() => _CameraWorkspaceState();
}

class _CameraWorkspaceState extends State<CameraWorkspace> {
  CameraSession? _camera;
  late final CameraGateway _cameraGateway;
  late final PhotoSavingService _photoSavingService;
  List<CameraDevice> _cameras = [];
  int _selectedCamera = 0;
  bool _busy = false;
  bool _saving = false;
  String? _error;
  String? _message;
  String _directory = '';
  img.Image? _working;
  Rect _crop = const Rect.fromLTWH(0.05, 0.05, 0.9, 0.9);
  bool _cropMode = false;
  double _brightness = 1;
  double _contrast = 1;
  double _saturation = 1;
  bool _resizeEnabled = false;
  bool _closeAfterSave = false;
  int _resizeWidth = _defaultResizeWidth;
  int _resizeHeight = _defaultResizeHeight;

  bool get _hasPhoto => _working != null;

  bool get _outputDirectoryIsFixed =>
      widget.launchConfig.outputDirectory != null;

  String get _defaultOutputDirectory => p.join(
    Platform.environment['USERPROFILE'] ?? Directory.current.path,
    'Pictures',
    'Medialog Photo',
  );

  @override
  void initState() {
    super.initState();
    _directory = widget.launchConfig.outputDirectory ?? _defaultOutputDirectory;
    _message = widget.launchConfig.error;
    _cameraGateway = widget.cameraGateway ?? PluginCameraGateway();
    _photoSavingService = widget.photoSavingService ?? PhotoSavingService();
    _loadPhotoSizeSettings();
    _loadCameras();
  }

  Future<void> _loadPhotoSizeSettings() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!mounted) return;
      final storedWidth = preferences.getInt(_resizeWidthPreferenceKey) ?? _defaultResizeWidth;
      final validWidth = storedWidth >= 1 && storedWidth <= _maxResizeWidth;
      final width = validWidth ? storedWidth : _defaultResizeWidth;
      final height = (width / _photoFrameAspectRatio).round();
      setState(() {
        _resizeEnabled = preferences.getBool(_resizeEnabledPreferenceKey) ?? false;
        _closeAfterSave = preferences.getBool(_closeAfterSavePreferenceKey) ?? false;
        _resizeWidth = width;
        _resizeHeight = height;
      });
    } catch (error, stackTrace) {
      await AppLogger.error('Failed to load photo size settings', error: error, stackTrace: stackTrace);
    }
  }

  Future<void> _loadCameras() async {
    await AppLogger.info('Camera discovery started');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final devices = await _cameraGateway.availableDevices();
      await AppLogger.info('Camera discovery completed', {'count': devices.length, 'cameras': devices.map((device) => device.name).join('; ')});
      if (!mounted) return;
      _cameras = devices;
      if (_cameras.isEmpty) {
        throw StateError('Веб-камера не найдена.');
      }
      _selectedCamera = _selectedCamera.clamp(0, _cameras.length - 1);
      await _startCamera();
    } catch (e, stackTrace) {
      await AppLogger.error('Camera discovery or startup failed', error: e, stackTrace: stackTrace);
      if (mounted) {
        setState(() {
          _error = _cameraError(e);
          _lastCameraErrorWasAccessDenied = isCameraAccessDenied(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startCamera() async {
    await AppLogger.info('Camera initialization started', {'camera': _cameras[_selectedCamera].name, 'id': _cameras[_selectedCamera].id});
    final previous = _camera;
    _camera = null;
    await previous?.dispose();
    final session = await _cameraGateway.open(_cameras[_selectedCamera]);
    if (!mounted) {
      await session.dispose();
      return;
    }
    _camera = session;
    setState(() {});
  }

  String _cameraError(Object error) => cameraErrorMessage(error);

  bool get _cameraAccessDenied =>
      _error != null && _lastCameraErrorWasAccessDenied;

  bool _lastCameraErrorWasAccessDenied = false;

  Future<void> _openWindowsPrivacySettings({required bool microphone}) async {
    if (!Platform.isWindows) return;
    final page = microphone ? 'privacy-microphone' : 'privacy-webcam';
    try {
      await AppLogger.info('Opening Windows privacy settings', {'page': page});
      await Process.start(
        'cmd.exe',
        ['/c', 'start', '', 'ms-settings:$page'],
        runInShell: true,
      );
    } catch (error, stackTrace) {
      await AppLogger.error(
        'Failed to open Windows privacy settings',
        error: error,
        stackTrace: stackTrace,
        data: {'page': page},
      );
      if (mounted) {
        setState(() => _message =
            'Не удалось открыть настройки Windows. Откройте их вручную через «Параметры».');
      }
    }
  }

  Future<void> _selectCamera(int? index) async {
    if (index == null || index == _selectedCamera) return;
    setState(() {
      _selectedCamera = index;
      _busy = true;
      _error = null;
      _lastCameraErrorWasAccessDenied = false;
    });
    try {
      await _startCamera();
    } catch (e, stackTrace) {
      await AppLogger.error('Camera selection failed', error: e, stackTrace: stackTrace);
      if (mounted) {
        setState(() {
          _error = _cameraError(e);
          _lastCameraErrorWasAccessDenied = isCameraAccessDenied(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _capture() async {
    final camera = _camera;
    if (camera == null || !camera.isInitialized || _busy) return;
    setState(() => _busy = true);
    try {
      await AppLogger.info('Photo capture started');
      final bytes = await camera.capture();
      await AppLogger.info('Photo captured', {'bytes': bytes.length});
      final portrait = decodeCapturedPhoto(bytes);
      setState(() {
        _working = portrait;
        _resetEdits();
        _crop = const Rect.fromLTWH(0, 0, 1, 1);
        _cropMode = false;
        _message = null;
      });
    } catch (e, stackTrace) {
      await AppLogger.error('Photo capture failed', error: e, stackTrace: stackTrace);
      if (mounted) setState(() => _error = 'Ошибка съёмки: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _resetEdits() {
    _brightness = 1;
    _contrast = 1;
    _saturation = 1;
  }

  void _retake() {
    setState(() {
      _working = null;
      _cropMode = false;
      _crop = const Rect.fromLTWH(0, 0, 1, 1);
      _resetEdits();
      _message = null;
      _error = null;
    });
  }

  void _applyCrop() {
    final source = _working;
    if (source == null) return;
    final left = (_crop.left * source.width).round().clamp(0, source.width - 1);
    final top = (_crop.top * source.height).round().clamp(0, source.height - 1);
    final width = (_crop.width * source.width).round().clamp(
      1,
      source.width - left,
    );
    final height = (_crop.height * source.height).round().clamp(
      1,
      source.height - top,
    );
    setState(() {
      _working = img.copyCrop(
        source,
        x: left,
        y: top,
        width: width,
        height: height,
      );
      _crop = const Rect.fromLTWH(0, 0, 1, 1);
      _cropMode = false;
    });
  }

  Future<void> _openPhotoSizeSettings() async {
    final widthController = TextEditingController(text: '$_resizeWidth');
    final heightController = TextEditingController(text: '$_resizeHeight');
    var enabled = _resizeEnabled;
    var closeAfterSave = _closeAfterSave;
    var width = _resizeWidth;
    var height = _resizeHeight;
    const ratio = _photoFrameAspectRatio;

    final shouldSave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          title: const Text('Настройки фотографии'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Уменьшать размер фотографии'),
                  value: enabled,
                  onChanged: (value) => updateDialog(() => enabled = value ?? false),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Закрывать приложение после сохранения'),
                  value: closeAfterSave,
                  onChanged: (value) => updateDialog(() => closeAfterSave = value ?? false),
                ),
                const SizedBox(height: 12),
                Text('Размер после уменьшения (пиксели)', style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: widthController,
                        enabled: enabled,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Ширина', suffixText: 'px'),
                        onChanged: (value) {
                          final parsed = int.tryParse(value);
                          if (parsed == null || parsed < 1 || parsed > _maxResizeWidth) return;
                          final nextHeight = (parsed / ratio).round();
                          updateDialog(() => height = nextHeight);
                          heightController.value = TextEditingValue(
                            text: '$nextHeight',
                            selection: TextSelection.collapsed(offset: '$nextHeight'.length),
                          );
                          width = parsed;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: heightController,
                        enabled: enabled,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Высота', suffixText: 'px'),
                        onChanged: (value) {
                          final parsed = int.tryParse(value);
                          if (parsed == null || parsed < 1 || parsed > _maxResizeHeight) return;
                          final nextWidth = (parsed * ratio).round();
                          updateDialog(() => width = nextWidth);
                          widthController.value = TextEditingValue(
                            text: '$nextWidth',
                            selection: TextSelection.collapsed(offset: '$nextWidth'.length),
                          );
                          height = parsed;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text('Пропорции сохраняются автоматически.', style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Сохранить')),
          ],
        ),
      ),
    );

    if (shouldSave != true || !mounted) {
      widthController.dispose();
      heightController.dispose();
      return;
    }
    final enteredWidth = int.tryParse(widthController.text);
    final enteredHeight = int.tryParse(heightController.text);
    widthController.dispose();
    heightController.dispose();
    if (enteredWidth == null ||
        enteredHeight == null ||
        enteredWidth < 1 ||
        enteredHeight < 1 ||
        enteredWidth > _maxResizeWidth ||
        enteredHeight > _maxResizeHeight) {
      setState(() => _message = 'Укажите ширину и высоту от 1 до 20000 пикселей.');
      return;
    }
    width = enteredWidth;
    height = enteredHeight;
    setState(() {
      _resizeEnabled = enabled;
      _closeAfterSave = closeAfterSave;
      _resizeWidth = width;
      _resizeHeight = height;
    });
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool(_resizeEnabledPreferenceKey, enabled);
      await preferences.setBool(_closeAfterSavePreferenceKey, closeAfterSave);
      await preferences.setInt(_resizeWidthPreferenceKey, width);
      await preferences.setInt(_resizeHeightPreferenceKey, height);
    } catch (error, stackTrace) {
      await AppLogger.error('Failed to save photo size settings', error: error, stackTrace: stackTrace);
      if (mounted) setState(() => _message = 'Не удалось сохранить настройки размера: $error');
    }
  }

  Future<void> _chooseDirectory() async {
    if (_outputDirectoryIsFixed) return;
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Выберите папку для фотографий',
    );
    if (selected != null && mounted) setState(() => _directory = selected);
  }

  Future<void> _save() async {
    final source = _working;
    if (source == null || _saving) return;
    if (widget.launchConfig.error != null) {
      setState(() => _message = widget.launchConfig.error);
      return;
    }

    setState(() => _saving = true);
    try {
      final bmpBytes = encodeEditedPhoto(
        source: source,
        brightness: _brightness,
        contrast: _contrast,
        saturation: _saturation,
        outputWidth: _resizeEnabled ? _resizeWidth : null,
        outputHeight: _resizeEnabled ? _resizeHeight : null,
      );
      validateBmpBytes(bmpBytes);
      final targetDirectory = _directory.isNotEmpty
          ? _directory
          : _defaultOutputDirectory;
      await AppLogger.info('Photo saving started', {
        'directory': targetDirectory,
        'medialogMode': widget.launchConfig.isMedialogMode,
        'bmpProfile': '24-bit BI_RGB / BITMAPINFOHEADER 40',
        'transport': 'Base64 XML text',
        'bmpBytes': bmpBytes.length,
      });
      final result = await _photoSavingService.save(
        directory: targetDirectory,
        patientId: widget.launchConfig.patientId,
        bmpBytes: bmpBytes,
      );

      if (mounted) {
        setState(() {
          _message = widget.launchConfig.patientId != null
              ? 'XML (BMP 24-bit / Base64) сохранён для пациента ${widget.launchConfig.patientId}: ${result.xmlFile.path}'
              : 'XML (BMP 24-bit / Base64) сохранён: ${result.xmlFile.path}';
        });
      }
      if (_closeAfterSave) await windowManager.close();
    } catch (e, stackTrace) {
      await AppLogger.error('Photo saving failed', error: e, stackTrace: stackTrace);
      if (mounted) setState(() => _message = 'Ошибка сохранения: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _camera?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 22),
        child: Column(
          children: [
            _header(),
            const SizedBox(height: 18),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 7, child: _workspace()),
                  const SizedBox(width: 18),
                  SizedBox(width: 300, child: _sidePanel()),
                ],
              ),
            ),
            if (_message != null || widget.themeError != null) ...[
              const SizedBox(height: 12),
              _messageBar(widget.themeError ?? _message!),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _header() => Row(
    children: [
      Expanded(
        child: DragToMoveArea(
          child: Padding(
            padding: EdgeInsets.zero,
            child: Row(
              children: [
                Image.asset(
                  'assets/app_icon.png',
                  width: 44,
                  height: 44,
                  fit: BoxFit.contain,
                ),
                const SizedBox(width: 13),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Медиалог Фото',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Фотографирование пациента',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      if (_cameras.isNotEmpty)
        SizedBox(
          width: 240,
          child: DropdownButtonFormField<int>(
            isExpanded: true,
            isDense: true,
            initialValue: _selectedCamera,
            decoration: _decoration('Веб-камера').copyWith(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 7,
              ),
            ),
            items: List.generate(
              _cameras.length,
              (i) => DropdownMenuItem(
                value: i,
                child: Text(
                  _cameras[i].name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
            onChanged: _hasPhoto ? null : _selectCamera,
          ),
        ),
      const SizedBox(width: 4),
      IconButton(
        tooltip: 'Настройки фотографии',
        onPressed: _openPhotoSizeSettings,
        icon: const Icon(Icons.settings_outlined),
      ),
      const SizedBox(width: 4),
      IconButton(
        tooltip: widget.isDarkTheme
            ? 'Переключить на светлую тему'
            : 'Переключить на тёмную тему',
        onPressed: () => widget.onThemeModeChanged(
          widget.isDarkTheme ? ThemeMode.light : ThemeMode.dark,
        ),
        icon: Icon(
          widget.isDarkTheme
              ? Icons.light_mode_outlined
              : Icons.dark_mode_outlined,
        ),
      ),
      _windowControl(
        tooltip: 'Свернуть',
        icon: Icons.minimize_rounded,
        onPressed: () => windowManager.minimize(),
      ),
      _windowControl(
        tooltip: 'Развернуть / восстановить',
        icon: Icons.crop_square_rounded,
        onPressed: _toggleWindowMaximize,
      ),
      _windowControl(
        tooltip: 'Закрыть',
        icon: Icons.close_rounded,
        color: Theme.of(context).colorScheme.error,
        onPressed: () => windowManager.close(),
      ),
    ],
  );

  Widget _windowControl({
    required String tooltip,
    required IconData icon,
    required VoidCallback onPressed,
    Color? color,
  }) => IconButton(
    tooltip: tooltip,
    visualDensity: VisualDensity.compact,
    onPressed: onPressed,
    icon: Icon(icon, size: 19),
    style: IconButton.styleFrom(
      foregroundColor: color ?? _mutedTextColor,
      hoverColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
  );

  Future<void> _toggleWindowMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  Widget _workspace() => Container(
    padding: const EdgeInsets.all(14),
    decoration: _panel(),
    child: Column(
      children: [
        Row(
          children: [
            Text(
              _hasPhoto ? 'ФОТОГРАФИЯ' : 'ПРЕДПРОСМОТР КАМЕРЫ',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w700,
                color: _mutedTextColor,
              ),
            ),
            const Spacer(),
            if (_hasPhoto && !_cropMode)
              TextButton.icon(
                onPressed: () => setState(() {
                  _crop = const Rect.fromLTWH(0, 0, 1, 1);
                  _cropMode = true;
                }),
                icon: const Icon(Icons.crop, size: 17),
                label: const Text('Обрезать'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: Container(
              width: double.infinity,
              color: const Color(0xFF080D17),
              child: _canvas(),
            ),
          ),
        ),
        const SizedBox(height: 13),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            if (_hasPhoto) ...[
              OutlinedButton.icon(
                onPressed: _retake,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Переснять'),
              ),
              if (_cropMode)
                FilledButton.icon(
                  onPressed: _applyCrop,
                  icon: const Icon(Icons.check),
                  label: const Text('Применить обрезку'),
                ),
              if (!_cropMode)
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save_alt_rounded),
                  label: Text(_saving ? 'Сохранение…' : 'Сохранить'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF267BE8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                  ),
                ),
            ] else
              FilledButton.icon(
                onPressed: _busy || _camera == null ? null : _capture,
                icon: const Icon(Icons.camera_alt_rounded),
                label: const Text('Сделать фото'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF267BE8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                ),
              ),
          ],
        )
      ],
    ),
  );

  Widget _canvas() {
    if (_busy && !_hasPhoto) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && !_hasPhoto) {
      final denied = _cameraAccessDenied;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.videocam_off_rounded,
                    size: 42,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    denied ? 'Нет доступа к камере' : 'Не удалось подключить камеру',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    denied
                        ? 'Windows не предоставила приложению доступ к камере. Проверьте разрешения в настройках конфиденциальности.'
                        : _error!,
                    textAlign: TextAlign.center,
                  ),
                  if (denied) ...[
                    const SizedBox(height: 18),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Как включить доступ в Windows',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '1. Откройте «Параметры Windows» → «Конфиденциальность и безопасность» → «Камера» (в Windows 10: «Конфиденциальность» → «Камера»).\n'
                        '2. Включите «Доступ к камере».\n'
                        '3. Включите «Разрешить приложениям доступ к камере» и «Разрешить классическим приложениям доступ к камере».',
                      ),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: () => _openWindowsPrivacySettings(microphone: false),
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('Открыть настройки камеры'),
                    ),
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: () => _openWindowsPrivacySettings(microphone: true),
                      icon: const Icon(Icons.mic_none_rounded, size: 18),
                      label: const Text('Настройки доступа к микрофону'),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Микрофон сейчас не используется приложением для съёмки.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _loadCameras,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Повторить подключение'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (_hasPhoto) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final source = _working!;
          final ratio = source.width / source.height;
          var width = constraints.maxWidth;
          var height = width / ratio;
          if (height > constraints.maxHeight) {
            height = constraints.maxHeight;
            width = height * ratio;
          }
          return Center(
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColorFiltered(
                    colorFilter: _filter,
                    child: Image.memory(
                      Uint8List.fromList(img.encodeJpg(source, quality: 96)),
                      fit: BoxFit.fill,
                    ),
                  ),
                  if (_cropMode)
                    CropOverlay(
                      crop: _crop,
                      onChanged: (value) => setState(() => _crop = value),
                    ),
                ],
              ),
            ),
          );
        },
      );
    }
    final camera = _camera;
    if (camera == null || !camera.isInitialized) {
      return const Center(child: Text('Подключение к камере…'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final ratio = camera.aspectRatio;
        var previewWidth = constraints.maxWidth;
        var previewHeight = previewWidth / ratio;
        if (previewHeight > constraints.maxHeight) {
          previewHeight = constraints.maxHeight;
          previewWidth = previewHeight * ratio;
        }
        return Center(
          child: SizedBox(
            width: previewWidth,
            height: previewHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                camera.buildPreview(),
                const IgnorePointer(
                  child: CustomPaint(painter: PortraitFramePainter()),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  ColorFilter get _filter {
    final b = _brightness;
    final c = _contrast;
    final s = _saturation;
    final red = 0.213 * (1 - s);
    final green = 0.715 * (1 - s);
    final blue = 0.072 * (1 - s);
    final offset = 128 * (1 - c) + (b - 1) * 255;
    return ColorFilter.matrix([
      (red + s) * c,
      green * c,
      blue * c,
      0,
      offset,
      red * c,
      (green + s) * c,
      blue * c,
      0,
      offset,
      red * c,
      green * c,
      (blue + s) * c,
      0,
      offset,
      0,
      0,
      0,
      1,
      0,
    ]);
  }

  Widget _sidePanel() => Container(
    padding: const EdgeInsets.all(18),
    decoration: _panel(),
    child: LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: IntrinsicHeight(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'КОРРЕКЦИЯ',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.2,
                    color: _mutedTextColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 22),
                _adjustment(
                  'Яркость',
                  _brightness,
                  (v) => setState(() => _brightness = v),
                  Icons.light_mode_outlined,
                ),
                const SizedBox(height: 20),
                _adjustment(
                  'Контрастность',
                  _contrast,
                  (v) => setState(() => _contrast = v),
                  Icons.contrast_rounded,
                ),
                const SizedBox(height: 20),
                _adjustment(
                  'Насыщенность',
                  _saturation,
                  (v) => setState(() => _saturation = v),
                  Icons.palette_outlined,
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: _hasPhoto ? () => setState(_resetEdits) : null,
                    icon: const Icon(Icons.restart_alt, size: 17),
                    label: const Text('Сбросить коррекцию'),
                  ),
                ),
                Divider(
                  height: 30,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                Text(
                  'СОХРАНЕНИЕ',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.2,
                    color: _mutedTextColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                if (widget.launchConfig.patientId != null) ...[
                  Text(
                    'PATIENTS_ID',
                    style: TextStyle(fontSize: 12, color: _mutedTextColor),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    widget.launchConfig.patientId.toString(),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Text(
                  'Папка фотографий',
                  style: TextStyle(fontSize: 12, color: _mutedTextColor),
                ),
                const SizedBox(height: 7),
                Text(
                  _directory,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                if (!_outputDirectoryIsFixed)
                  OutlinedButton.icon(
                    onPressed: _chooseDirectory,
                    icon: const Icon(Icons.folder_open, size: 17),
                    label: const Text('Выбрать папку'),
                  )
                else
                  Text(
                    'Каталог задан параметром запуска Medialog',
                    style: TextStyle(fontSize: 11, color: _mutedTextColor),
                  ),
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _adjustment(
    String title,
    double value,
    ValueChanged<double> onChanged,
    IconData icon,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Icon(icon, size: 17, color: _accentColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            '${(value * 100).round()}%',
            style: TextStyle(fontSize: 12, color: _mutedTextColor),
          ),
        ],
      ),
      Slider(
        min: 0,
        max: 2,
        divisions: 100,
        value: value,
        onChanged: _hasPhoto ? onChanged : null,
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('0', style: TextStyle(fontSize: 10, color: _mutedTextColor)),
          Text('100', style: TextStyle(fontSize: 10, color: _mutedTextColor)),
          Text('200', style: TextStyle(fontSize: 10, color: _mutedTextColor)),
        ],
      ),
    ],
  );

  Color get _mutedTextColor => Theme.of(context).colorScheme.onSurfaceVariant;
  Color get _accentColor => Theme.of(context).colorScheme.primary;

  BoxDecoration _panel() => BoxDecoration(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(20),
    border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
  );

  InputDecoration _decoration(String label) => InputDecoration(
    labelText: label,
    filled: true,
    fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    ),
  );

  Widget _messageBar(String message) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      message,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onPrimaryContainer,
      ),
    ),
  );
}

class CropOverlay extends StatefulWidget {
  const CropOverlay({super.key, required this.crop, required this.onChanged});
  final Rect crop;
  final ValueChanged<Rect> onChanged;

  @override
  State<CropOverlay> createState() => _CropOverlayState();
}

class _CropOverlayState extends State<CropOverlay> {
  Offset? _start;
  Rect? _initial;
  String? _part;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = Size(constraints.maxWidth, constraints.maxHeight);
      final rect = Rect.fromLTWH(
        widget.crop.left * size.width,
        widget.crop.top * size.height,
        widget.crop.width * size.width,
        widget.crop.height * size.height,
      );
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (details) {
          _start = details.localPosition;
          _initial = rect;
          _part = _hitPart(rect, details.localPosition);
        },
        onPanUpdate: (details) {
          if (_start == null || _initial == null || _part == null) return;
          final next = _moveRect(
            _initial!,
            details.localPosition - _start!,
            _part!,
            size,
          );
          widget.onChanged(
            Rect.fromLTWH(
              (next.left / size.width).clamp(0.0, 1.0),
              (next.top / size.height).clamp(0.0, 1.0),
              (next.width / size.width).clamp(0.05, 1.0),
              (next.height / size.height).clamp(0.05, 1.0),
            ),
          );
        },
        onPanEnd: (_) {
          _start = null;
          _initial = null;
          _part = null;
        },
        child: CustomPaint(
          painter: CropPainter(rect),
          child: const SizedBox.expand(),
        ),
      );
    },
  );

  String _hitPart(Rect rect, Offset point) {
    const radius = 22.0;
    final corners = <String, Offset>{
      'tl': rect.topLeft,
      'tr': rect.topRight,
      'bl': rect.bottomLeft,
      'br': rect.bottomRight,
    };
    for (final entry in corners.entries) {
      if ((entry.value - point).distance <= radius) return entry.key;
    }
    if (rect.contains(point)) return 'move';
    return 'br';
  }

  Rect _moveRect(Rect rect, Offset delta, String part, Size bounds) {
    var left = rect.left;
    var top = rect.top;
    var right = rect.right;
    var bottom = rect.bottom;
    if (part.contains('l')) {
      left = (left + delta.dx).clamp(0.0, right - 50);
    }
    if (part.contains('r')) {
      right = (right + delta.dx).clamp(left + 50, bounds.width);
    }
    if (part.contains('t')) {
      top = (top + delta.dy).clamp(0.0, bottom - 50);
    }
    if (part.contains('b')) {
      bottom = (bottom + delta.dy).clamp(top + 50, bounds.height);
    }
    if (part == 'move') {
      final dx = delta.dx.clamp(-left, bounds.width - right);
      final dy = delta.dy.clamp(-top, bounds.height - bottom);
      left += dx;
      right += dx;
      top += dy;
      bottom += dy;
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }
}

class CropPainter extends CustomPainter {
  CropPainter(this.crop);
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()..addRect(Offset.zero & size);
    final inside = Path()..addRect(crop);
    canvas.drawPath(
      Path.combine(PathOperation.difference, outside, inside),
      Paint()..color = const Color(0x99000000),
    );
    final border = Paint()
      ..color = const Color(0xFF58A0FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(crop, border);
    final grid = Paint()
      ..color = const Color(0x99FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i <= 2; i++) {
      final x = crop.left + crop.width * i / 3;
      final y = crop.top + crop.height * i / 3;
      canvas.drawLine(Offset(x, crop.top), Offset(x, crop.bottom), grid);
      canvas.drawLine(Offset(crop.left, y), Offset(crop.right, y), grid);
    }
    final handle = Paint()..color = Colors.white;
    for (final point in [
      crop.topLeft,
      crop.topRight,
      crop.bottomLeft,
      crop.bottomRight,
    ]) {
      canvas.drawCircle(point, 5, handle);
    }
  }

  @override
  bool shouldRepaint(covariant CropPainter oldDelegate) =>
      oldDelegate.crop != crop;
}

class PortraitFramePainter extends CustomPainter {
  const PortraitFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    const ratio = 3 / 4;
    final frameWidth = size.width < size.height * ratio
        ? size.width
        : size.height * ratio;
    final frameHeight = frameWidth / ratio;
    final frame = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: frameWidth,
      height: frameHeight,
    );

    final outside = Path()..addRect(Offset.zero & size);
    final inside = Path()..addRect(frame);
    canvas.drawPath(
      Path.combine(PathOperation.difference, outside, inside),
      Paint()..color = const Color(0x99050A14),
    );

    final border = Paint()
      ..color = const Color(0xFF58A0FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    canvas.drawRect(frame, border);

    final cornerPaint = Paint()
      ..color = const Color(0xFF8FC1FF)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.square;
    const cornerLength = 22.0;
    canvas.drawLine(
      frame.topLeft,
      frame.topLeft + const Offset(cornerLength, 0),
      cornerPaint,
    );
    canvas.drawLine(
      frame.topLeft,
      frame.topLeft + const Offset(0, cornerLength),
      cornerPaint,
    );
    canvas.drawLine(
      frame.topRight,
      frame.topRight + const Offset(-cornerLength, 0),
      cornerPaint,
    );
    canvas.drawLine(
      frame.topRight,
      frame.topRight + const Offset(0, cornerLength),
      cornerPaint,
    );
    canvas.drawLine(
      frame.bottomLeft,
      frame.bottomLeft + const Offset(cornerLength, 0),
      cornerPaint,
    );
    canvas.drawLine(
      frame.bottomLeft,
      frame.bottomLeft + const Offset(0, -cornerLength),
      cornerPaint,
    );
    canvas.drawLine(
      frame.bottomRight,
      frame.bottomRight + const Offset(-cornerLength, 0),
      cornerPaint,
    );
    canvas.drawLine(
      frame.bottomRight,
      frame.bottomRight + const Offset(0, -cornerLength),
      cornerPaint,
    );

    final labelPainter = TextPainter(
      text: const TextSpan(
        text: '3:4',
        style: TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    final labelRect = Rect.fromLTWH(
      frame.left + 10,
      frame.top + 10,
      labelPainter.width + 14,
      labelPainter.height + 8,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(labelRect, const Radius.circular(5)),
      Paint()..color = const Color(0xCC17365E),
    );
    labelPainter.paint(canvas, Offset(labelRect.left + 7, labelRect.top + 4));
  }

  @override
  bool shouldRepaint(covariant PortraitFramePainter oldDelegate) => false;
}
