import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'catalog_page.dart';
import 'exercise_page.dart';
import 'coaching.dart';
import 'set_editor.dart';
import 'recorder.dart';
import 'history.dart';
import 'rank_block.dart';
import 'result.dart';
import 'session.dart';
import 'style.dart';
import 'storage.dart';
import 'welcome.dart';
import 'provider.dart';
import 'offline.dart';
import 'marks.dart';
import 'start.dart';
import 'strength.dart';

void main() {
  final history = LocalHistory();
  runApp(
    MaterialApp(
      theme: night,
      debugShowCheckedModeBanner: false,
      home: Welcome(
        history,
        Capture(
          recorder: PhoneRecorder(),
          analyzer: OnDevice(),
          history: history,
        ),
      ),
    ),
  );
}

enum Stage {
  setup,
  opening,
  ready,
  starting,
  recording,
  stopping,
  waiting,
  confirm,
  result,
  error,
  leaving,
}

class Capture extends StatefulWidget {
  final Recorder recorder;
  final Analyzer analyzer;
  final History? history;
  final CoachRequest coach;
  const Capture({
    required this.recorder,
    required this.analyzer,
    this.history,
    this.coach = requestCoach,
    super.key,
  });
  @override
  State<Capture> createState() => _CaptureState();
}

class _CaptureState extends State<Capture> with WidgetsBindingObserver {
  late final history = widget.history ?? History();

  /// The bottom bar's destination, shown only in [Stage.setup].
  int tab = 0;
  int visit = 0;

  Exercise? expected;

  /// The list, then the camera with what was picked. [restore] brings the list
  /// back at once, with [card] on top, when leaving the camera preview.
  Future<void> pick({Exercise? card, bool restore = false}) async {
    final navigator = Navigator.of(context);
    Route<T> route<T>(WidgetBuilder builder) => restore
        ? _Restored<T>(builder: builder)
        : MaterialPageRoute<T>(builder: builder);
    final picked = navigator.push(
      route<Choice>((_) => CatalogPage(history, coach: widget.coach)),
    );
    if (card != null) {
      unawaited(
        navigator.push(
          route<void>((_) => ExercisePage(history, card, coach: widget.coach)),
        ),
      );
    }
    final choice = await picked;
    if (!mounted) return;
    if (choice == null) {
      setState(() => visit++);
      return;
    }
    expected = choice.exercise;
    await open();
  }

  Stage stage = Stage.setup;
  Timer? timer;
  int elapsed = 0, generation = 0;
  String message = '', path = '';
  Report? report;
  Entry? saved;

  /// The name of [saved]'s exercise when it has a rank, else null.
  String? rankName;
  Pattern? previousChange;
  bool confirming = false;
  Future<void>? analysis;
  Future<void>? opening;
  Map<String, Exercise> exercisesById = {};

  /// What the question offers, the recent ones first.
  List<String> offered = const [];
  bool active(int id) => mounted && generation == id;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> discard() async {
    final previous = path;
    path = '';
    if (previous.isNotEmpty) {
      try {
        await File(previous).delete();
      } on FileSystemException {
        /* Already cleared by the platform. */
      }
    }
  }

  @override
  void dispose() {
    generation++;
    timer?.cancel();
    if (stage == Stage.waiting || stage == Stage.confirm) dropPoints();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(widget.recorder.close());
    unawaited(discard());
    super.dispose();
  }

  /// Cancels the analysis and drops the body points kept for choosing.
  void dropPoints() {
    if (widget.analyzer case final OnDevice analyzer) analyzer.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached) &&
        {
          Stage.ready,
          Stage.starting,
          Stage.recording,
          Stage.opening,
        }.contains(stage)) {
      generation++;
      timer?.cancel();
      unawaited(widget.recorder.close());
      setState(() {
        stage = Stage.error;
        message = 'Se interrumpió la cámara. Volvé a abrirla.';
      });
    }
  }

  void fail(int id, String text) {
    if (!active(id)) return;
    timer?.cancel();
    unawaited(widget.recorder.close());
    setState(() {
      message = text;
      stage = Stage.error;
    });
  }

  Future<void> open() async {
    const from = {Stage.setup, Stage.error, Stage.result};
    if (!from.contains(stage)) return;
    final id = ++generation;
    setState(() {
      stage = Stage.opening;
      elapsed = 0;
      report = null;
      saved = null;
      previousChange = null;
      message = '';
    });
    await discard();
    if (!active(id)) return;
    // A previous open can finish late after a lifecycle interruption.
    await opening;
    if (!active(id)) return;
    await (opening = prepareCamera(id, widget.recorder));
  }

  Future<void> prepareCamera(int id, Recorder recorder) async {
    try {
      await recorder.open();
      if (active(id)) {
        setState(() => stage = Stage.ready);
      } else {
        await recorder.close();
      }
    } catch (_) {
      fail(id, 'No pudimos abrir la cámara. Revisá el permiso en Ajustes.');
    }
  }

  Future<void> start() async {
    if (stage != Stage.ready) return;
    final id = generation;
    setState(() => stage = Stage.starting);
    try {
      await widget.recorder.start();
      if (!active(id)) return;
      setState(() => stage = Stage.recording);
      timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!active(id)) return;
        setState(() => elapsed = t.tick);
        if (elapsed >= 60) unawaited(stop());
      });
    } catch (_) {
      fail(id, 'No se pudo iniciar la grabación.');
    }
  }

  Future<void> stop() async {
    if (stage != Stage.recording) return;
    timer?.cancel();
    final id = generation;
    setState(() => stage = Stage.stopping);
    try {
      path = await widget.recorder.stop();
      await widget.recorder.close();
      if (!active(id)) {
        await discard();
        return;
      }
      await runAnalysis();
    } catch (_) {
      fail(id, 'No se pudo guardar la serie.');
    }
  }

  Future<void> runAnalysis() async {
    if (stage != Stage.stopping && stage != Stage.error) return;
    await (analysis = submit());
  }

  Future<void> submit() async {
    final id = ++generation;
    setState(() {
      stage = Stage.waiting;
      message = 'Preparando la serie';
    });
    try {
      final chosen = expected;
      final result = await widget.analyzer.analyze(path, (text) {
        if (active(id) && stage == Stage.waiting) {
          setState(() => message = text);
        }
      }, exercise: chosen?.id);
      if (!active(id)) return;
      final others = [?result.exercise, ...result.candidates]
        ..remove(chosen?.id);
      final matched = chosen != null && result.exercise == chosen.id;
      if (chosen != null && !matched && others.isEmpty) {
        setState(() => showUnscored(chosen, result));
        return;
      }
      // Without a match the video only suggests: ask before scoring or saving.
      if (!matched && others.isNotEmpty) {
        exercisesById = await loadCatalog();
        final recent = await readRecents(history, exercisesById);
        if (!active(id)) return;
        setState(() {
          report = result;
          offered = [
            ...others.where(recent.contains),
            ...others.where((e) => !recent.contains(e)),
          ];
          message = '';
          stage = Stage.confirm;
        });
        return;
      }
      await keep(result, id);
    } on Failure catch (e) {
      fail(id, e.message);
    } catch (_) {
      fail(
        id,
        'No pudimos analizar el video. Revisá el archivo y volvé a intentar.',
      );
    }
  }

  /// The report without a score for a set that stays as [chosen].
  void showUnscored(Exercise chosen, Report result) {
    final why = result.exercise == null
        ? result.message
        : 'El movimiento no coincide con ${chosen.name}.';
    report = Report.parse({
      'schema': 2,
      'exercise': null,
      'status': 'unknown',
      'reps': [],
      'message': '$why\n\n${chosen.name} · ${chosen.view}. ${chosen.guide}',
    });
    stage = Stage.result;
  }

  /// Nothing is saved, and a choice still being measured is dropped.
  void keepChosen() {
    if (stage != Stage.confirm) return;
    generation++;
    dropPoints();
    setState(() {
      message = '';
      showUnscored(expected!, report!);
    });
  }

  Future<void> keep(Report result, int id) async {
    if (active(id) && result.exercise != null) {
      try {
        final entry = Entry.fromReport(result);
        await history.save(entry);
        final name = await rankedName(entry.exercise);
        if (active(id)) {
          saved = entry;
          rankName = name;
        }
        final change = await compare(entry);
        if (active(id)) previousChange = change;
      } catch (_) {
        if (mounted && active(id)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No se pudo guardar en el historial.'),
            ),
          );
        }
      }
    }
    if (active(id)) {
      setState(() {
        report = result;
        stage = Stage.result;
      });
    }
  }

  /// A failure only leaves the report without a rank.
  Future<String?> rankedName(String exercise) async {
    try {
      if (!(await loadStrength()).exercises.contains(exercise)) return null;
      return (await loadCatalog())[exercise]?.name;
    } catch (_) {
      return null;
    }
  }

  /// Local only. A failure here must not cost the report.
  Future<Pattern?> compare(Entry entry) async {
    try {
      final now = entry.coaching;
      final before = now == null ? null : await history.previous(entry);
      return before == null
          ? null
          : comparePrevious(now!, before.coaching!, await loadCoaching());
    } catch (_) {
      return null;
    }
  }

  /// A later choice, or leaving, drops the answer of an earlier one.
  Future<void> choose(String exercise) async {
    if (stage != Stage.confirm) return;
    final id = ++generation;
    setState(() => message = '');
    Report? result;
    try {
      result = await widget.analyzer.choose(exercise);
    } catch (_) {
      // Told below, like a set that does not fit.
    }
    if (!active(id) || stage != Stage.confirm) return;
    if (result == null || result.exercise != exercise) {
      setState(
        () => message =
            'No pudimos medir la serie como ${exercisesById[exercise]!.name}.',
      );
      return;
    }
    setState(() => stage = Stage.stopping);
    // Confirmed: another set repeats it without asking.
    expected = exercisesById[exercise];
    await keep(result, id);
  }

  Future<void> other() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SingleChildScrollView(
        padding: page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExerciseGroups(
              exercisesById.values.where(
                (e) => e.id != expected?.id && !offered.contains(e.id),
              ),
              onTap: (e) => Navigator.pop(context, e.id),
            ),
          ],
        ),
      ),
    );
    if (mounted && picked != null) await choose(picked);
  }

  Future<void> leave() async {
    if (confirming || stage == Stage.leaving) return;
    final previous = stage;
    final recording = previous == Stage.recording;
    final analyzing = previous == Stage.waiting;
    if (recording ||
        analyzing ||
        (previous == Stage.error && path.isNotEmpty)) {
      confirming = true;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            analyzing ? '¿Cancelar el análisis?' : '¿Descartar la serie?',
          ),
          content: const Text('Se borrará el video de esta serie.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Continuar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Descartar'),
            ),
          ],
        ),
      );
      confirming = false;
      if (!mounted || confirmed != true || stage != previous) return;
    }
    generation++;
    timer?.cancel();
    final card = expected;
    setState(() => stage = Stage.leaving);
    if (analyzing || previous == Stage.confirm) {
      dropPoints();
      if (analyzing) await analysis;
    }
    if (recording) {
      try {
        path = await widget.recorder.stop();
      } catch (_) {
        // The camera may have been disconnected before returning a file.
      }
    }
    if (previous == Stage.ready || recording) {
      try {
        await widget.recorder.close();
      } catch (_) {
        // A disconnected camera has already lost its platform surface.
      }
    }
    // Detach the old path immediately. File cleanup need not block navigation.
    unawaited(discard());
    if (mounted) {
      // Back from the preview is one step: the card, or the list without one.
      if (previous == Stage.ready) unawaited(pick(card: card, restore: true));
      setState(() {
        report = null;
        message = '';
        expected = null;
        saved = null;
        previousChange = null;
        stage = Stage.setup;
      });
    }
  }

  Future<void> editLoad() async {
    final entry = saved;
    if (entry == null) return;
    final names = await loadCatalog();
    if (!mounted) return;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SetEditor(
          history,
          entry.exercise,
          names[entry.exercise]?.name ?? entry.exercise,
          existing: entry,
        ),
      ),
    );
    if (changed == true && mounted) {
      await refreshEntry(entry.id);
    }
  }

  Future<void> refreshEntry(String id) async {
    try {
      final entry = await history.find(id);
      if (mounted && saved?.id == id) {
        setState(() => saved = entry);
      }
    } catch (_) {
      if (mounted) setState(() => saved = null);
    }
  }

  /// [expected] is only set here when the set did not match it.
  Widget confirmation() {
    final chosen = expected;
    return ListView(
      padding: page,
      children: [
        Text(
          offered.length == 1
              ? '¿Es este ejercicio?'
              : '¿Es uno de estos ejercicios?',
          style: title,
        ),
        gap,
        if (chosen != null) ...[
          Text(
            'Elegiste ${chosen.name.toLowerCase()}, pero el video parece otro.',
          ),
          gap,
        ],
        // Next to the answers, or a failed one looks like nothing happened.
        if (message.isNotEmpty) ...[
          Semantics(liveRegion: true, child: Text(message)),
          gap,
        ],
        for (final (i, id) in offered.indexed) ...[
          if (i == 0)
            FilledButton(
              onPressed: () => choose(id),
              child: Text(exercisesById[id]!.name, textAlign: TextAlign.center),
            )
          else
            OutlinedButton(
              onPressed: () => choose(id),
              child: Text(exercisesById[id]!.name, textAlign: TextAlign.center),
            ),
          const SizedBox(height: 8),
        ],
        TextButton(onPressed: other, child: const Text('Otro ejercicio')),
        if (chosen != null)
          TextButton(
            onPressed: keepChosen,
            child: Text(
              'No, fue ${chosen.name.toLowerCase()}',
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }

  Widget camera(bool recording) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: Column(
      children: [
        if (expected case final exercise?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '${exercise.name} · ${exercise.view}',
              textAlign: TextAlign.center,
            ),
          ),
        Expanded(
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: widget.recorder.preview(),
            ),
          ),
        ),
        if (recording)
          LinearProgressIndicator(value: elapsed / 60, backgroundColor: line),
        const SizedBox(height: 12),
        // A long guide with large text scrolls instead of hiding the preview.
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .2,
          ),
          child: SingleChildScrollView(
            child: Text(
              recording
                  ? 'Terminá cuando completes la serie.'
                  : expected?.guide ??
                        'Alejate hasta que se vean las manos y los pies.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: recording ? stop : start,
          child: Text(recording ? 'Terminar serie' : 'Empezar a grabar'),
        ),
      ],
    ),
  );

  Widget problem() => ListView(
    padding: page,
    children: [
      Text(
        path.isEmpty ? 'Revisá la cámara' : 'No pudimos analizar la serie',
        style: title,
      ),
      gap,
      Text(message),
      gap,
      if (path.isNotEmpty) ...[
        FilledButton(
          onPressed: runAnalysis,
          child: const Text('Reintentar análisis'),
        ),
        TextButton(
          onPressed: leave,
          child: const Text('Descartar y volver al inicio'),
        ),
      ] else ...[
        FilledButton(onPressed: open, child: const Text('Abrir cámara')),
        TextButton(onPressed: leave, child: const Text('Volver al inicio')),
      ],
    ],
  );

  Widget progress() {
    final text = switch (stage) {
      Stage.waiting => message,
      Stage.stopping => 'Guardando la serie…',
      Stage.starting => 'Iniciando la grabación…',
      Stage.leaving => 'Volviendo…',
      _ => 'Preparando la cámara…',
    };
    final percent = int.tryParse(
      RegExp(r'(\d+)%$').firstMatch(text)?.group(1) ?? '',
    );
    return Center(
      child: SingleChildScrollView(
        padding: page,
        child: Column(
          children: [
            CircularProgressIndicator(
              value: percent == null ? null : percent / 100,
              backgroundColor: line,
            ),
            gap,
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18),
            ),
            if (stage == Stage.waiting) ...[
              gap,
              const Text(
                'Dejá la app abierta mientras se procesa la serie.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = switch (stage) {
      Stage.ready => 'Vista previa',
      Stage.recording => 'Grabando  ·  ${timestamp(elapsed * 1000)} / 01:00',
      Stage.confirm => 'Confirmar ejercicio',
      Stage.result => 'Informe',
      Stage.error => 'Serie interrumpida',
      Stage.waiting when widget.analyzer is OnDevice => 'Analizando tu serie',
      _ => null,
    };
    final body = switch (stage) {
      Stage.result => Result(
        report!,
        path,
        open,
        changeExercise: pick,
        tempo: saved?.tempo,
        loadLabel: saved?.loadLabel,
        editLoad: saved == null ? null : editLoad,
        store: history,
        entryId: saved?.id,
        coach: widget.coach,
        previous: previousChange,
        rank: switch ((saved, rankName)) {
          (final entry?, final name?) => RankBlock(
            history,
            entry,
            name,
            editLoad,
          ),
          _ => null,
        },
      ),
      Stage.ready || Stage.recording => camera(stage == Stage.recording),
      Stage.error => problem(),
      Stage.confirm => confirmation(),
      Stage.setup => switch (tab) {
        1 => ProgressPage(history),
        2 => ProfileTab(history),
        _ => StartPage(
          history,
          capture: pick,
          openRanks: () => setState(() => tab = 2),
          visit: visit,
        ),
      },
      _ => progress(),
    };
    return PopScope<void>(
      canPop: stage == Stage.setup && tab == 0,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (stage == Stage.setup) {
          setState(() => tab = 0);
        } else if (name != null) {
          unawaited(leave());
        }
      },
      child: Scaffold(
        appBar: name == null
            ? null
            : AppBar(
                leading: IconButton(
                  tooltip: stage == Stage.ready ? 'Volver' : 'Volver al inicio',
                  onPressed: leave,
                  icon: const Glyph(Mark.back),
                ),
                title: Text(
                  name,
                  style: stage == Stage.recording
                      ? mono.copyWith(color: ink)
                      : null,
                ),
              ),
        // The other tabs are pages with their own safe area.
        body: stage == Stage.setup && tab != 0 ? body : SafeArea(child: body),
        bottomNavigationBar: stage != Stage.setup
            ? null
            : NavigationBar(
                selectedIndex: tab,
                onDestinationSelected: (i) => setState(() => tab = i),
                destinations: const [
                  NavigationDestination(
                    icon: Glyph(Mark.home),
                    label: 'Inicio',
                  ),
                  NavigationDestination(
                    icon: Glyph(Mark.history),
                    label: 'Historial',
                  ),
                  NavigationDestination(
                    icon: Glyph(Mark.user),
                    label: 'Perfil',
                  ),
                ],
              ),
      ),
    );
  }
}

/// Appears without a transition, so home never shows behind it.
class _Restored<T> extends MaterialPageRoute<T> {
  _Restored({required super.builder});
  @override
  Duration get transitionDuration => Duration.zero;
}
