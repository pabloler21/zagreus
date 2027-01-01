import 'dart:io';
import 'dart:typed_data' show Endian;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/offline.dart';
import 'package:zagreus/session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const source = String.fromEnvironment('SYNTHETIC_RGBA');
  test(
    'synthetic press pixels run through native MediaPipe and local rules',
    () async {
      final file = File(source).openSync();
      final head = ByteData.sublistView(file.readSync(8));
      final w = head.getUint32(0, Endian.little),
          h = head.getUint32(4, Endian.little);
      final size = w * h * 4;
      final count = (file.lengthSync() - 8) ~/ size;
      var closed = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(OnDevice.channel, (call) async {
            switch (call.method) {
              case 'open':
                return (count * 1000 / 15).round();
              case 'frame':
                return [w, h, file.readSync(size)];
              case 'close':
                closed = true;
                file.closeSync();
                return null;
              default:
                throw UnsupportedError(call.method);
            }
          });
      final device = OnDevice();
      final report = await device.analyze(
        'synthetic',
        (_) {},
        exercise: 'shoulder_press_front',
      );
      expect(closed, isTrue);
      expect(report.exercise, 'shoulder_press_front', reason: report.message);
      expect(report.reps, isNotEmpty);
      // The exercise was known: no body points stay to choose again.
      await expectLater(
        device.choose('shoulder_press_front'),
        throwsA(isA<Failure>()),
      );
    },
    skip: source.isEmpty,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
