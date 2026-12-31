import 'package:material_ui/material_ui.dart';

import 'replay.dart';
import 'coach.dart';
import 'provider.dart';
import 'session.dart';
import 'style.dart';

class Result extends StatelessWidget {
  final Report report;
  final VoidCallback again;
  final VoidCallback? history;
  final VoidCallback? home, catalog, editLoad;
  final String? tempo, loadLabel;
  final String path;

  const Result(
    this.report,
    this.path,
    this.again,
    this.history, {
    super.key,
    this.home,
    this.catalog,
    this.tempo,
    this.loadLabel,
    this.editLoad,
  });

  @override
  Widget build(BuildContext context) {
    final flags = localAdvice(report);
    final count = report.reps.length;
    final simulation = path.isEmpty;
    final bench = report.exercise == 'bench_side';
    final assessed = report.reps.where((r) => r.score != null).length;
    final unassessed = count - assessed;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        if (simulation) ...[
          const Text('SIMULACIÓN   /   SIN GUARDAR', style: mono),
          gap,
        ],
        Text(
          exerciseTitle(report.exercise),
          style: heading.copyWith(fontSize: 38),
        ),
        const SizedBox(height: 12),
        if (report.exercise == null) ...[
          Text(
            report.message ?? 'Revisá el encuadre y grabá otra serie.',
            style: const TextStyle(fontSize: 17, height: 1.35, color: ink),
          ),
          if (catalog != null)
            TextButton(
              onPressed: catalog,
              child: const Text('Elegir ejercicio del catálogo'),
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
                : 'Evaluamos ${_measurement(report.exercise)}.',
            style: const TextStyle(fontSize: 15, height: 1.35, color: ink),
          ),
          const SizedBox(height: 8),
          if (bench) ...[
            Text(
              '$assessed de $count ${count == 1 ? "repetición evaluada" : "repeticiones evaluadas"}',
              style: mono,
            ),
            const SizedBox(height: 8),
            if (unassessed > 0)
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
                    : bench
                    ? 'No detectamos desvíos de retorno en las repeticiones evaluadas.'
                    : 'No detectamos desvíos en las repeticiones evaluadas.',
                style: const TextStyle(color: muted, height: 1.35),
              ),
          ] else ...[
            for (final r in flags)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: r == flags.first ? ink : surface,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'REP ${two(r.number)}  ·  ${bench ? _interval(r) : timestamp(r.time)}  ·  Δ ${r.excess!.toStringAsFixed(1)}°',
                      style: mono.copyWith(
                        color: r == flags.first ? ground : ink,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      _errorTitle(r.error),
                      style: TextStyle(
                        color: r == flags.first ? ground : ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (r.cue case final cue?)
                      Text(
                        cue,
                        style: TextStyle(
                          height: 1.35,
                          color: r == flags.first ? ground : muted,
                        ),
                      ),
                  ],
                ),
              ),
            if (!simulation) CoachAction(report),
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
          for (final r in report.reps) ...[
            const Divider(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${two(r.number)}${r.error == null ? '' : '  ◆'}',
                    style: mono.copyWith(color: ink),
                  ),
                ),
                Expanded(
                  flex: bench ? 2 : 1,
                  child: Text(
                    bench ? _interval(r) : timestamp(r.time),
                    style: mono,
                  ),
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
            if (bench) ...[
              const SizedBox(height: 4),
              Text(_evidence(r), style: const TextStyle(color: muted)),
            ],
          ],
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

  static String _evidence(Rep r) {
    if (r.score == null) return 'No se ve el inicio o el final. Sin nota.';
    String seconds(int ms) => (ms / 1000).toStringAsFixed(1);
    return [
      'Retorno ${r.value!.toStringAsFixed(1)}°',
      if (r.elbowRom case final rom?)
        'Arco visible del codo ${rom.toStringAsFixed(1)}°',
      'Bajada ${seconds(r.time - r.start!)} s · Subida ${seconds(r.end! - r.time)} s',
    ].join('\n');
  }

  static String _measurement(String? exercise) => switch (exercise) {
    'curl_side' => 'el desplazamiento del brazo durante el curl',
    'squat_side' => 'el recorrido de la sentadilla',
    'shoulder_press_front' => 'la diferencia de extensión entre brazos',
    _ => 'una señal de técnica',
  };

  static String _errorTitle(String? error) => switch (error) {
    'upper_arm_drift' => 'El brazo se desplazó',
    'short_squat' => 'El recorrido fue corto',
    'bench_return_drift' => 'La muñeca terminó en otra posición',
    _ => 'La extensión fue desigual',
  };
}
