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
  final String path;
  const Result(this.report, this.path, this.again, this.history, {super.key});
  @override
  Widget build(BuildContext context) {
    final flags = localAdvice(report);
    final count = report.reps.length;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          path.isEmpty
              ? 'SIMULACIÓN   /   SIN GUARDAR'
              : 'ZAGREUS   /   INFORME',
          style: mono,
        ),
        gap,
        Text(exerciseTitle(report.exercise), style: heading),
        gap,
        if (report.exercise == null)
          Text(report.message ?? 'Revisá el encuadre y grabá otra serie.')
        else ...[
          if (report.raw['replay'] != null) ...[Replay(report, path), gap],
          const Text('MEDICIÓN EXPERIMENTAL', style: mono),
          Text(
            report.score?.toStringAsFixed(1) ?? '—',
            style: heading.copyWith(fontSize: 96),
          ),
          Text(
            '${count == 1 ? "1 repetición" : "$count repeticiones"} · Se evaluó una sola señal de técnica.',
            style: const TextStyle(color: muted),
          ),
          gap,
          if (path.isNotEmpty && flags.isNotEmpty) CoachAction(report),
          for (final r in flags)
            Container(
              padding: const EdgeInsets.all(16),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: r == flags.first ? ink : surface,
                borderRadius: BorderRadius.circular(4),
              ),
              child: DefaultTextStyle(
                style: TextStyle(
                  fontFamily: 'Instrument',
                  fontSize: 16,
                  color: r == flags.first ? ground : ink,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Rep ${two(r.number)} · ${timestamp(r.time)} · Δ ${r.excess!.toStringAsFixed(1)}°',
                      style: const TextStyle(
                        fontFamily: 'DMMono',
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      switch (r.error) {
                        'upper_arm_drift' => 'El brazo se desplazó',
                        'short_squat' => 'El recorrido fue corto',
                        _ => 'La extensión fue desigual',
                      },
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(r.cue!),
                  ],
                ),
              ),
            ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('REP', style: mono),
              Text('GIRO', style: mono),
              Text('NOTA', style: mono),
            ],
          ),
          for (final r in report.reps) ...[
            const Divider(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${two(r.number)} ${r.error == null ? " " : "◆"}',
                  style: mono.copyWith(color: ink),
                ),
                Text(timestamp(r.time), style: mono),
                Text(
                  r.score?.toStringAsFixed(1) ?? '—',
                  style: mono.copyWith(color: ink),
                ),
              ],
            ),
          ],
        ],
        gap,
        const Text(
          'Esto es feedback de técnica, no consejo médico.',
          style: TextStyle(color: muted),
        ),
        gap,
        FilledButton(
          onPressed: again,
          child: Text(path.isEmpty ? 'Volver' : 'Grabar otra serie'),
        ),
        if (history != null)
          TextButton(onPressed: history, child: const Text('Historial')),
      ],
    );
  }
}
