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
              _metric(report.score?.toStringAsFixed(1) ?? '—', 'NOTA / 10'),
            ],
          ),
          const SizedBox(height: 18),
          _sectionLabel('MEDICIÓN EXPERIMENTAL'),
          const SizedBox(height: 6),
          Text(
            'Evaluamos ${_measurement(report.exercise)}.',
            style: const TextStyle(fontSize: 15, height: 1.35, color: ink),
          ),
          const SizedBox(height: 8),
          if (flags.isEmpty)
            Text(
              report.score == null
                  ? 'No hubo mediciones suficientes para calcular una nota.'
                  : 'No detectamos desvíos en las repeticiones evaluadas.',
              style: const TextStyle(color: muted, height: 1.35),
            )
          else ...[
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
                      'REP ${two(r.number)}  ·  ${timestamp(r.time)}  ·  Δ ${r.excess!.toStringAsFixed(1)}°',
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
          const SizedBox(height: 18),
          if (report.raw['replay'] != null) Replay(report, path),
          const SizedBox(height: 12),
          _sectionLabel('DETALLE POR REPETICIÓN'),
          const SizedBox(height: 8),
          const Row(
            children: [
              Expanded(child: Text('REP', style: mono)),
              Expanded(child: Text('TIEMPO', style: mono)),
              Expanded(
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
                Expanded(child: Text(timestamp(r.time), style: mono)),
                Expanded(
                  child: Text(
                    r.score?.toStringAsFixed(1) ?? '—',
                    textAlign: TextAlign.right,
                    style: mono.copyWith(color: ink),
                  ),
                ),
              ],
            ),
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

  static String _measurement(String? exercise) => switch (exercise) {
    'curl_side' => 'el desplazamiento del brazo durante el curl',
    'squat_side' => 'el recorrido de la sentadilla',
    'shoulder_press_front' => 'la diferencia de extensión entre brazos',
    _ => 'una señal de técnica',
  };

  static String _errorTitle(String? error) => switch (error) {
    'upper_arm_drift' => 'El brazo se desplazó',
    'short_squat' => 'El recorrido fue corto',
    _ => 'La extensión fue desigual',
  };
}
