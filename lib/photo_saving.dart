import 'dart:io';

import 'package:path/path.dart' as p;

import 'patient_photo_xml.dart';

typedef PatientPhotoXmlWriter = Future<File> Function({
  required File destination,
  required int? patientId,
  required List<int> bmpBytes,
  required XmlPhotoPayloadFormat payloadFormat,
});

class PhotoSaveResult {
  const PhotoSaveResult({required this.xmlFile});

  final File xmlFile;
}

class PhotoSavingService {
  PhotoSavingService({PatientPhotoXmlWriter? xmlWriter})
    : _xmlWriter = xmlWriter ?? writePatientPhotoXml;

  final PatientPhotoXmlWriter _xmlWriter;

  Future<PhotoSaveResult> save({
    required String directory,
    required List<int> bmpBytes,
    int? patientId,
    XmlPhotoPayloadFormat payloadFormat = XmlPhotoPayloadFormat.bmpBase64,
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
    final destination = File(p.join(directory, 'medialog_photo.xml'));
    final saved = await _xmlWriter(
      destination: destination,
      patientId: patientId,
      bmpBytes: bmpBytes,
      payloadFormat: payloadFormat,
    );
    return PhotoSaveResult(xmlFile: saved);
  }
}
