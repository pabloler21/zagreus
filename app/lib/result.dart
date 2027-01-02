import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'coach.dart';
import 'coaching.dart';
import 'coaching_text.dart';
import 'fold.dart';
import 'offline.dart';
import 'provider.dart';
import 'rep_strip.dart';
import 'replay.dart';
import 'session.dart';
import 'style.dart';
import 'workout.dart';

typedef CoachRequest = Future<List<CoachPoint>> Function(Json request);

class Result extends StatefulWidget {
  final Report report;
  final VoidCallback again;
  final VoidCallback? changeExercise, editLoad;
  final String? tempo, loadLabel;
  final String path;

  /// The strength rank of the saved set, for an exercise that has one. It
  /// carries the load button.
  final Widget? rank;

  /// Without a store there is no coach. [entryId] is null for a set that was
  /// not saved, which then sends neither load nor history.
  final History? store;
  final String? entryId;
  final CoachRequest coach;

  /// comparePrevious's result, shown whatever the sharing permission says.
  final Pattern? previous;

  const Result(
    this.report,
    this.path,
    this.again, {
    super.key,
    this.changeExercise,
    this.tempo,
    this.loadLabel,
    this.editLoad,
    this.store,
    this.entryId,
    this.coach = requestCoach,
    this.previous,
    this.rank,
  });

  @override
  State<Result> createState() => _ResultState();
}

class _ResultState extends State<Result> {
  // All three belong to one report and are replaced with it.
  var replay = GlobalKey<ReplayState>();
  late ValueNotifier<int?> active = _opening();
  bool videoFailed = false;

  Report get report => widget.report;

  ValueNotifier<int?> _opening() =>
      ValueNotifier(report.main?.worst ?? report.reps.firstOrNull?.number);

  @override
  void didUpdateWidget(Result old) {
    super.didUpdateWidget(old);
    if (old.report == report) return;
    active.dispose();
    active = _opening();
    replay = GlobalKey<ReplayState>();
    videoFailed = false;
  }

  @override
  void dispose() {
    active.dispose();
    super.dispose();
  }

  Future<void> showRep(int n) async {
    final video = replay.currentContext;
    if (video == null) return;
    unawaited(replay.currentState!.showRep(n));
    await Scrollable.ensureVisible(
      video,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
  }

  @override
  Widget build(BuildContext context) {
    final simulation = widget.path.isEmpty;
    // Not a lazy list: the video must survive scrolling down to the strip.
    return SingleChildScrollView(
      key: ObjectKey(report),
      padding: page,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (simulation) ...[
            const Text('SIMULACIÓN   /   SIN GUARDAR', style: mono),
            const SizedBox(height: 12),
          ],
          if (report.exercise == null) ...[
            Semantics(
              header: true,
              child: const Text('No pudimos medir la serie', style: headline),
            ),
            const SizedBox(height: 12),
            Text(
              report.message ?? 'Revisá el encuadre y grabá otra serie.',
              style: const TextStyle(fontSize: 17, height: 1.35, color: ink),
            ),
          ] else
            ..._set(),
          if (widget.tempo case final tempo?) ...[
            gap,
            Text(tempo, style: const TextStyle(color: muted)),
          ],
          if (widget.editLoad != null && widget.rank == null)
            TextButton(
              onPressed: widget.editLoad,
              child: Text(widget.loadLabel!),
            ),
          if (report.exercise != null) ...[gap, ..._folds()],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: widget.again,
            child: Text(simulation ? 'Volver' : 'Grabar otra serie'),
          ),
          if (widget.changeExercise != null)
            TextButton(
              onPressed: widget.changeExercise,
              child: const Text('Cambiar ejercicio'),
            ),
          const SizedBox(height: 12),
          const Text(
            'Esto es feedback de técnica, no consejo médico.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 13),
          ),
          if (!simulation) ...[
            const SizedBox(height: 4),
            const Text(
              'El video es temporal. El historial conserva solo el resumen.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 12, height: 1.3),
            ),
          ],
        ],
      ),
    );
  }

  /// Video, what to correct, the reps and the score.
  List<Widget> _set() {
    final main = report.main;
    final count = report.reps.length;
    final assessed = report.reps.where((r) => r.score != null).length;
    final video = report.raw['replay'] != null;
    final marked = report.reps.where((r) => r.error != null).firstOrNull;
    final phrase =
        main?.phrase ??
        (marked != null
            ? _title(marked.error!)
            : report.score == null
            ? 'No hubo mediciones suficientes para calcular una nota.'
            : 'Ninguna repetición superó el límite de esta nota.');
    return [
      if (video) ...[
        Replay(
          report,
          widget.path,
          key: replay,
          active: active,
          onFailed: () => setState(() => videoFailed = true),
        ),
        const SizedBox(height: 12),
      ],
      FutureBuilder(
        future: loadCatalog(),
        builder: (context, catalog) => Text(
          [
            ?catalog.data?[report.exercise]?.name,
            '$count ${count == 1 ? 'rep' : 'reps'}',
          ].join(', '),
          style: const TextStyle(color: muted),
        ),
      ),
      const SizedBox(height: 4),
      Semantics(header: true, child: Text(phrase, style: headline)),
      if (main != null) ...[
        const SizedBox(height: 8),
        Text(main.detail, style: const TextStyle(height: 1.35)),
      ],
      const SizedBox(height: 12),
      RepStrip(report, active, video && !videoFailed ? showRep : null),
      if (widget.rank case final rank?) ...[gap, rank],
      if (report.score case final score?) ...[
        gap,
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            const Text('Nota experimental'),
            if (assessed < count) Text('$assessed con nota', style: mono),
            Text(
              score.toStringAsFixed(1),
              style: heading.copyWith(fontSize: 34),
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _folds() {
    final flags = localAdvice(report);
    // The lying presses score the wrist's return, with their own evidence.
    final bench = report.family == 'lying_press';
    final unassessed = report.reps.where((r) => r.score == null).length;
    final coaching = report.coaching;
    final first = report.faults.firstOrNull;
    // Findings about the scored fault already carry their reps and advice.
    final repeats = {
      if (first != null) ...[
        'deviation_grows',
        'fault_always.${first.id}',
        'fault_some.${first.id}',
        ?first.twin,
      ] else
        'deviation_grows',
    };
    final covered = {
      for (final p in coaching?.patterns ?? const <Pattern>[])
        if (repeats.contains(p.id)) ...p.reps,
    };
    final cards = flags.where((r) => !covered.contains(r.number)).toList();
    // "Steady" next to a flagged rep would read as a contradiction.
    final feedback = coaching == null
        ? const <Finding>[]
        : localFeedback(
            report,
            previous: widget.previous,
            flagged: flags.isNotEmpty,
          );
    final marked =
        flags.isNotEmpty ||
        (coaching?.reps.any((r) => r.flags.isNotEmpty) ?? false);
    // A lone "steady" is no evidence for the coach when a rep is flagged.
    final consultable =
        coaching?.patterns.any((p) => !marked || p.id != 'steady') ?? false;
    final cue = report.main?.cue ?? '';
    final notes = [
      if (cue.isNotEmpty &&
          !cards.any((r) => r.cue == cue) &&
          !feedback.any((f) => f.body.contains(cue)))
        Text(cue, style: const TextStyle(height: 1.35)),
      for (final r in cards) _card(r, bench, r == cards.first),
      for (final f in feedback) _finding(f),
      if (coaching != null &&
          report.main == null &&
          feedback.isEmpty &&
          flags.isEmpty)
        const Text(
          'No hubo cambios para destacar con lo que se pudo medir.',
          style: TextStyle(color: muted, height: 1.35),
        ),
    ];
    return [
      if (notes.isNotEmpty) Fold('Todas las observaciones', children: notes),
      Fold(
        'Cada repetición',
        children: [
          if (bench && unassessed > 0) ...[
            Text(
              '${unassessed == 1 ? "1 repetición quedó" : "$unassessed repeticiones quedaron"} sin nota porque no se ve el inicio o el final.',
              style: const TextStyle(color: muted, height: 1.35),
            ),
            gap,
          ],
          Row(
            children: [
              const Expanded(child: Text('REP', style: mono)),
              Expanded(
                flex: bench ? 2 : 1,
                child: const Text('TIEMPO', style: mono),
              ),
              const Expanded(
                child: Text('NOTA', textAlign: TextAlign.right, style: mono),
              ),
            ],
          ),
          for (final r in report.reps) ..._repRows(r, bench),
        ],
      ),
      Fold(
        'Qué mide esta nota',
        children: [
          Text(
            bench
                ? 'Compara la dirección del hombro a la muñeca entre la posición alta del inicio y la del final, vista de costado. Sigue la muñeca, no la barra. No evalúa toda la técnica. Terminar la repetición sin extender del todo el brazo también cambia esta medición: una marca no prueba por sí sola que la muñeca se haya corrido. Los tiempos y el arco del codo no cambian la nota.'
                : 'Mide ${report.noun.isEmpty ? 'una señal de técnica' : report.noun} con una sola cámara. No evalúa toda la técnica.',
            style: const TextStyle(color: muted, height: 1.4),
          ),
        ],
      ),
      if (widget.store != null && consultable)
        Fold(
          'Coach',
          children: [
            _Coach(
              report,
              widget.store!,
              widget.entryId,
              widget.coach,
              simulation: widget.path.isEmpty,
            ),
          ],
        ),
    ];
  }

  Widget _card(Rep r, bool bench, bool main) => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: main ? ink : surface,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'REP ${two(r.number)}  ·  ${bench ? _interval(r) : timestamp(r.time)}  ·  Δ ${formatDecimal(r.excess!)}°',
          style: mono.copyWith(color: main ? ground : ink),
        ),
        const SizedBox(height: 5),
        Text(
          _title(r.error!),
          style: TextStyle(
            color: main ? ground : ink,
            fontSize: 17,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (r.cue case final cue?)
          Text(
            cue,
            style: TextStyle(height: 1.35, color: main ? ground : muted),
          ),
      ],
    ),
  );

  String _title(String id) =>
      report.faults.where((f) => f.id == id).firstOrNull?.title ??
      'Medición fuera del límite';

  List<Widget> _repRows(Rep r, bool bench) {
    final evidence = report.coaching?.reps[r.number - 1];
    // Only the card's first fault lowers the score; the others are marked too.
    final marks = [
      if (r.error case final id?) _title(id),
      for (final id in evidence?.flags ?? const <String>[])
        if (id != report.faults.firstOrNull?.id)
          '${_title(id)} · no baja la nota',
    ];
    return [
      const Divider(height: 16),
      Row(
        children: [
          Expanded(
            child: Text(
              '${two(r.number)}${marks.isEmpty ? '' : '  ◆'}',
              semanticsLabel: marks.isEmpty
                  ? null
                  : '${two(r.number)}, con marca',
              style: mono.copyWith(color: ink),
            ),
          ),
          Expanded(
            flex: bench ? 2 : 1,
            child: Text(bench ? _interval(r) : timestamp(r.time), style: mono),
          ),
          Expanded(
            child: Text(
              r.score?.toStringAsFixed(1) ?? '—',
              textAlign: TextAlign.right,
              style: mono.copyWith(color: ink),
            ),
          ),
        ],
      ),
      if (marks.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(marks.join('\n'), style: const TextStyle(color: ink)),
      ],
      if (bench || evidence != null) ...[
        const SizedBox(height: 4),
        Text(
          [
            if (bench) _evidence(r, measured: evidence != null),
            if (evidence != null) _measured(evidence),
          ].join('\n'),
          style: const TextStyle(color: muted),
        ),
      ],
    ];
  }

  static String _interval(Rep r) =>
      '${timestamp(r.start!)}–${timestamp(r.end!)}';

  static Widget _finding(Finding f) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          f.title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 3),
        Text(f.body, style: const TextStyle(color: muted, height: 1.35)),
      ],
    ),
  );

  String _measured(RepEvidence r) {
    String show(num? v, String unit) => v == null ? '—' : formatAmount(v, unit);
    final down = report.phases['lowering'] ?? 'Bajada';
    final up = report.phases['lifting'] ?? 'Subida';
    return '$down ${show(r.loweringMs, 'ms')} · $up ${show(r.liftingMs, 'ms')} · Recorrido ${show(r.rangeDeg, 'deg')}';
  }

  /// [measured] sets already show times and range from their measurements.
  static String _evidence(Rep r, {required bool measured}) {
    if (r.score == null) return 'No se ve el inicio o el final. Sin nota.';
    String seconds(int ms) => formatDecimal(ms / 1000);
    return [
      'Retorno ${measured ? formatAmount(r.value!, 'deg') : '${formatDecimal(r.value!)}°'}',
      if (!measured) ...[
        if (r.elbowRom case final rom?)
          'Arco visible del codo ${formatDecimal(rom)}°',
        'Bajada ${seconds(r.time - r.start!)} s · Subida ${seconds(r.end! - r.time)} s',
      ],
    ].join('\n');
  }
}

final _label = RegExp(
  r'^(?:probá|puede ser(?:\s+que)?)(?![a-záéíóúñ])[\s:,]*',
  caseSensitive: false,
);

/// The screen adds the labels, so the model's own are dropped.
String _unlabelled(String text) {
  final rest = text.replaceFirst(_label, '');
  return rest.isEmpty ? rest : rest[0].toUpperCase() + rest.substring(1);
}

class _Coach extends StatefulWidget {
  final Report report;
  final History store;
  final String? entryId;
  final CoachRequest coach;
  final bool simulation;
  const _Coach(
    this.report,
    this.store,
    this.entryId,
    this.coach, {
    required this.simulation,
  });
  @override
  State<_Coach> createState() => _CoachState();
}

class _CoachState extends State<_Coach> {
  bool busy = false;
  List<CoachPoint>? points;
  String? error;

  Future<bool> accept(bool share) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('¿Enviar esta serie al coach?'),
          content: Text(
            'Se envían a OpenRouter el ejercicio, las mediciones y los patrones de la serie y tu objetivo.'
            '${share ? ' También la carga y los datos de la serie anterior.' : ''}'
            ' Nunca el video, los puntos del cuerpo, tu perfil ni las fechas.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Aceptar y enviar'),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> consult() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final store = widget.store, id = widget.entryId;
      final goal = await store.goal();
      final share = id != null && await store.shareHistory();
      if (!await store.coachAccepted()) {
        if (!mounted || !await accept(share)) return;
        await store.acceptCoach();
      }
      // Read now, so a load edited after the report counts.
      final entry = id == null ? null : await store.find(id);
      final before = share && entry != null
          ? await store.previous(entry)
          : null;
      final request = coachRequest(
        widget.report,
        goal: goal,
        load: share ? entry?.load : null,
        previous: before,
        change: before == null
            ? null
            : comparePrevious(
                widget.report.coaching!,
                before.coaching!,
                await loadCoaching(),
              ),
        shareHistory: share,
      );
      if (!mounted) return;
      final answer = await widget.coach(request);
      if (mounted) setState(() => points = answer);
    } on Failure catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'No pudimos consultar al coach. El informe local sigue acá.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const body = TextStyle(color: muted, height: 1.35);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (points case final answer?) ...[
          if (widget.simulation)
            const Text('COACH   /   SIMULACIÓN', style: mono),
          for (final p in answer) ...[
            const SizedBox(height: 12),
            Text(p.observation, style: const TextStyle(height: 1.35)),
            const SizedBox(height: 3),
            Text('Puede ser: ${_unlabelled(p.why)}', style: body),
            const SizedBox(height: 3),
            Text('Probá: ${_unlabelled(p.suggestion)}', style: body),
          ],
        ] else ...[
          if (error case final text?) ...[Text(text), gap],
          OutlinedButton(
            onPressed: busy ? null : consult,
            child: Text(busy ? 'Consultando…' : 'Consultar al coach'),
          ),
        ],
      ],
    );
  }
}
