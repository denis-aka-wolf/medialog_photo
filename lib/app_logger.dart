import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

/// Writes diagnostic logs beside the application executable.
///
/// Windows: <application directory>\\logs\\yyyy-MM-dd\\medialog-photo.log
class AppLogger {
  AppLogger._();

  static File? _file;
  static Future<void> _pendingWrites = Future<void>.value();
  static bool _initialized = false;

  static String? get logFilePath => _file?.path;

  static Future<void> initialize({String? baseDirectory}) async {
    if (_initialized) return;

    final date = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final root = baseDirectory ?? p.dirname(Platform.resolvedExecutable);

    try {
      final directory = Directory(p.join(root, 'logs', date));
      await directory.create(recursive: true);
      final candidateFile =
          File(p.join(directory.path, 'medialog-photo.log'));

      // Probe the actual file, not just the directory. Directory creation
      // alone does not guarantee that the process can append to the log.
      await candidateFile.writeAsString(
        '',
        mode: FileMode.append,
        flush: true,
      );

      _file = candidateFile;
      _initialized = true;
      await info('Logger initialized', {
        'logFile': candidateFile.path,
        'executable': Platform.resolvedExecutable,
        'workingDirectory': Directory.current.path,
        'operatingSystem': Platform.operatingSystem,
        'operatingSystemVersion': Platform.operatingSystemVersion,
        'locale': Platform.localeName,
      });
    } catch (error, stackTrace) {
      stderr.writeln(
        'FATAL: cannot initialize application log beside executable '
        '"$root": $error',
      );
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
  }) =>
      _write('ERROR', message, data, error: error, stackTrace: stackTrace);

  static Future<void> fatal(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) =>
      _write('FATAL', message, data, error: error, stackTrace: stackTrace);

  static Future<void> _write(
    String level,
    String message,
    Map<String, Object?>? data, {
    Object? error,
    StackTrace? stackTrace,
  }) async {
    final timestamp =
        DateFormat('yyyy-MM-dd HH:mm:ss.SSS').format(DateTime.now());
    final buffer = StringBuffer('[$timestamp] [$level] $message');
    if (data != null && data.isNotEmpty) {
      buffer.write(' | ');
      buffer.write(
        data.entries.map((entry) => '${entry.key}=${entry.value}').join(' | '),
      );
    }
    if (error != null) buffer.write('\\nException: $error');
    if (stackTrace != null) buffer.write('\\nStackTrace:\\n$stackTrace');
    final line = '${buffer.toString()}\\n';

    final file = _file;
    if (file == null) {
      stderr.write(line);
      return;
    }

    _pendingWrites = _pendingWrites.then((_) async {
      try {
        await file.writeAsString(
          line,
          mode: FileMode.append,
          flush: true,
        );
      } catch (writeError, writeStack) {
        stderr.writeln(
          'Failed to write application log "${file.path}": $writeError',
        );
        stderr.writeln(writeStack);
        stderr.write(line);
      }
    });
    await _pendingWrites;
  }
}
