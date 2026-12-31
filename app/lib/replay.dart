import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'pose_track.dart';
import 'session.dart';
import 'style.dart';

class Replay extends StatefulWidget {
  final Report report;
  final String path;
  const Replay(this.report, this.path, {super.key});
  @override
  State<Replay> createState() => _ReplayState();
}

class _ReplayState extends State<Replay> with WidgetsBindingObserver {
  static const channel = MethodChannel('zagreus/replay');
  late final PoseTrack track;
  Timer? clock;
  int? texture;
  int quarterTurns = 0;
  int ms = 0, duration = 0;
  bool failed = false, playing = false, reading = false;
  int seekVersion = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(open());
  }

  Future<void> open() async {
    try {
      final source = PoseTrack.parse(widget.report.raw['replay']);
      track = widget.path.isEmpty ? source.cropped() : source;
      if (widget.path.isEmpty) {
        duration = track.frames.last.$1;
        texture = -1;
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
    } catch (_) {
      unavailable();
    }
  }

  void unavailable() {
    clock?.cancel();
    if (mounted) setState(() => failed = true);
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
    if (widget.path.isEmpty) return;
    try {
      await channel.invokeMethod<void>('seek', ms);
    } catch (_) {
      unavailable();
    }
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
    if (texture == null) return const LinearProgressIndicator();
    return Column(
      children: [
        SizedBox(
          height: widget.path.isEmpty ? 220 : 320,
          child: Stack(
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
                  painter: Skeleton(
                    track,
                    ms,
                    widget.report.raw['side'],
                    leg: widget.report.exercise == 'squat_side',
                  ),
                ),
              ),
            ],
          ),
        ),
        Row(
          children: [
            TextButton(
              onPressed: toggle,
              child: Text(playing ? 'Pausar' : 'Reproducir'),
            ),
            Expanded(
              child: Slider(
                value: ms.toDouble(),
                max: duration.toDouble(),
                onChanged: (v) => seek(v.round()),
              ),
            ),
            Text(timestamp(ms), style: mono),
          ],
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final r in widget.report.reps)
                TextButton(
                  onPressed: () => seek(r.time),
                  child: Text('Rep ${two(r.number)}'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
