import 'dart:io';

import 'package:path/path.dart' as p;

import 'patient_photo_sql.dart';
import 'patient_photo_xml.dart';

typedef PatientPhotoXmlWriter = Future<File> Function({
  required File destination,
  required int? patientId,
  required List<int> bmpBytes,
});

typedef PatientPhotoSqlWriter = Future<File> Function({
  required File destination,
  required int patientId,
  required List<int> bmpBytes,
});

class PhotoSaveResult {
  const PhotoSaveResult({required this.xmlFile, this.sqlFile});

  final File xmlFile;
  final File? sqlFile;
}

class PhotoSavingService {
  PhotoSavingService({
    PatientPhotoXmlWriter? xmlWriter,
    PatientPhotoSqlWriter? sqlWriter,
  }) : _xmlWriter = xmlWriter ?? writePatientPhotoXml,
       _sqlWriter = sqlWriter ?? writePatientPhotoSql;

  final PatientPhotoXmlWriter _xmlWriter;
  final PatientPhotoSqlWriter _sqlWriter;

  Future<PhotoSaveResult> save({
    required String directory,
    required List<int> bmpBytes,
    int? patientId,
  }) async {
    if (bmpBytes.isEmpty) throw ArgumentError('BMP data is empty.');
    validateBmpBytes(bmpBytes);
    if (patientId != null && patientId <= 0) {
      throw ArgumentError.value(patientId, 'patientId', 'Must be positive.');
    }
    if (directory.trim().isEmpty) {
      throw ArgumentError.value(directory, 'directory', 'Must not be empty.');
    }

    await Directory(directory).create(recursive: true);
    final xmlDestination = File(p.join(directory, 'medialog_photo.xml'));
    final savedXml = await _xmlWriter(
      destination: xmlDestination,
      patientId: patientId,
      bmpBytes: bmpBytes,
    );

    File? savedSql;
    if (patientId != null) {
      final sqlDestination = File(p.join(directory, 'medialog_photo.sql'));
      savedSql = await _sqlWriter(
        destination: sqlDestination,
        patientId: patientId,
        bmpBytes: bmpBytes,
      );
    }

    return PhotoSaveResult(xmlFile: savedXml, sqlFile: savedSql);
  }
}
