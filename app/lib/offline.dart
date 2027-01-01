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

Map<String, Map>? _cards;

/// Every card by exercise id.
Future<Map<String, Map>> loadCards() async {
  if (_cards case final cached?) return cached;
  final sources = await loadRules();
  return _cards = Map.unmodifiable({
    for (final (i, id) in exercises.indexed) id: loadYaml(sources[i]) as Map,
  });
}

Future<String> _coachingSource() =>
    rootBundle.loadString('assets/local/coaching.yaml');

/// Coaching limits, as comparePrevious takes them.
Future<Map> loadCoaching() async => loadYaml(await _coachingSource()) as Map;

/// The three things the card of [exercise] looks at, worded to read before.
Future<List<String>> loadTips(String exercise) async {
  final card = loadYaml(
    await rootBundle.loadString('assets/local/$exercise.yaml'),
  ) as Map;
  return [for (final fault in card['faults'] as List) fault['tip'] as String];
}

/// A demo is evaluated as the exercise it simulates: [exercise], or the one its
/// key starts with (`coach_<exercise>` and the older keys).
Future<Report> example(String key, {String? exercise}) async {
  final name = key.replaceFirst('coach_', '');
  return evaluate(
    jsonDecode(await rootBundle.loadString('assets/local/$key.json')),
    await loadRules(),
    coaching: await _coachingSource(),
    exercise:
        exercise ??
        (key == 'squat_left'
            ? 'squat_side'
            : exercises.where(name.startsWith).firstOrNull),
  );
}

/// [report] did not fit [chosen]: adds what [free], the same set evaluated
/// without an exercise, says it does fit.
Report alsoFits(Report report, Report free, String chosen) {
  final others = [
    ?free.exercise,
    ...free.candidates,
  ].where((id) => id != chosen).toList();
  return others.isEmpty ? report : report.withCandidates(others);
}

/// Whether [report] still waits for the user to say which exercise it was.
bool needsChoice(Report report, String? chosen) =>
    report.candidates.isNotEmpty || chosen == null && report.exercise != null;

class OnDevice implements Analyzer {
  static const channel = MethodChannel('zagreus/frames');
  int _run = 0;

  /// Pose points of a set that still needs its exercise, in memory only.
  Json? _track;
  void cancel() {
    _run++;
    _track = null;
  }

  @override
  Future<Report> choose(String exercise) async {
    final run = _run, track = _track;
    if (track == null) {
      throw const Failure(
        'No hay una serie analizada para volver a evaluar. Grabá o elegí un video.',
      );
    }
    final rules = await loadRules();
    final coaching = await _coachingSource();
    if (run != _run) throw const Failure('Análisis cancelado.');
    final report = evaluate(
      track,
      rules,
      coaching: coaching,
      exercise: exercise,
    );
    if (report.exercise != null) _track = null;
    return report;
  }

  @override
  Future<Report> analyze(
    String path,
    void Function(String) progress, {
    String? exercise,
  }) async {
    cancel();
    final run = _run;
    final Json track;
    final Report report;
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
        if (run != _run) throw const Failure('Análisis cancelado.');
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
      track = {'width': width, 'height': height, 'frames': frames};
      final first = evaluate(
        track,
        rules,
        coaching: coaching,
        exercise: exercise,
      );
      report = exercise != null && first.exercise == null
          ? alsoFits(
              first,
              evaluate(track, rules, coaching: coaching),
              exercise,
            )
          : first;
    } finally {
      try {
        await channel.invokeMethod<void>('close');
      } finally {
        await task.dispose();
      }
    }
    // Kept only for choose(), and not if cancelled while closing.
    if (run == _run && needsChoice(report, exercise)) _track = track;
    return report;
  }
}
