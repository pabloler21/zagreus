import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'angle.dart';
import 'marks.dart';
import 'pose_track.dart';
import 'session.dart';
import 'style.dart';

class Replay extends StatefulWidget {
  final Report report;
  final String path;

  /// The rep on screen, null between reps.
  final ValueNotifier<int?>? active;

  /// Called once, when the video cannot be shown.
  final VoidCallback? onFailed;
  const Replay(this.report, this.path, {this.active, this.onFailed, super.key});
  @override
  State<Replay> createState() => ReplayState();
}

class ReplayState extends State<Replay> with WidgetsBindingObserver {
  static const channel = MethodChannel('zagreus/replay');
  late final PoseTrack track;
  Timer? clock;
  int? texture;
  int quarterTurns = 0;
  int ms = 0, duration = 0;
  bool failed = false, playing = false, reading = false;
  int seekVersion = 0;

  /// The last rep asked for, also while the video opens.
  int? wanted;
  bool showTrail = true;
  bool get bench => widget.report.family == 'lying_press';

  /// The last rep that contains the current time, null between reps.
  Rep? get activeRep => widget.report.reps
      .where((r) => (r.start ?? r.time) <= ms && ms <= (r.end ?? r.time))
      .lastOrNull;

  /// Never runs during a build: every caller is past an await or a gesture.
  void sync() => widget.active?.value = failed ? null : activeRep?.number;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(open());
  }

  Future<void> open() async {
    try {
      // Out of initState: telling [active] would rebuild its listeners.
      await null;
      if (!mounted) return;
      final source = PoseTrack.parse(widget.report.raw['replay']);
      track = widget.path.isEmpty ? source.cropped() : source;
      if (widget.path.isEmpty) {
        setState(() {
          duration = track.frames.last.$1;
          texture = -1;
        });
        await showWorst();
        return;
      }
      final info = await channel
          .invokeMapMethod<String, dynamic>('open', {
            'path': widget.path,
            'width': track.source.width.toInt(),
            'height': track.source.height.toInt(),
          })
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      setState(() {
        texture = info!['id'];
        duration = info['duration'];
        quarterTurns = info['quarterTurns'] ?? 0;
      });
      await showWorst();
    } catch (_) {
      unavailable();
    }
  }

  Future<void> showWorst() async {
    final first = widget.report.reps.firstOrNull;
    if (first != null) {
      await showRep(wanted ?? widget.report.main?.worst ?? first.number);
    }
  }

  void unavailable() {
    clock?.cancel();
    if (!mounted || failed) return;
    setState(() => failed = true);
    sync();
    widget.onFailed?.call();
  }

  Future<void> read() async {
    if (reading || !playing) return;
    reading = true;
    final version = seekVersion;
    try {
      final pair = await channel.invokeListMethod<dynamic>('position');
      if (mounted && version == seekVersion && playing) {
        setState(() {
          ms = (pair!.first as int).clamp(0, duration);
          playing = pair.last as bool;
        });
        sync();
        if (!playing) clock?.cancel();
      }
    } catch (_) {
      unavailable();
    } finally {
      reading = false;
    }
  }

  Future<void> seek(int value) async {
    seekVersion++;
    setState(() => ms = value.clamp(0, duration));
    sync();
    if (widget.path.isEmpty) return;
    try {
      await channel.invokeMethod<void>('seek', ms);
    } catch (_) {
      unavailable();
    }
  }

  /// Stops on a rep: at its turn when that is what shows the fault.
  Future<void> showRep(int n) async {
    final rep = widget.report.reps.where((r) => r.number == n).firstOrNull;
    if (rep == null || failed) return;
    wanted = n;
    if (texture == null) {
      widget.active?.value = n;
      return;
    }
    if (playing) await toggle();
    if (!mounted || failed || wanted != n) return;
    final main = widget.report.main;
    final atTurn = main != null && main.pauseAtTurn && main.reps.contains(n);
    await seek(atTurn ? rep.time : rep.start ?? 0);
  }

  Future<void> toggle() async {
    final next = !playing;
    clock?.cancel();
    setState(() => playing = next);
    if (widget.path.isEmpty) {
      if (next) {
        if (ms >= duration) ms = 0;
        clock = Timer.periodic(const Duration(milliseconds: 40), (timer) {
          setState(() {
            ms = (ms + 40).clamp(0, duration);
            if (ms == duration) {
              playing = false;
              timer.cancel();
            }
          });
          sync();
        });
      }
      return;
    }
    try {
      if (next && ms >= duration) await seek(0);
      await channel.invokeMethod<void>(next ? 'play' : 'pause');
      if (next && mounted && playing) {
        clock = Timer.periodic(const Duration(milliseconds: 40), (_) => read());
      }
    } catch (_) {
      unavailable();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (playing && state != AppLifecycleState.resumed) unawaited(toggle());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    clock?.cancel();
    if (widget.path.isNotEmpty) {
      unawaited(channel.invokeMethod<void>('close').catchError((Object _) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return const Text(
        'El video local no está disponible. Podés ver el informe.',
      );
    }
    // The layout is the final one while it opens: nothing below may jump.
    final ready = texture != null;
    final rep = bench ? activeRep : null;
    final main = widget.report.main;
    // A fault that is not of a joint, as the torso's, highlights none.
    final joint = main == null ? widget.report.joint : main.joint;
    return Column(
      children: [
        SizedBox(
          height: (MediaQuery.sizeOf(context).height * .38).clamp(220, 360),
          child: !ready
              ? const Center(child: CircularProgressIndicator())
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    if (widget.path.isNotEmpty)
                      Center(
                        child: AspectRatio(
                          aspectRatio: track.source.aspectRatio,
                          child: defaultTargetPlatform == TargetPlatform.iOS
                              ? const UiKitView(viewType: 'zagreus/player')
                              : RotatedBox(
                                  quarterTurns: quarterTurns,
                                  child: Texture(textureId: texture!),
                                ),
                        ),
                      ),
                    IgnorePointer(
                      child: CustomPaint(
                        // Skeleton draws the body; the measured joint goes on top.
                        painter: Skeleton(track, ms),
                        foregroundPainter: joint == null
                            ? null
                            : Joint(
                                track,
                                ms,
                                widget.report.raw['side'],
                                joint,
                              ),
                      ),
                    ),
                    if (bench && showTrail)
                      IgnorePointer(
                        child: CustomPaint(
                          painter: Trail(
                            track,
                            rep == null
                                ? const []
                                : track.trail(
                                    // Wrists 15 and 16 in the 11..32 track.
                                    widget.report.raw['side'] == 'left' ? 4 : 5,
                                    rep.start ?? rep.time,
                                    rep.time,
                                    min(ms, rep.end ?? rep.time),
                                  ),
                          ),
                        ),
                      ),
                    IgnorePointer(
                      child: CustomPaint(
                        painter: LimitAngle(track, ms, widget.report),
                      ),
                    ),
                  ],
                ),
        ),
        Row(
          children: [
            IconButton(
              tooltip: playing ? 'Pausar' : 'Reproducir',
              onPressed: ready ? toggle : null,
              icon: Glyph(playing ? Mark.pause : Mark.play),
            ),
            Expanded(
              child: Slider(
                value: ms.toDouble(),
                max: duration.toDouble(),
                onChanged: ready ? (v) => seek(v.round()) : null,
                semanticFormatterCallback: (v) => timestamp(v.round()),
              ),
            ),
            Text(timestamp(ms), style: mono),
          ],
        ),
        if (bench) ...[
          const Text(
            'Recorrido de la muñeca · Vista lateral',
            textAlign: TextAlign.center,
            style: mono,
          ),
          const SizedBox(height: 8),
          const Wrap(
            alignment: WrapAlignment.center,
            spacing: 24,
            runSpacing: 8,
            children: [
              _Swatch('Bajada', 'línea fina punteada', ascent: false),
              _Swatch('Subida', 'línea gruesa continua', ascent: true),
            ],
          ),
          TextButton(
            onPressed: () => setState(() => showTrail = !showTrail),
            child: Text(showTrail ? 'Ocultar recorrido' : 'Mostrar recorrido'),
          ),
        ],
      ],
    );
  }
}

/// The two segments that meet at the joint the reps are counted on.
class Joint extends CustomPainter {
  final PoseTrack track;
  final int time;
  final String side, joint;
  const Joint(this.track, this.time, this.side, this.joint);

  /// Left side; the right one is each point plus one.
  List<(int, int)> get links => switch (joint) {
    'knee' => const [(23, 25), (25, 27)],
    'hip' => const [(11, 23), (23, 25)],
    'armpit' => const [(11, 13), (11, 23)],
    _ => const [(11, 13), (13, 15)],
  };

  @override
  void paint(Canvas canvas, Size size) {
    final frame = track.at(time);
    if (frame == null) return;
    final box = track.bounds(size);
    final pen = Paint()
      ..color = bone
      ..strokeWidth = 4;
    canvas.save();
    canvas.clipRect(box);
    for (final offset in [if (side != 'right') 0, if (side != 'left') 1]) {
      for (final (a, b) in links) {
        final start = frame[a + offset - 11], end = frame[b + offset - 11];
        if (start == null || end == null) continue;
        final p = track.project(start, box), q = track.project(end, box);
        canvas.drawLine(p, q, pen);
        for (final point in [p, q]) {
          canvas.drawRect(
            Rect.fromCenter(center: point, width: 8, height: 8),
            pen,
          );
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(Joint old) =>
      old.track != track ||
      old.time != time ||
      old.side != side ||
      old.joint != joint;
}

class _Swatch extends StatelessWidget {
  final String label, pattern;
  final bool ascent;
  const _Swatch(this.label, this.pattern, {required this.ascent});

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label: $pattern',
    excludeSemantics: true,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(size: const Size(32, 12), painter: _Sample(ascent)),
        const SizedBox(width: 8),
        Text(label),
      ],
    ),
  );
}

class _Sample extends CustomPainter {
  final bool ascent;
  const _Sample(this.ascent);

  @override
  void paint(Canvas canvas, Size size) => stroke(canvas, [
    Offset(0, size.height / 2),
    Offset(size.width, size.height / 2),
  ], ascent);

  @override
  bool shouldRepaint(_Sample old) => old.ascent != ascent;
}
