import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zagreus/provider.dart';

/// Sends every connection to a local server: nothing reaches the provider.
class _Local extends HttpOverrides {
  final int port;
  _Local(this.port);
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (_, _, _) =>
            Socket.startConnect(InternetAddress.loopbackIPv4, port);
}

void main() {
  test('a model that does not reason is asked again without it', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({
      'openrouter_key': 'fake',
      'openrouter_model': 'a/b',
    });
    final bodies = <Map>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      bodies.add(body);
      request.response.statusCode = body['reasoning'] == null ? 200 : 404;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {
                'content': jsonEncode({
                  'points': [
                    {
                      'evidence': 'steady',
                      'observation': 'Las mediciones cambiaron poco.',
                      'why': 'El peso te alcanzó para toda la serie.',
                      'suggestion': 'Anotá el peso que usaste.',
                    },
                  ],
                }),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final points = await HttpOverrides.runWithHttpOverrides(
      () => requestCoach({
        'patterns': [
          {
            'id': 'steady',
            'reps': <int>[],
            'side': null,
            'from': null,
            'to': null,
            'unit': 'deg',
          },
        ],
      }),
      _Local(server.port),
    );
    expect(points, hasLength(1));
    expect(
      [for (final b in bodies) b['reasoning']],
      [
        {'effort': 'low'},
        null,
      ],
    );
  });
}
