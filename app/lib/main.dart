import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'catalog_page.dart';
import 'coaching.dart';
import 'profile.dart';
import 'set_editor.dart';
import 'recorder.dart';
import 'history.dart';
import 'result.dart';
import 'session.dart';
import 'style.dart';
import 'storage.dart';
import 'welcome.dart';
import 'provider.dart';
import 'offline.dart';
import 'marks.dart';
import 'start.dart';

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
  Future<void> showHistory() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProgressPage(history)),
    );
    if (mounted && saved != null) await refreshEntry(saved!.id);
  }

  Exercise? expected;
  Future<void> catalog() async {
    final selected = await Navigator.push<Exercise>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            CatalogPage(history, allowCapture: stage == Stage.setup),
      ),
    );
    if (!mounted || selected == null) return;
    expected = selected;
    await open();
  }

  Stage stage = Stage.setup;
  Timer? timer;
  int elapsed = 0, generation = 0;
  String message = '', path = '';
  Report? report;
  Entry? saved;
  Pattern? previousChange;
  bool confirming = false;
  Future<void>? analysis;
  Future<void>? opening;
  bool active(int id) => mounted && generation == id;

  Future<void> demo() async {
    final key = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
          children: [
            const ListTile(
              title: Text('Probá un ejemplo'),
              subtitle: Text('Sin cámara y sin guardar en el historial.'),
            ),
            for (final row in const [
              ...movements,
              (
                'empty',
                'Sin persona',
                'Ver qué pasa si falta el cuerpo en cuadro',
              ),
            ])
              ListTile(
                title: Text(row.$2),
                subtitle: Text(row.$3, style: const TextStyle(color: muted)),
                trailing: const Glyph(Mark.play),
                onTap: () => Navigator.pop(context, row.$1),
              ),
          ],
        ),
      ),
    );
    if (!mounted || key == null) return;
    try {
      final result = await example(key);
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('Simulación')),
            body: SafeArea(
              child: Result(
                result,
                '',
                () => Navigator.pop(context),
                showHistory,
                store: history,
                coach: widget.coach,
              ),
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) setState(() => message = 'No se pudo cargar la simulación.');
    }
  }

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
    WidgetsBinding.instance.removeObserver(this);
    unawaited(widget.recorder.close());
    unawaited(discard());
    super.dispose();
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
    if (!{Stage.setup, Stage.error, Stage.result}.contains(stage)) return;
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
      final result = await widget.analyzer.analyze(path, (text) {
        if (active(id) && stage == Stage.waiting) {
          setState(() => message = text);
        }
      });
      if (active(id) &&
          expected != null &&
          result.exercise != null &&
          result.exercise != expected!.id) {
        setState(() {
          report = Report.parse({
            'schema': 2,
            'exercise': null,
            'status': 'ambiguous',
            'reps': [],
            'message':
                'El movimiento no coincide con ${expected!.name}. Revisá la vista y volvé a grabar.',
          });
          stage = Stage.result;
        });
        return;
      }
      // The video cannot tell the press variant: ask before saving or scoring.
      if (active(id) && expected == null && result.exercise == 'bench_side') {
        setState(() {
          report = result;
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

  Future<void> keep(Report result, int id) async {
    if (active(id) && result.exercise != null) {
      try {
        final entry = Entry.fromReport(result);
        await history.save(entry);
        if (active(id)) saved = entry;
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

  Future<void> confirmBench() async {
    if (stage != Stage.confirm) return;
    setState(() => stage = Stage.stopping);
    await keep(report!, generation);
  }

  void rejectBench() {
    if (stage != Stage.confirm) return;
    setState(() {
      report = Report.parse({
        'schema': 2,
        'exercise': null,
        'status': 'ambiguous',
        'reps': [],
        'message': 'La serie quedó sin nota. Podés registrarla a mano.',
      });
      stage = Stage.result;
    });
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
    setState(() => stage = Stage.leaving);
    if (analyzing) {
      final analyzer = widget.analyzer;
      if (analyzer is OnDevice) analyzer.cancel();
      await analysis;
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
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SetEditor(
          history,
          entry.exercise,
          exerciseTitle(entry.exercise),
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

  void settings() => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) =>
          Options(coach: CoachSettings(history), profile: ProfilePage(history)),
    ),
  );

  Widget confirmation() => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text('¿Fue press de banca plano?', style: heading.copyWith(fontSize: 36)),
      gap,
      const Text(
        'El movimiento coincide con un press acostado. El video no permite distinguir la variante ni el equipo.',
      ),
      gap,
      FilledButton(
        onPressed: confirmBench,
        child: const Text('Es press de banca plano'),
      ),
      gap,
      OutlinedButton(
        onPressed: rejectBench,
        child: const Text('Es otro ejercicio'),
      ),
    ],
  );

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
        Text(
          recording
              ? 'Terminá cuando completes la serie.'
              : expected?.id == 'bench_side'
              ? 'De costado y a la altura del banco: hombro, cadera, codo y muñeca en cuadro.'
              : 'Alejate hasta que se vean las manos y los pies.',
          textAlign: TextAlign.center,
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
    padding: const EdgeInsets.all(24),
    children: [
      Text(
        path.isEmpty ? 'Revisá la cámara' : 'No pudimos analizar la serie',
        style: heading.copyWith(fontSize: 36),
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
      Stage.leaving => 'Volviendo al inicio…',
      _ => 'Preparando la cámara…',
    };
    final percent = int.tryParse(
      RegExp(r'(\d+)%$').firstMatch(text)?.group(1) ?? '',
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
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
    final title = switch (stage) {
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
        showHistory,
        home: leave,
        catalog: catalog,
        tempo: saved?.tempo,
        loadLabel: saved?.loadLabel,
        editLoad: saved == null ? null : editLoad,
        store: history,
        entryId: saved?.id,
        coach: widget.coach,
        previous: previousChange,
      ),
      Stage.ready || Stage.recording => camera(stage == Stage.recording),
      Stage.error => problem(),
      Stage.confirm => confirmation(),
      Stage.setup => StartPage(
        capture: open,
        catalog: catalog,
        demo: demo,
        history: showHistory,
        settings: settings,
        message: message,
      ),
      _ => progress(),
    };
    return PopScope<void>(
      canPop: stage == Stage.setup,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && title != null) unawaited(leave());
      },
      child: Scaffold(
        appBar: title == null
            ? null
            : AppBar(
                leading: IconButton(
                  tooltip: 'Volver al inicio',
                  onPressed: leave,
                  icon: const Glyph(Mark.back),
                ),
                title: Text(
                  title,
                  style: stage == Stage.recording
                      ? mono.copyWith(color: ink)
                      : null,
                ),
              ),
        body: SafeArea(child: body),
      ),
    );
  }
}
