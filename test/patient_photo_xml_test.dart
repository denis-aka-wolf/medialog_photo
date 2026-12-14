import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medialog_photo/patient_photo_xml.dart';

void main() {
  late Directory tempDirectory;
  late List<int> bmpBytes;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('medialog_photo_xml_test_');
    bmpBytes = img.encodeBmp(
      img.Image(width: 3, height: 4)..setPixelRgb(1, 1, 120, 80, 40),
    );
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  String payloadFrom(String xml) =>
      RegExp(r'<data_image>([\s\S]*?)</data_image>').firstMatch(xml)!.group(1)!;

  test('writes patient ID and reversible Base64 BMP payload as UTF-8 XML', () async {
    final result = await writePatientPhotoXml(
      destination: File('${tempDirectory.path}/medialog_photo.xml'),
      patientId: 12345,
      bmpBytes: bmpBytes,
    );
    final xmlBytes = await result.readAsBytes();
    final xml = utf8.decode(xmlBytes);
    expect(xml, contains('<PATIENTS_ID>12345</PATIENTS_ID>'));
    expect(xml, isNot(contains('<DATA1_ID>')));
    expect(xml, contains('encoding="UTF-8"'));
    expect(base64Decode(payloadFrom(xml)), orderedEquals(bmpBytes));
    expect(utf8.decode(xmlBytes.take(5).toList()), '<?xml');
  });

  test('supports DIB Base64 without the 14-byte BMP file header', () async {
    final xml = await write(XmlPhotoPayloadFormat.dibBase64);
    expect(base64Decode(payloadFrom(xml)), orderedEquals(bmpBytes.sublist(14)));
  });

  test('supports BMP HEX and decimal byte representations', () async {
    final hexXml = await write(XmlPhotoPayloadFormat.bmpHex);
    final hex = payloadFrom(hexXml);
    final decodedHex = [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
    expect(decodedHex, orderedEquals(bmpBytes));

    final decimalXml = await write(XmlPhotoPayloadFormat.bmpDecimalBytes);
    expect(payloadFrom(decimalXml).split(',').map(int.parse), orderedEquals(bmpBytes));
  });

  test('supports wrapped Base64 and BMP data URI', () async {
    final wrappedXml = await write(XmlPhotoPayloadFormat.bmpBase64Wrapped);
    expect(
      base64Decode(payloadFrom(wrappedXml).replaceAll('\n', '')),
      orderedEquals(bmpBytes),
    );
    final uriXml = await write(XmlPhotoPayloadFormat.bmpDataUri);
    expect(
      base64Decode(payloadFrom(uriXml).replaceFirst('data:image/bmp;base64,', '')),
      orderedEquals(bmpBytes),
    );
  });

  test('omits patient ID in standalone mode', () async {
    final xml = await write(XmlPhotoPayloadFormat.bmpBase64, patientId: null);
    expect(xml, isNot(contains('<PATIENTS_ID>')));
    expect(xml, contains('<data_image>'));
  });

  test('overwrites an existing XML file', () async {
    final file = File('${tempDirectory.path}/medialog_photo.xml');
    await file.writeAsString('old content');
    await writePatientPhotoXml(destination: file, patientId: 7, bmpBytes: bmpBytes);
    expect(await file.readAsString(), contains('<PATIENTS_ID>7</PATIENTS_ID>'));
    expect(await File('${file.path}.tmp').exists(), isFalse);
  });

  test('rejects invalid ID, empty payload and non-BMP bytes', () async {
    final file = File('${tempDirectory.path}/photo.xml');
    await expectLater(
      writePatientPhotoXml(destination: file, patientId: 0, bmpBytes: bmpBytes),
      throwsArgumentError,
    );
    await expectLater(
      writePatientPhotoXml(destination: file, patientId: 1, bmpBytes: []),
      throwsArgumentError,
    );
    await expectLater(
      writePatientPhotoXml(
        destination: file,
        patientId: 1,
        bmpBytes: [0xFF, 0xD8, 0xFF, 0xD9],
      ),
      throwsArgumentError,
    );
    expect(await file.exists(), isFalse);
  });

  Future<String> write(XmlPhotoPayloadFormat format, {int? patientId = 12345}) async {
    final result = await writePatientPhotoXml(
      destination: File('${tempDirectory.path}/${format.name}.xml'),
      patientId: patientId,
      bmpBytes: bmpBytes,
      payloadFormat: format,
    );
    return result.readAsString();
  }
}
