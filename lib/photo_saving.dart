import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import 'patient_photo_xml.dart';

typedef PatientPhotoXmlWriter = Future<File> Function({
  required File destination,
  required int patientId,
  required List<int> jpegBytes,
});

class PhotoSaveResult {
  const PhotoSaveResult({required this.jpegFile, this.xmlFile});

  final File jpegFile;
  final File? xmlFile;
}

class PhotoSavingService {
  PhotoSavingService({
    DateTime Function()? clock,
    PatientPhotoXmlWriter? xmlWriter,
  }) : _clock = clock ?? DateTime.now,
       _xmlWriter = xmlWriter ?? writePatientPhotoXml;

  final DateTime Function() _clock;
  final PatientPhotoXmlWriter _xmlWriter;

  Future<PhotoSaveResult> save({
    required String directory,
    required List<int> jpegBytes,
    int? patientId,
  }) async {
    if (jpegBytes.isEmpty) {
      throw ArgumentError('JPEG data is empty.');
    }
    if (patientId != null && patientId <= 0) {
      throw ArgumentError.value(patientId, 'patientId', 'Must be positive.');
    }
    if (directory.trim().isEmpty) {
      throw ArgumentError.value(directory, 'directory', 'Must not be empty.');
    }

    final targetDirectory = Directory(directory);
    await targetDirectory.create(recursive: true);

    final timestamp = DateFormat('yyyyMMdd_HHmmss_SSS').format(_clock());
    late final File jpegFile;
    late final File? xmlFile;

    if (patientId != null) {
      // Medialog integration uses the patient ID as the stable file name.
      jpegFile = File(p.join(directory, '$patientId.jpeg'));
      xmlFile = File(p.join(directory, '$patientId.xml'));
      // A new capture for the same patient replaces the previous pair.
      if (await xmlFile.exists()) await xmlFile.delete();
    } else {
      var suffix = 0;
      late File candidate;
      while (true) {
        final suffixText = suffix == 0 ? '' : '_$suffix';
        candidate = File(p.join(directory, 'Photo_$timestamp$suffixText.jpg'));
        if (!await candidate.exists()) break;
        suffix++;
      }
      jpegFile = candidate;
      xmlFile = null;
    }

    try {
      await jpegFile.writeAsBytes(jpegBytes, flush: true);
    } catch (_) {
      try {
        if (await jpegFile.exists()) await jpegFile.delete();
      } catch (_) {
        // Preserve the original JPEG write error.
      }
      rethrow;
    }

    if (patientId == null) {
      return PhotoSaveResult(jpegFile: jpegFile);
    }

    try {
      final savedXml = await _xmlWriter(
        destination: xmlFile!,
        patientId: patientId,
        jpegBytes: jpegBytes,
      );
      return PhotoSaveResult(jpegFile: jpegFile, xmlFile: savedXml);
    } catch (_) {
      try {
        if (await jpegFile.exists()) await jpegFile.delete();
      } catch (_) {
        // Preserve the XML error as the primary failure.
      }
      try {
        if (await xmlFile!.exists()) await xmlFile.delete();
      } catch (_) {
        // Preserve the XML error as the primary failure.
      }
      rethrow;
    }
  }
}
