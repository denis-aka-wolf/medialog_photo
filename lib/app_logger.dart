import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

/// Writes diagnostic logs next to the executable:
/// logs/yyyy-MM-dd/medialog-photo.log
class AppLogger {
  AppLogger._();

  static File? _file;
  static Future<void> _pendingWrites = Future<void>.value();
  static bool _initialized = false;

  static String? get logFilePath => _file?.path;

  static Future<void> initialize({String? baseDirectory}) async {
    if (_initialized) return;
    try {
      final root = baseDirectory ?? p.dirname(Platform.resolvedExecutable);
      final date = DateFormat('yyyy-MM-dd').format(DateTime.now());
      var dateDirectory = p.join(root, 'logs', date);
      try {
        await Directory(dateDirectory).create(recursive: true);
      } catch (primaryError) {
        final localAppData = Platform.environment['LOCALAPPDATA'];
        if (baseDirectory != null || localAppData == null || localAppData.isEmpty) {
          rethrow;
        }
        dateDirectory = p.join(localAppData, 'MedialogPhoto', 'logs', date);
        await Directory(dateDirectory).create(recursive: true);
        stderr.writeln('Application directory is not writable; using $dateDirectory. Cause: $primaryError');
      }
      _file = File(p.join(dateDirectory, 'medialog-photo.log'));
      _initialized = true;
      await info('Logger initialized', {
        'logFile': _file!.path,
        'executable': Platform.resolvedExecutable,
        'workingDirectory': Directory.current.path,
        'operatingSystem': Platform.operatingSystem,
        'operatingSystemVersion': Platform.operatingSystemVersion,
        'locale': Platform.localeName,
      });
    } catch (error, stackTrace) {
      // Logging must never prevent the application from starting.
      stderr.writeln('Failed to initialize application logger: $error');
      stderr.writeln(stackTrace);
    }
  }

  static Future<void> debug(String message, [Map<String, Object?>? data]) =>
      _write('DEBUG', message, data);

  static Future<void> info(String message, [Map<String, Object?>? data]) =>
      _write('INFO ', message, data);

  static Future<void> warning(String message, [Map<String, Object?>? data]) =>
      _write('WARN ', message, data);

  static Future<void> error(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) => _write('ERROR', message, data, error: error, stackTrace: stackTrace);

  static Future<void> fatal(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) => _write('FATAL', message, data, error: error, stackTrace: stackTrace);

  static Future<void> _write(
    String level,
    String message,
    Map<String, Object?>? data, {
    Object? error,
    StackTrace? stackTrace,
  }) async {
    final timestamp = DateFormat('yyyy-MM-dd HH:mm:ss.SSS').format(DateTime.now());
    final buffer = StringBuffer('[$timestamp] [$level] $message');
    if (data != null && data.isNotEmpty) {
      buffer.write(' | ');
      buffer.write(data.entries.map((entry) => '${entry.key}=${entry.value}').join(' | '));
    }
    if (error != null) buffer.write('\nException: $error');
    if (stackTrace != null) buffer.write('\nStackTrace:\n$stackTrace');
    final line = '${buffer.toString()}\n';

    final file = _file;
    if (file == null) {
      stderr.write(line);
      return;
    }

    _pendingWrites = _pendingWrites.then((_) async {
      try {
        await file.parent.create(recursive: true);
        await file.writeAsString(line, mode: FileMode.append, flush: true);
      } catch (writeError, writeStack) {
        stderr.writeln('Failed to write application log: $writeError');
        stderr.writeln(writeStack);
        stderr.write(line);
      }
    });
    await _pendingWrites;
  }
}
