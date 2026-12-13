import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'photo_processing.dart';
import 'patient_photo_xml.dart';

const _darkThemePreferenceKey = 'darkThemeEnabled';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final launchConfig = AppLaunchConfig.parse(Platform.executableArguments);
  runApp(MedialogPhotoApp(launchConfig: launchConfig));
}

class AppLaunchConfig {
  const AppLaunchConfig({
    this.patientId,
    this.outputDirectory,
    this.error,
  });

  final int? patientId;
  final String? outputDirectory;
  final String? error;

  bool get isMedialogMode => patientId != null && outputDirectory != null;

  factory AppLaunchConfig.parse(List<String> arguments) {
    if (arguments.isEmpty) return const AppLaunchConfig();
    if (arguments.length != 2) {
      return const AppLaunchConfig(
        error: 'Неверные параметры запуска. Ожидаются PATIENTS_ID и каталог.',
      );
    }

    final patientIdText = arguments[0].trim();
    final patientId = int.tryParse(patientIdText);
    final isDigitsOnly = patientIdText.isNotEmpty &&
        patientIdText.codeUnits.every((code) => code >= 48 && code <= 57);
    final directory = arguments[1].trim();
    if (!isDigitsOnly || patientId == null || patientId <= 0) {
      return const AppLaunchConfig(
        error: 'Первый параметр должен быть положительным числовым PATIENTS_ID.',
      );
    }
    if (directory.isEmpty) {
      return const AppLaunchConfig(error: 'Не указан каталог для сохранения.');
    }

    return AppLaunchConfig(
      patientId: patientId,
      outputDirectory: directory,
    );
  }
}
class MedialogPhotoApp extends StatefulWidget {
  const MedialogPhotoApp({super.key, required this.launchConfig});

  final AppLaunchConfig launchConfig;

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
  });

  final AppLaunchConfig launchConfig;
  final bool isDarkTheme;
  final Future<void> Function(ThemeMode mode) onThemeModeChanged;
  final String? themeError;

  @override
  State<CameraWorkspace> createState() => _CameraWorkspaceState();
}

class _CameraWorkspaceState extends State<CameraWorkspace> {
  CameraController? _camera;
  List<CameraDescription> _cameras = [];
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

  bool get _hasPhoto => _working != null;

  @override
  void initState() {
    super.initState();
    _directory = widget.launchConfig.outputDirectory ?? '';
    _message = widget.launchConfig.error;
    _loadCameras();
  }

  Future<void> _loadCameras() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        throw CameraException('no_camera', 'Веб-камера не найдена.');
      }
      _selectedCamera = _selectedCamera.clamp(0, _cameras.length - 1);
      await _startCamera();
    } catch (e) {
      if (mounted) setState(() => _error = _cameraError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startCamera() async {
    final previous = _camera;
    _camera = null;
    await previous?.dispose();
    final controller = CameraController(
      _cameras[_selectedCamera],
      ResolutionPreset.veryHigh,
      enableAudio: false,
    );
    _camera = controller;
    await controller.initialize();
    if (mounted) setState(() {});
  }

  String _cameraError(Object error) {
    if (error is CameraException) {
      if (error.code.toLowerCase().contains('denied')) {
        return 'Нет доступа к камере. Проверьте разрешения Windows.';
      }
      return error.description ?? error.code;
    }
    return error.toString();
  }

  Future<void> _selectCamera(int? index) async {
    if (index == null || index == _selectedCamera) return;
    setState(() {
      _selectedCamera = index;
      _busy = true;
      _error = null;
    });
    try {
      await _startCamera();
    } catch (e) {
      if (mounted) setState(() => _error = _cameraError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _capture() async {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized || _busy) return;
    setState(() => _busy = true);
    try {
      final shot = await camera.takePicture();
      final bytes = await File(shot.path).readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        throw Exception('Не удалось декодировать фотографию.');
      }
      final oriented = img.bakeOrientation(decoded);
      final portrait = cropToPortrait34(oriented);
      setState(() {
        _working = portrait;
        _resetEdits();
        _crop = const Rect.fromLTWH(0, 0, 1, 1);
        _cropMode = false;
        _message = null;
      });
    } catch (e) {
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

  Future<void> _chooseDirectory() async {
    if (widget.launchConfig.isMedialogMode) return;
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
    File? jpegFile;
    try {
      final output = img.adjustColor(
        source.clone(),
        brightness: _brightness,
        contrast: _contrast,
        saturation: _saturation,
      );
      final targetDirectory = _directory.isNotEmpty
          ? _directory
          : p.join(
              Platform.environment['USERPROFILE'] ?? Directory.current.path,
              'Pictures',
              'Medialog Photo',
            );
      await Directory(targetDirectory).create(recursive: true);
      final filename =
          'Photo_${DateFormat('yyyyMMdd_HHmmss_SSS').format(DateTime.now())}.jpg';
      jpegFile = File(p.join(targetDirectory, filename));
      final jpegBytes = img.encodeJpg(output, quality: 94);
      await jpegFile.writeAsBytes(jpegBytes, flush: true);

      if (widget.launchConfig.isMedialogMode) {
        final xmlFile = File(
          p.join(targetDirectory, p.setExtension(filename, '.xml')),
        );
        await writePatientPhotoXml(
          destination: xmlFile,
          patientId: widget.launchConfig.patientId!,
          jpegBytes: jpegBytes,
        );
        if (mounted) {
          setState(() => _message =
              'Фото и XML сохранены для пациента ${widget.launchConfig.patientId}: ${jpegFile!.path}');
        }
      } else if (mounted) {
        setState(() => _message = 'Сохранено: ${jpegFile!.path}');
      }
    } catch (e) {
      if (widget.launchConfig.isMedialogMode && jpegFile != null) {
        try {
          if (await jpegFile.exists()) await jpegFile.delete();
        } catch (_) {
          // Keep the original save error as the user-facing message.
        }
      }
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
      child: Padding(
        padding: const EdgeInsets.all(22),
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
      Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: const Color(0xFF1D4F91),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(Icons.camera_alt_rounded, color: Colors.white),
      ),
      const SizedBox(width: 13),
      const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Медиалог Фото',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
          ),
          SizedBox(height: 2),
          Text('Фотографирование пациента', style: TextStyle(fontSize: 12)),
        ],
      ),
      const Spacer(),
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
      if (_cameras.isNotEmpty)
        SizedBox(
          width: 260,
          child: DropdownButtonFormField<int>(
            initialValue: _selectedCamera,
            decoration: _decoration('Веб-камера'),
            items: List.generate(
              _cameras.length,
              (i) => DropdownMenuItem(
                value: i,
                child: Text(_cameras[i].name, overflow: TextOverflow.ellipsis),
              ),
            ),
            onChanged: _hasPhoto ? null : _selectCamera,
          ),
        ),
    ],
  );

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
        Row(
          children: [
            if (_hasPhoto) ...[
              OutlinedButton.icon(
                onPressed: _retake,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Переснять'),
              ),
              const SizedBox(width: 10),
              if (_cropMode)
                FilledButton.icon(
                  onPressed: _applyCrop,
                  icon: const Icon(Icons.check),
                  label: const Text('Применить обрезку'),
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
            const Spacer(),
            if (_hasPhoto && !_cropMode)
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
          ],
        ),
      ],
    ),
  );

  Widget _canvas() {
    if (_busy && !_hasPhoto) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && !_hasPhoto) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.videocam_off_rounded,
                size: 42,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _loadCameras,
                child: const Text('Повторить подключение'),
              ),
            ],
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
    if (camera == null || !camera.value.isInitialized) {
      return const Center(child: Text('Подключение к камере…'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final ratio = camera.value.aspectRatio;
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
                CameraPreview(camera),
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
                Text(
                  'Папка фотографий',
                  style: TextStyle(fontSize: 12, color: _mutedTextColor),
                ),
                const SizedBox(height: 7),
                Text(
                  _directory.isEmpty
                      ? 'Изображения\\Medialog Photo'
                      : _directory,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                if (!widget.launchConfig.isMedialogMode)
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
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, size: 17, color: _accentColor),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Изменения видны сразу и применяются при сохранении.',
                          style: TextStyle(
                            fontSize: 11,
                            color: _mutedTextColor,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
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
).hasMatch(patientIdText)) {
      return const AppLaunchConfig(
        error: 'Первый параметр должен быть положительным числовым PATIENTS_ID.',
      );
    }
    if (directory.isEmpty) {
      return const AppLaunchConfig(error: 'Не указан каталог для сохранения.');
    }

    return AppLaunchConfig(
      patientId: patientId,
      outputDirectory: directory,
    );
  }
}

class MedialogPhotoApp extends StatefulWidget {
  const MedialogPhotoApp({super.key});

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
    required this.isDarkTheme,
    required this.onThemeModeChanged,
    this.themeError,
  });

  final bool isDarkTheme;
  final Future<void> Function(ThemeMode mode) onThemeModeChanged;
  final String? themeError;

  @override
  State<CameraWorkspace> createState() => _CameraWorkspaceState();
}

class _CameraWorkspaceState extends State<CameraWorkspace> {
  CameraController? _camera;
  List<CameraDescription> _cameras = [];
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

  bool get _hasPhoto => _working != null;

  @override
  void initState() {
    super.initState();
    _loadCameras();
  }

  Future<void> _loadCameras() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        throw CameraException('no_camera', 'Веб-камера не найдена.');
      }
      _selectedCamera = _selectedCamera.clamp(0, _cameras.length - 1);
      await _startCamera();
    } catch (e) {
      if (mounted) setState(() => _error = _cameraError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startCamera() async {
    final previous = _camera;
    _camera = null;
    await previous?.dispose();
    final controller = CameraController(
      _cameras[_selectedCamera],
      ResolutionPreset.veryHigh,
      enableAudio: false,
    );
    _camera = controller;
    await controller.initialize();
    if (mounted) setState(() {});
  }

  String _cameraError(Object error) {
    if (error is CameraException) {
      if (error.code.toLowerCase().contains('denied')) {
        return 'Нет доступа к камере. Проверьте разрешения Windows.';
      }
      return error.description ?? error.code;
    }
    return error.toString();
  }

  Future<void> _selectCamera(int? index) async {
    if (index == null || index == _selectedCamera) return;
    setState(() {
      _selectedCamera = index;
      _busy = true;
      _error = null;
    });
    try {
      await _startCamera();
    } catch (e) {
      if (mounted) setState(() => _error = _cameraError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _capture() async {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized || _busy) return;
    setState(() => _busy = true);
    try {
      final shot = await camera.takePicture();
      final bytes = await File(shot.path).readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        throw Exception('Не удалось декодировать фотографию.');
      }
      final oriented = img.bakeOrientation(decoded);
      final portrait = cropToPortrait34(oriented);
      setState(() {
        _working = portrait;
        _resetEdits();
        _crop = const Rect.fromLTWH(0, 0, 1, 1);
        _cropMode = false;
        _message = null;
      });
    } catch (e) {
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

  Future<void> _chooseDirectory() async {
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Выберите папку для фотографий',
    );
    if (selected != null && mounted) setState(() => _directory = selected);
  }

  Future<void> _save() async {
    final source = _working;
    if (source == null || _saving) return;
    setState(() => _saving = true);
    try {
      final output = img.adjustColor(
        source.clone(),
        brightness: _brightness,
        contrast: _contrast,
        saturation: _saturation,
      );
      final targetDirectory = _directory.isNotEmpty
          ? _directory
          : p.join(
              Platform.environment['USERPROFILE'] ?? Directory.current.path,
              'Pictures',
              'Medialog Photo',
            );
      await Directory(targetDirectory).create(recursive: true);
      final filename =
          'Photo_${DateFormat('yyyyMMdd_HHmmss_SSS').format(DateTime.now())}.jpg';
      final target = File(p.join(targetDirectory, filename));
      await target.writeAsBytes(
        img.encodeJpg(output, quality: 94),
        flush: true,
      );
      if (mounted) setState(() => _message = 'Сохранено: ${target.path}');
    } catch (e) {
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
      child: Padding(
        padding: const EdgeInsets.all(22),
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
      Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: const Color(0xFF1D4F91),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(Icons.camera_alt_rounded, color: Colors.white),
      ),
      const SizedBox(width: 13),
      const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Медиалог Фото',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
          ),
          SizedBox(height: 2),
          Text('Фотографирование пациента', style: TextStyle(fontSize: 12)),
        ],
      ),
      const Spacer(),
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
      if (_cameras.isNotEmpty)
        SizedBox(
          width: 260,
          child: DropdownButtonFormField<int>(
            initialValue: _selectedCamera,
            decoration: _decoration('Веб-камера'),
            items: List.generate(
              _cameras.length,
              (i) => DropdownMenuItem(
                value: i,
                child: Text(_cameras[i].name, overflow: TextOverflow.ellipsis),
              ),
            ),
            onChanged: _hasPhoto ? null : _selectCamera,
          ),
        ),
    ],
  );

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
        Row(
          children: [
            if (_hasPhoto) ...[
              OutlinedButton.icon(
                onPressed: _retake,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Переснять'),
              ),
              const SizedBox(width: 10),
              if (_cropMode)
                FilledButton.icon(
                  onPressed: _applyCrop,
                  icon: const Icon(Icons.check),
                  label: const Text('Применить обрезку'),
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
            const Spacer(),
            if (_hasPhoto && !_cropMode)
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
          ],
        ),
      ],
    ),
  );

  Widget _canvas() {
    if (_busy && !_hasPhoto) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && !_hasPhoto) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.videocam_off_rounded,
                size: 42,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _loadCameras,
                child: const Text('Повторить подключение'),
              ),
            ],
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
    if (camera == null || !camera.value.isInitialized) {
      return const Center(child: Text('Подключение к камере…'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final ratio = camera.value.aspectRatio;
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
                CameraPreview(camera),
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
                Text(
                  'Папка фотографий',
                  style: TextStyle(fontSize: 12, color: _mutedTextColor),
                ),
                const SizedBox(height: 7),
                Text(
                  _directory.isEmpty
                      ? 'Изображения\\Medialog Photo'
                      : _directory,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _chooseDirectory,
                  icon: const Icon(Icons.folder_open, size: 17),
                  label: const Text('Выбрать папку'),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, size: 17, color: _accentColor),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Изменения видны сразу и применяются при сохранении.',
                          style: TextStyle(
                            fontSize: 11,
                            color: _mutedTextColor,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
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
