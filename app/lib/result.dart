import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'coach.dart';
import 'coaching.dart';
import 'coaching_text.dart';
import 'offline.dart';
import 'provider.dart';
import 'replay.dart';
import 'session.dart';
import 'style.dart';
import 'workout.dart';

typedef CoachRequest = Future<List<CoachPoint>> Function(Json request);

class Result extends StatelessWidget {
  final Report report;
  final VoidCallback again;
  final VoidCallback? history;
  final VoidCallback? home, changeExercise, editLoad;
  final String? tempo, loadLabel;
  final String path;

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
    this.again,
    this.history, {
    super.key,
    this.home,
    this.changeExercise,
    this.tempo,
    this.loadLabel,
    this.editLoad,
    this.store,
    this.entryId,
    this.coach = requestCoach,
    this.previous,
  });

  @override
  Widget build(BuildContext context) {
    final flags = localAdvice(report);
    final count = report.reps.length;
    final simulation = path.isEmpty;
    // The lying presses score the wrist's return, with their own evidence.
    final bench = report.family == 'lying_press';
    final assessed = report.reps.where((r) => r.score != null).length;
    final unassessed = count - assessed;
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
        ? const <({String title, String body})>[]
        : localFeedback(report, previous: previous, flagged: flags.isNotEmpty);
    final marked =
        flags.isNotEmpty ||
        (coaching?.reps.any((r) => r.flags.isNotEmpty) ?? false);
    // A lone "steady" is no evidence for the coach when a rep is flagged.
    final consultable =
        coaching?.patterns.any((p) => !marked || p.id != 'steady') ?? false;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        if (simulation) ...[
          const Text('SIMULACIÓN   /   SIN GUARDAR', style: mono),
          gap,
        ],
        FutureBuilder(
          future: loadCatalog(),
          builder: (context, catalog) => Text(
            report.exercise == null
                ? 'Serie sin identificar'
                : catalog.data?[report.exercise]?.name ?? '',
            style: heading.copyWith(fontSize: 38),
          ),
        ),
        const SizedBox(height: 12),
        if (report.exercise == null) ...[
          Text(
            report.message ?? 'Revisá el encuadre y grabá otra serie.',
            style: const TextStyle(fontSize: 17, height: 1.35, color: ink),
          ),
        ] else ...[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 18,
            runSpacing: 8,
            children: [
              _metric(
                count == 1 ? '1 repetición' : '$count repeticiones',
                'SERIE',
              ),
              _metric(
                report.score?.toStringAsFixed(1) ?? '—',
                bench ? 'RETORNO / 10' : 'NOTA / 10',
              ),
            ],
          ),
          const SizedBox(height: 18),
          _sectionLabel('MEDICIÓN EXPERIMENTAL'),
          const SizedBox(height: 6),
          Text(
            bench
                ? 'Retorno de la muñeca'
                : 'Evaluamos ${report.noun.isEmpty ? 'una señal de técnica' : report.noun}.',
            style: const TextStyle(fontSize: 15, height: 1.35, color: ink),
          ),
          const SizedBox(height: 8),
          if (bench || unassessed > 0) ...[
            Text(
              '$assessed de $count ${count == 1 ? "repetición evaluada" : "repeticiones evaluadas"}',
              style: mono,
            ),
            const SizedBox(height: 8),
            if (bench && unassessed > 0)
              Text(
                '${unassessed == 1 ? "1 repetición quedó" : "$unassessed repeticiones quedaron"} sin nota porque no se ve el inicio o el final.',
                style: const TextStyle(color: muted, height: 1.35),
              ),
          ],
          if (flags.isEmpty) ...[
            // With nothing assessed there is nothing to call correct.
            if (!bench || assessed > 0)
              Text(
                report.score == null
                    ? 'No hubo mediciones suficientes para calcular una nota.'
                    // Patterns below may still describe changes.
                    : coaching != null
                    ? 'Ninguna repetición superó el límite de esta nota.'
                    : bench
                    ? 'No detectamos desvíos de retorno en las repeticiones evaluadas.'
                    : 'No detectamos desvíos en las repeticiones evaluadas.',
                style: const TextStyle(color: muted, height: 1.35),
              ),
          ] else ...[
            for (final r in cards)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: r == cards.first ? ink : surface,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'REP ${two(r.number)}  ·  ${bench ? _interval(r) : timestamp(r.time)}  ·  Δ ${r.excess!.toStringAsFixed(1)}°',
                      style: mono.copyWith(
                        color: r == cards.first ? ground : ink,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      _title(r.error!),
                      style: TextStyle(
                        color: r == cards.first ? ground : ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (r.cue case final cue?)
                      Text(
                        cue,
                        style: TextStyle(
                          height: 1.35,
                          color: r == cards.first ? ground : muted,
                        ),
                      ),
                  ],
                ),
              ),
          ],
          if (bench)
            const ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.only(bottom: 8),
              shape: Border(),
              collapsedShape: Border(),
              title: Text('Qué mide esta nota'),
              children: [
                Text(
                  'Compara la dirección del hombro a la muñeca entre la posición alta del inicio y la del final, vista de costado. Sigue la muñeca, no la barra. No evalúa toda la técnica. Terminar la repetición sin extender del todo el brazo también cambia esta medición: una marca no prueba por sí sola que la muñeca se haya corrido. Los tiempos y el arco del codo no cambian la nota.',
                  style: TextStyle(color: muted, height: 1.4),
                ),
              ],
            ),
          if (coaching != null && (feedback.isNotEmpty || flags.isEmpty)) ...[
            const SizedBox(height: 18),
            _sectionLabel('QUÉ PASÓ EN LA SERIE'),
            if (feedback.isEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'No hubo cambios para destacar con lo que se pudo medir.',
                style: TextStyle(color: muted, height: 1.35),
              ),
            ],
            for (final f in feedback.take(3)) _finding(f),
            if (feedback.length > 3)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                shape: const Border(),
                collapsedShape: const Border(),
                title: const Text('Ver más'),
                children: [for (final f in feedback.skip(3)) _finding(f)],
              ),
          ],
          if (store != null && consultable)
            _Coach(
              report,
              store!,
              entryId,
              coach,
              simulation: simulation,
              key: ObjectKey(report),
            ),
          const SizedBox(height: 18),
          if (report.raw['replay'] != null) Replay(report, path),
          const SizedBox(height: 12),
          _sectionLabel('DETALLE POR REPETICIÓN'),
          const SizedBox(height: 8),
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
        if (tempo != null) ...[
          gap,
          Text(tempo!, style: const TextStyle(color: muted)),
        ],
        if (editLoad != null)
          TextButton(onPressed: editLoad, child: Text(loadLabel!)),
        const SizedBox(height: 18),
        const Text(
          'Esto es feedback de técnica, no consejo médico.',
          style: TextStyle(color: muted, fontSize: 13),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: again,
          child: Text(simulation ? 'Volver' : 'Grabar otra serie'),
        ),
        if (changeExercise != null)
          TextButton(
            onPressed: changeExercise,
            child: const Text('Cambiar ejercicio'),
          ),
        if (!simulation && home != null)
          TextButton(onPressed: home, child: const Text('Volver al inicio')),
        if (history != null)
          TextButton(onPressed: history, child: const Text('Historial')),
        if (!simulation)
          const Text(
            'El video es temporal. El historial conserva solo el resumen.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 12, height: 1.3),
          ),
      ],
    );
  }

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

  static Widget _metric(String value, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(value, style: heading.copyWith(fontSize: 34)),
      Text(label, style: mono),
    ],
  );

  static Widget _sectionLabel(String value) =>
      Text(value, style: mono.copyWith(color: muted));

  static String _interval(Rep r) =>
      '${timestamp(r.start!)}–${timestamp(r.end!)}';

  static Widget _finding(({String title, String body}) f) => Padding(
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
    String seconds(int ms) => (ms / 1000).toStringAsFixed(1);
    return [
      'Retorno ${measured ? formatAmount(r.value!, 'deg') : '${r.value!.toStringAsFixed(1)}°'}',
      if (!measured) ...[
        if (r.elbowRom case final rom?)
          'Arco visible del codo ${rom.toStringAsFixed(1)}°',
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
    super.key,
  });
  @override
  State<_Coach> createState() => _CoachState();
}

// Kept alive so scrolling the report never drops an answer or a pending request.
class _CoachState extends State<_Coach> with AutomaticKeepAliveClientMixin {
  bool busy = false;
  List<CoachPoint>? points;
  String? error;

  @override
  bool get wantKeepAlive => true;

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
    super.build(context);
    const body = TextStyle(color: muted, height: 1.35);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        if (points case final answer?) ...[
          Text(
            widget.simulation ? 'COACH   /   SIMULACIÓN' : 'COACH',
            style: mono,
          ),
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
