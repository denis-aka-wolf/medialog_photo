import 'dart:io';

import 'package:medialog_photo/patient_photo_xml.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 2) {
    stderr.writeln(
      'Usage: dart run scripts/generate_ansi_probe.dart PATIENTS_ID OUTPUT_DIRECTORY',
    );
    exitCode = 64;
    return;
  }

  final patientId = int.tryParse(arguments[0]);
  if (patientId == null || patientId <= 0) {
    stderr.writeln('PATIENTS_ID must be a positive integer.');
    exitCode = 64;
    return;
  }

  final directory = Directory(arguments[1]);
  await directory.create(recursive: true);
  final destination = File(
    '${directory.path}${Platform.pathSeparator}medialog_photo.xml',
  );

  final result = await writeAnsiStringXmlProbe(
    destination: destination,
    patientId: patientId,
  );
  stdout.writeln('Diagnostic XML created: ${result.path}');
  stdout.writeln('Payload bytes represented: ${ansiStringXmlProbeBytes().length}');
  stdout.writeln(
    'This is a diagnostic probe, not a photograph. Import it only into a test database.',
  );
}
