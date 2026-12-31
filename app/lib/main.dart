import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'recorder.dart';
import 'history.dart';
import 'result.dart';
import 'session.dart';
import 'style.dart';
import 'storage.dart';
import 'welcome.dart';
import 'provider.dart';
import 'offline.dart';
import 'sync.dart';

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
  result,
  error,
}

class Capture extends StatefulWidget {
  final Recorder recorder;
  final Analyzer? analyzer;
  final History? history;
  const Capture({
    required this.recorder,
    this.analyzer,
    this.history,
    super.key,
  });
  @override
  State<Capture> createState() => _CaptureState();
}

class _CaptureState extends State<Capture> with WidgetsBindingObserver {
  final token = TextEditingController();
  late final history = widget.history ?? History();
  void showHistory() => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => ProgressPage(history)),
  );
  Stage stage = Stage.setup;
  Timer? timer;
  int elapsed = 0, generation = 0;
  String message = '', path = '';
  Report? report;
  bool active(int id) => mounted && generation == id;

  Future<void> demo() async {
    final key = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('Ejemplos simulados', style: mono)),
            for (final row in [
              ('curl_side0', 'Curl'),
              ('shoulder_press_front0', 'Press'),
              ('squat_left', 'Sentadilla lateral'),
              ('empty', 'Sin persona'),
            ])
              ListTile(
                title: Text(row.$2),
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
    token.dispose();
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
    if (widget.analyzer == null && token.text.trim().isEmpty) {
      setState(() => message = 'Ingresá el token del servidor local.');
      return;
    }
    final id = ++generation;
    setState(() {
      stage = Stage.opening;
      elapsed = 0;
      report = null;
      message = '';
    });
    await discard();
    if (!active(id)) return;
    try {
      await widget.recorder.open();
      if (active(id)) {
        setState(() => stage = Stage.ready);
      } else {
        await widget.recorder.close();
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
      await submit();
    } catch (_) {
      fail(id, 'No se pudo guardar la serie.');
    }
  }

  Future<void> submit() async {
    final id = ++generation;
    setState(() {
      stage = Stage.waiting;
      message = 'Preparando la serie';
    });
    try {
      final analyzer = widget.analyzer ?? LocalServer(token.text.trim());
      final result = await analyzer.analyze(path, (text) {
        if (active(id) && stage == Stage.waiting) {
          setState(() => message = text);
        }
      });
      if (active(id) && result.exercise != null) {
        try {
          await history.save(Entry.fromReport(result));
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
    } on Failure catch (e) {
      fail(id, e.message);
    } catch (_) {
      fail(
        id,
        'No pudimos analizar el video. Revisá el archivo y volvé a intentar.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (stage == Stage.result) {
      body = Result(report!, path, open, showHistory);
    } else if (stage == Stage.ready || stage == Stage.recording) {
      final recording = stage == Stage.recording;
      body = Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              recording
                  ? 'GRABANDO   ${timestamp(elapsed * 1000)} / 01:00'
                  : 'CÁMARA   /   720P',
              style: mono,
            ),
            gap,
            Expanded(
              child: Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: widget.recorder.preview(),
                ),
              ),
            ),
            gap,
            const Text('Mantené todo el cuerpo en cuadro.'),
            gap,
            FilledButton(
              onPressed: recording ? stop : start,
              child: Text(recording ? 'Terminar serie' : 'Grabar serie'),
            ),
          ],
        ),
      );
    } else if (stage == Stage.setup || stage == Stage.error) {
      body = ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text('ZAGREUS    /    01', style: mono),
          const SizedBox(height: 48),
          const Text('Grabá una serie', style: heading),
          gap,
          const Text(
            'Una persona · Hasta 60 segundos',
            style: TextStyle(color: muted),
          ),
          gap,
          for (final item in const [
            ('01', 'Curl de bíceps', 'De costado'),
            ('02', 'Press de hombros', 'De frente'),
            ('03', 'Sentadilla', 'De costado'),
          ])
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: line)),
              ),
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                children: [
                  Text(item.$1, style: mono),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(item.$2, style: const TextStyle(fontSize: 18)),
                  ),
                  Text(item.$3, style: const TextStyle(color: muted)),
                ],
              ),
            ),
          gap,
          const Text('Esto es feedback de técnica, no consejo médico.'),
          if (widget.analyzer == null) ...[
            gap,
            const Text(
              'El video se envía al servidor local y se borra al terminar el análisis.',
              style: TextStyle(color: muted),
            ),
            TextField(
              controller: token,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Token local'),
            ),
          ],
          if (message.isNotEmpty) ...[gap, Text(message)],
          gap,
          if (stage == Stage.error && path.isNotEmpty) ...[
            FilledButton(
              onPressed: submit,
              child: const Text('Reintentar análisis'),
            ),
            gap,
          ],
          FilledButton(onPressed: open, child: const Text('Abrir cámara')),
          OutlinedButton(
            onPressed: demo,
            child: const Text('Probar sin cámara'),
          ),
          TextButton(onPressed: showHistory, child: const Text('Historial')),
          TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => SyncPage(history)),
            ),
            child: const Text('Sincronizar'),
          ),
          TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CoachSettings()),
            ),
            child: const Text('Ajustes del coach'),
          ),
        ],
      );
    } else {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            gap,
            Text(stage == Stage.waiting ? message : 'Preparando la cámara'),
          ],
        ),
      );
    }
    return Scaffold(body: SafeArea(child: body));
  }
}
