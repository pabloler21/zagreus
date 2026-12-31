import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef Json = Map<String, dynamic>;

class Failure implements Exception {
  final String message;
  const Failure(this.message);
}

class Rep {
  final int number, time;
  final double? score;
  final String? error, cue;
  final double? excess;
  const Rep(
    this.number,
    this.time,
    this.score,
    this.error,
    this.cue,
    this.excess,
  );
}

class Report {
  final String? exercise;
  final String? message;
  final double? score;
  final List<Rep> reps;
  final Json raw;
  Report._(this.exercise, this.message, this.score, this.reps, this.raw);

  factory Report.parse(Json data) {
    const invalid = FormatException('Invalid analysis report');
    if (data['schema'] != 2 || data['reps'] is! List) throw invalid;
    final reps = data['reps'] as List;
    final exercise = data['exercise'];
    if (exercise == null) {
      if (reps.isNotEmpty ||
          data['feedback'] != null ||
          !const {
            'unknown',
            'ambiguous',
            'unsupported_view',
            'no_pose',
          }.contains(data['status'])) {
        throw invalid;
      }
      return Report._(null, data['message'] as String?, null, [], data);
    }
    const metrics = {
      'curl_side': 'upper_arm_drift',
      'squat_side': 'short_squat',
      'shoulder_press_front': 'uneven_extension',
    };
    final metric = metrics[exercise];
    final feedback = data['feedback'];
    if (metric == null ||
        data['status'] != 'recognized' ||
        reps.isEmpty ||
        feedback is! Json ||
        feedback['experimental'] != true) {
      throw invalid;
    }
    final measurements = feedback['reps'];
    if (measurements is! List || measurements.length != reps.length) {
      throw invalid;
    }
    double? score(dynamic v) {
      if (v == null) return null;
      if (v is! num || !v.isFinite || v < 0 || v > 10) throw invalid;
      return v.toDouble();
    }

    final items = <Rep>[];
    for (var i = 0; i < reps.length; i++) {
      final r = reps[i], m = measurements[i];
      if (r['n'] != i + 1 ||
          m['rep_id'] != i + 1 ||
          m['metric'] != metric ||
          r['turn_ms'] is! int ||
          m['t_ms'] != r['turn_ms']) {
        throw invalid;
      }
      final flags = m['flags'] as List;
      if (flags.length > 1) throw invalid;
      final f = flags.firstOrNull;
      if (f != null &&
          (f['error_id'] != metric ||
              f['cue'] is! String ||
              f['excess_deg'] is! num ||
              f['excess_deg'] <= 0 ||
              m['score'] == null)) {
        throw invalid;
      }
      items.add(
        Rep(
          i + 1,
          r['turn_ms'],
          score(m['score']),
          f?['error_id'],
          f?['cue'],
          (f?['excess_deg'] as num?)?.toDouble(),
        ),
      );
    }
    return Report._(exercise, null, score(feedback['score']), items, data);
  }
}

abstract interface class Analyzer {
  Future<Report> analyze(String path, void Function(String) progress);
}

class LocalServer implements Analyzer {
  final String token;
  final int port;
  final Duration poll;
  LocalServer(
    this.token, {
    this.port = 8000,
    this.poll = const Duration(milliseconds: 600),
  });

  @override
  Future<Report> analyze(String path, void Function(String) progress) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    client.findProxy = (_) => 'DIRECT';
    final clock = Stopwatch()..start();
    Future<Json> send(String url, {File? file}) async {
      final req = await client.openUrl(
        file == null ? 'GET' : 'POST',
        Uri.http('127.0.0.1:$port', url),
      );
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (file != null) {
        req.headers.contentType = ContentType('video', 'mp4');
        req.contentLength = await file.length();
        await req.addStream(file.openRead());
      }
      final res = await req.close();
      if (res.statusCode == 401) {
        throw const Failure('Revisá el token del servidor local.');
      }
      if (res.statusCode == 413) {
        throw const Failure(
          'El archivo supera el límite. Grabá una serie más corta.',
        );
      }
      if (res.statusCode != 200 && res.statusCode != 202) {
        throw const Failure('El servidor no pudo procesar la serie.');
      }
      return jsonDecode(await utf8.decoder.bind(res).join()) as Json;
    }

    Future<Report> run() async {
      progress('Enviando la serie');
      final job = await send('/jobs', file: File(path));
      final id = job['id'];
      if (id is! String || !RegExp(r'^[a-f0-9-]{36}$').hasMatch(id)) {
        throw const FormatException();
      }
      while (clock.elapsed.inSeconds < 120) {
        final current = await send('/jobs/$id');
        if (current['id'] != id) throw const FormatException();
        switch (current['state']) {
          case 'done':
            return Report.parse(current['report'] as Json);
          case 'failed':
            throw Failure(
              current['error'] == 'too_long'
                  ? 'La serie supera los 60 segundos.'
                  : 'No pudimos analizar el video. Volvé a grabar.',
            );
          case 'queued':
            progress('En espera');
          case 'running':
            progress('Analizando el movimiento');
          default:
            throw const FormatException();
        }
        await Future<void>.delayed(poll);
      }
      throw TimeoutException('analysis');
    }

    try {
      return await run().timeout(const Duration(minutes: 2));
    } finally {
      client.close(force: true);
    }
  }
}
