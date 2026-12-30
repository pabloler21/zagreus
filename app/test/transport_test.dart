import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/session.dart';

void main() {
  test('send raw video to loopback and poll the same job', () async {
    final temp = await Directory.systemTemp.createTemp('zagreus-client');
    final clip = await File('${temp.path}/test.mp4').writeAsBytes([1, 2, 3]);
    addTearDown(() async {
      await clip.delete();
      await temp.delete();
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    const id = '00000000-0000-0000-0000-000000000001';
    var polls = 0;
    server.listen((request) async {
      expect(request.headers.value('authorization'), 'Bearer test-only');
      final reply = <String, dynamic>{'id': id, 'state': 'queued'};
      if (request.method == 'POST') {
        expect(request.uri.path, '/jobs');
        expect(request.headers.contentType?.mimeType, 'video/mp4');
        expect(await request.expand((chunk) => chunk).toList(), [1, 2, 3]);
        request.response.statusCode = 202;
      } else {
        expect(request.uri.path, '/jobs/$id');
        if (++polls == 2) {
          reply['state'] = 'done';
          reply['report'] = {
            'schema': 2,
            'status': 'no_pose',
            'exercise': null,
            'reps': [],
          };
        } else {
          reply['state'] = 'running';
        }
      }
      request.response.write(jsonEncode(reply));
      await request.response.close();
    });
    final progress = <String>[];
    final report = await LocalServer(
      'test-only',
      port: server.port,
      poll: Duration.zero,
    ).analyze(clip.path, progress.add);
    expect(progress.last, 'Analizando el movimiento');
    expect(report.exercise, isNull);
    expect(polls, 2);
  });
}
