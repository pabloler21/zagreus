import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:yaml/yaml.dart';

import 'rules.dart';
import 'session.dart';

Future<List<String>> loadRules() => Future.wait([
  for (final name in exercises)
    rootBundle.loadString('assets/local/$name.yaml'),
]);

Future<String> _coachingSource() =>
    rootBundle.loadString('assets/local/coaching.yaml');

/// Coaching limits, as comparePrevious takes them.
Future<Map> loadCoaching() async => loadYaml(await _coachingSource()) as Map;

Future<Report> example(String key) async => evaluate(
  jsonDecode(await rootBundle.loadString('assets/local/$key.json')),
  await loadRules(),
  coaching: await _coachingSource(),
);

class OnDevice implements Analyzer {
  static const channel = MethodChannel('zagreus/frames');
  bool _cancelled = false;
  void cancel() => _cancelled = true;

  @override
  Future<Report> analyze(String path, void Function(String) progress) async {
    _cancelled = false;
    progress('Preparando el análisis local');
    final rules = await loadRules();
    final coaching = await _coachingSource();
    final bytes = await rootBundle.load('assets/local/pose.task');
    final task = await PoseLandmarker.create(
      PoseLandmarkerOptions(
        modelBytes: bytes.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        ),
        runningMode: RunningMode.video,
      ),
    );
    try {
      final duration = await channel.invokeMethod<int>('open', path);
      if (duration == null || duration <= 0 || duration > 61000) {
        throw const Failure('Revisá la duración del video.');
      }
      final frames = <Json>[];
      int? width, height;
      for (var i = 0; ; i++) {
        if (_cancelled) throw const Failure('Análisis cancelado.');
        final t = (i * 1000 / 15).round();
        if (t >= duration || t >= 60000) break;
        if (i % 15 == 0) {
          progress('Analizando en el celular · ${t * 100 ~/ duration}%');
        }
        final frame = await channel.invokeListMethod<dynamic>('frame', t);
        if (frame == null) {
          frames.add({'t_ms': t, 'landmarks': null});
          continue;
        }
        width ??= frame[0] as int;
        height ??= frame[1] as int;
        if (width != frame[0] || height != frame[1]) {
          throw const Failure('Cambió la orientación durante la serie.');
        }
        final image = VisionImage.fromPixels(
          pixels: frame[2],
          width: width,
          height: height,
          format: VisionPixelFormat.rgba,
        );
        final result = await task.detectForVideo(
          image,
          timestampMilliseconds: t,
        );
        final person = result.poseLandmarks.firstOrNull;
        frames.add({
          't_ms': t,
          'landmarks': person == null
              ? null
              : [
                  for (final p in person) [p.x, p.y, p.z, p.visibility ?? 0.0],
                ],
        });
      }
      if (width == null) throw const Failure('No pudimos leer el video.');
      return evaluate(
        {'width': width, 'height': height, 'frames': frames},
        rules,
        coaching: coaching,
      );
    } finally {
      try {
        await channel.invokeMethod<void>('close');
      } finally {
        await task.dispose();
      }
    }
  }
}
