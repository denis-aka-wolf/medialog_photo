import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medialog_photo/patient_photo_xml.dart';
import 'package:medialog_photo/photo_workflow.dart';

void main() {
  late Directory tempDirectory;
  late List<int> bmpBytes;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('medialog_photo_xml_test_');
    final source = img.Image(width: 3, height: 4)
      ..setPixelRgb(1, 1, 120, 80, 40);
    bmpBytes = encodeBmp24Bit(source);
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  String elementFrom(String xml, String name) =>
      RegExp('<$name>([\\\\s\\\\S]*?)</$name>').firstMatch(xml)!.group(1)!;

  test('writes image payload in Base64, hex, decimal-byte and binary forms', () async {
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

    expect(base64Decode(elementFrom(xml, 'data_image')), orderedEquals(bmpBytes));
    expect(base64Decode(elementFrom(xml, 'data_image_base64')), orderedEquals(bmpBytes));

    final expectedHex = bmpBytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    expect(elementFrom(xml, 'data_image_hex'), expectedHex);
    expect(elementFrom(xml, 'data_image_bmp_hex'), expectedHex);

    final expectedDecimal = bmpBytes.join(',');
    expect(elementFrom(xml, 'data_image_byte'), expectedDecimal);
    expect(elementFrom(xml, 'data_image_bmp_byte'), expectedDecimal);

    final binary = elementFrom(xml, 'data_image_binary');
    expect(binary, bmpBytes.map((byte) => byte.toRadixString(2).padLeft(8, '0')).join());
    expect(binary.length, bmpBytes.length * 8);
    expect(utf8.decode(xmlBytes.take(5).toList()), '<?xml');
  });

  test('writes BMP dimensions, format, size and technical metadata', () async {
    final result = await writePatientPhotoXml(
      destination: File('${tempDirectory.path}/metadata.xml'),
      patientId: 12345,
      bmpBytes: bmpBytes,
    );
    final xml = await result.readAsString();
    final data = ByteData.sublistView(Uint8List.fromList(bmpBytes));
    expect(elementFrom(xml, 'image_width'), data.getInt32(18, Endian.little).toString());
    expect(elementFrom(xml, 'image_height'), data.getInt32(22, Endian.little).abs().toString());
    expect(elementFrom(xml, 'image_format'), 'BMP');
    expect(elementFrom(xml, 'image_mime_type'), 'image/bmp');
    expect(elementFrom(xml, 'image_size_bytes'), bmpBytes.length.toString());
    expect(elementFrom(xml, 'image_bits_per_pixel'), '24');
    expect(elementFrom(xml, 'image_color_planes'), '1');
    expect(elementFrom(xml, 'image_compression'), 'BI_RGB');
    expect(elementFrom(xml, 'image_compression_code'), '0');
    expect(elementFrom(xml, 'image_pixel_offset'), '54');
    expect(elementFrom(xml, 'image_dib_header_size'), '40');
    expect(elementFrom(xml, 'image_data_size'), data.getUint32(34, Endian.little).toString());
    expect(elementFrom(xml, 'image_file_size'), bmpBytes.length.toString());
    expect(elementFrom(xml, 'image_orientation'), 'bottom-up');
  });

  test('encodes the exact 24-bit BI_RGB BMP profile', () {
    final data = ByteData.sublistView(Uint8List.fromList(bmpBytes));
    expect(bmpBytes.take(2), [0x42, 0x4D]);
    expect(data.getUint32(14, Endian.little), 40);
    expect(data.getInt32(18, Endian.little), 3);
    expect(data.getInt32(22, Endian.little), 4);
    expect(data.getUint16(26, Endian.little), 1);
    expect(data.getUint16(28, Endian.little), 24);
    expect(data.getUint32(30, Endian.little), 0);
    expect(data.getUint32(10, Endian.little), 54);
    expect(bmpBytes.length, 54 + 12 * 4);
    expect(() => validateBmpBytes(bmpBytes), returnsNormally);
  });

  test('omits patient ID in standalone mode', () async {
    final result = await writePatientPhotoXml(
      destination: File('${tempDirectory.path}/standalone.xml'),
      patientId: null,
      bmpBytes: bmpBytes,
    );
    final xml = await result.readAsString();
    expect(xml, isNot(contains('<PATIENTS_ID>')));
    expect(xml, contains('<data_image>'));
    expect(xml, contains('<data_image_base64>'));
    expect(xml, contains('<data_image_hex>'));
    expect(xml, contains('<data_image_byte>'));
    expect(xml, contains('<data_image_binary>'));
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

  test('rejects BMP profiles other than 24-bit BI_RGB', () {
    final invalid = Uint8List.fromList(bmpBytes);
    ByteData.sublistView(invalid).setUint16(28, 32, Endian.little);
    expect(() => validateBmpBytes(invalid), throwsArgumentError);
  });

  test('writes XML character-reference probe for every XML-safe byte', () async {
    final result = await writeAnsiStringXmlProbe(
      destination: File('${tempDirectory.path}/medialog_photo.xml'),
      patientId: 12345,
    );
    final xml = await result.readAsString();
    final bytes = ansiStringXmlProbeBytes();

    expect(bytes, hasLength(227));
    expect(bytes.take(4), [0x09, 0x0A, 0x0D, 0x20]);
    expect(bytes.last, 0xFF);
    expect(xml, contains('<PATIENTS_ID>12345</PATIENTS_ID>'));
    expect(
      xml,
      contains('<data_image>${bytes.map((byte) => '&#x${byte.toRadixString(16).padLeft(2, '0').toUpperCase()};').join()}</data_image>'),
    );
    expect(xml, isNot(contains('&#x00;')));
    expect(xml, isNot(contains('&#x01;')));
  });

  test('rejects invalid patient ID for AnsiString probe', () async {
    await expectLater(
      writeAnsiStringXmlProbe(
        destination: File('${tempDirectory.path}/probe.xml'),
        patientId: 0,
      ),
      throwsArgumentError,
    );
  });
}
