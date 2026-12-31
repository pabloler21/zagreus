import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'style.dart';

class Entry {
  final DateTime date;
  final String exercise;
  final int reps;
  final double? score;
  final String id;
  static final _random = Random.secure();
  Entry(this.date, this.exercise, this.reps, this.score, {String? id})
    : id =
          id ??
          List.generate(
            16,
            (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
          ).join();
  factory Entry.fromReport(Report report) => Entry(
    DateTime.now().toUtc(),
    report.exercise!,
    report.reps.length,
    report.score,
  );
  Json toJson() => {
    'id': id,
    'date': date.toUtc().toIso8601String(),
    'exercise': exercise,
    'reps': reps,
    'score': score,
  };
  factory Entry.parse(Json data) => Entry(
    DateTime.parse(data['date']),
    data['exercise'],
    data['reps'],
    (data['score'] as num?)?.toDouble(),
    id: data['id'] as String,
  );
}

class History {
  final _rows = <Entry>[];
  Future<void> save(Entry item) async {
    _rows.insert(0, item);
  }

  Future<List<Entry>> all() async => List.unmodifiable(_rows);
  Future<void> clear() async => _rows.clear();
  Future<void> importAll(List<Entry> rows) async {
    _rows.addAll(rows);
    _rows.sort((a, b) => b.date.compareTo(a.date));
  }
}

class ProgressPage extends StatefulWidget {
  final History history;
  const ProgressPage(this.history, {super.key});
  @override
  State<ProgressPage> createState() => _ProgressPageState();
}

class _ProgressPageState extends State<ProgressPage> {
  late Future<List<Entry>> rows = widget.history.all();
  String? selected;
  bool clearing = false;
  Future<void> clear() async {
    if (clearing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Borrar el historial local?'),
        content: const Text(
          'Se borrarán los resúmenes guardados en este dispositivo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Borrar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => clearing = true);
    try {
      await widget.history.clear();
      if (mounted) {
        setState(() {
          selected = null;
          rows = widget.history.all();
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo borrar el historial.')),
        );
      }
    } finally {
      if (mounted) setState(() => clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Historial')),
    body: SafeArea(
      child: FutureBuilder<List<Entry>>(
        future: rows,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('No se pudo abrir el historial.'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final entries = snapshot.data!;
          if (entries.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Todavía no hay series reconocidas.'),
                    gap,
                    const Text(
                      'Cuando Zagreus reconozca un ejercicio, vas a ver el resumen acá.',
                    ),
                  ],
                ),
              ),
            );
          }
          final names = entries.map((e) => e.exercise).toSet();
          final active = selected ?? names.first;
          final series = entries.where((e) => e.exercise == active).toList();
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final name in names)
                    ChoiceChip(
                      label: Text(exerciseTitle(name)),
                      selected: active == name,
                      selectedColor: ink,
                      checkmarkColor: ground,
                      labelStyle: TextStyle(
                        color: active == name ? ground : ink,
                      ),
                      onSelected: (_) => setState(() => selected = name),
                    ),
                ],
              ),
              gap,
              Text(
                series.length == 1 ? '1 serie' : '${series.length} series',
                style: heading,
              ),
              gap,
              const Text('NOTA EXPERIMENTAL   /   10', style: mono),
              const SizedBox(height: 8),
              const Text(
                'Acá se guardan los resúmenes. Los videos son temporales.',
                style: TextStyle(color: muted),
              ),
              gap,
              for (final e in series) ...[
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      e.date.toLocal().toString().substring(0, 16),
                      style: mono,
                    ),
                    Text(
                      '${e.reps} ${e.reps == 1 ? "rep" : "reps"}  ·  ${e.score?.toStringAsFixed(1) ?? "—"}',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (e.score != null)
                  LinearProgressIndicator(
                    value: e.score! / 10,
                    backgroundColor: line,
                    color: ink,
                    minHeight: 8,
                  ),
                gap,
              ],
              TextButton(
                onPressed: clearing ? null : clear,
                child: const Text('Borrar historial'),
              ),
            ],
          );
        },
      ),
    ),
  );
}
