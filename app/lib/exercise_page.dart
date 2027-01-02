import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'catalog_page.dart';
import 'marks.dart';
import 'offline.dart';
import 'pose_track.dart';
import 'provider.dart';
import 'replay.dart';
import 'result.dart';
import 'session.dart';
import 'set_editor.dart';
import 'style.dart';
import 'workout.dart';

/// One exercise before filming it: where the phone goes and what is looked at.
class ExercisePage extends StatefulWidget {
  final History history;
  final Exercise exercise;
  final CoachRequest coach;
  const ExercisePage(
    this.history,
    this.exercise, {
    this.coach = requestCoach,
    super.key,
  });
  @override
  State<ExercisePage> createState() => _ExercisePageState();
}

class _ExercisePageState extends State<ExercisePage> {
  late final tips = loadTips(widget.exercise.id);
  bool loading = false;

  /// The simulated report of this exercise. Nothing is saved.
  Future<void> demo() async {
    if (loading) return;
    loading = true;
    try {
      final report = await example('coach_${widget.exercise.id}');
      // Left while it loaded: the camera or the list may be on screen already.
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(
              leading: const Back(),
              title: const Text('Simulación'),
            ),
            body: SafeArea(
              child: Result(
                report,
                '',
                () => Navigator.pop(context),
                store: widget.history,
                coach: widget.coach,
              ),
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo cargar la simulación.')),
        );
      }
    } finally {
      loading = false;
    }
  }

  Future<void> manual() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            SetEditor(widget.history, widget.exercise.id, widget.exercise.name),
      ),
    );
    if (mounted && saved == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Serie guardada en el historial.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final exercise = widget.exercise;
    return Scaffold(
      appBar: AppBar(leading: const Back()),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: page,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('EXPERIMENTAL', style: mono),
              const SizedBox(height: 8),
              Text(exercise.name, style: title),
              gap,
              Movement(exercise.id),
              const Text('CÁMARA', style: mono),
              const SizedBox(height: 8),
              Text(exercise.view, style: const TextStyle(fontSize: 17)),
              const SizedBox(height: 4),
              Text(exercise.guide, style: const TextStyle(height: 1.4)),
              FutureBuilder(
                future: tips,
                builder: (context, snapshot) => snapshot.data == null
                    ? const SizedBox()
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 24),
                          const Text('QUÉ VAMOS A MIRAR', style: mono),
                          for (final tip in snapshot.data!) ...[
                            const SizedBox(height: 8),
                            Text(tip, style: const TextStyle(height: 1.4)),
                          ],
                        ],
                      ),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => Navigator.of(context)
                  ..pop()
                  ..pop<Choice>((exercise: exercise)),
                child: const Text('Abrir cámara'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: demo,
                child: const Text('Ver informe de ejemplo'),
              ),
              TextButton(
                onPressed: manual,
                child: const Text('Registrar serie a mano'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One fault-free repetition from the middle of a simulated set.
/// It shows where the phone sees the body, not how the exercise has to be done.
class Movement extends StatefulWidget {
  final String exercise;

  /// Height of the figure, which shrinks when its parent gives less.
  final double? height;

  /// Repetitions shown before it rests; null never stops.
  final int? cycles;
  final bool caption;
  const Movement(
    this.exercise, {
    this.height,
    this.cycles,
    this.caption = true,
    super.key,
  });
  @override
  State<Movement> createState() => _MovementState();
}

class _MovementState extends State<Movement>
    with SingleTickerProviderStateMixin {
  late final AnimationController motion;
  (Report, PoseTrack, Rep)? shown;
  bool reduced = false;

  @override
  void initState() {
    super.initState();
    motion = AnimationController(vsync: this);
    load();
  }

  Future<void> load() async {
    try {
      final report = await example(
        'move_${widget.exercise}',
        exercise: widget.exercise,
      );
      final track = PoseTrack.parse(report.raw['replay']).cropped();
      final rep = report.reps[report.reps.length ~/ 2];
      if (!mounted) return;
      setState(() => shown = (report, track, rep));
      play();
    } catch (_) {
      // The card works without the figure.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    reduced = MediaQuery.disableAnimationsOf(context);
    play();
  }

  void play() {
    if (shown case (_, _, final rep)) {
      motion.duration = Duration(milliseconds: rep.end! - rep.start!);
      if (reduced) {
        motion.stop();
        motion.value = (rep.time - rep.start!) / (rep.end! - rep.start!);
      } else if (!motion.isAnimating) {
        motion.repeat(count: widget.cycles);
      }
    }
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = shown;
    if (current == null) return const SizedBox();
    final (report, track, rep) = current;
    final figure = SizedBox(
      height: widget.height ?? 220,
      width: double.infinity,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: motion,
          builder: (context, _) {
            final ms =
                rep.start! + (motion.value * (rep.end! - rep.start!)).round();
            return CustomPaint(
              painter: Skeleton(track, ms),
              foregroundPainter: Joint(
                track,
                ms,
                report.raw['side'],
                report.joint,
              ),
            );
          },
        ),
      ),
    );
    if (!widget.caption) return figure;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Semantics(
        label: 'Ejemplo del movimiento',
        image: true,
        excludeSemantics: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            widget.height == null ? figure : Flexible(child: figure),
            const SizedBox(height: 8),
            const Text(
              'Ejemplo del movimiento',
              style: mono,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
