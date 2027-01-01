import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'fold.dart';
import 'main_fault.dart';
import 'offline.dart';
import 'set_editor.dart';
import 'style.dart';
import 'workout.dart';
export 'workout.dart';

const _months = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// "1 de enero a las 14:05" in local time, with the year only if it is not this
/// one.
String _when(DateTime date) {
  final d = date.toLocal();
  final year = d.year == DateTime.now().year ? '' : ' de ${d.year}';
  return '${d.day} de ${_months[d.month - 1]}$year a las '
      '${two(d.hour)}:${two(d.minute)}';
}

class ProgressPage extends StatefulWidget {
  final History history;
  const ProgressPage(this.history, {super.key});
  @override
  State<ProgressPage> createState() => _ProgressPageState();
}

class _ProgressPageState extends State<ProgressPage> {
  late Future<List<Entry>> rows = load();
  Map<String, Exercise> namesById = {};
  Map<String, Map> cards = {};
  Future<List<Entry>> load() async {
    final entries = await widget.history.all();
    namesById = await loadCatalog();
    cards = await loadCards();
    return entries;
  }

  String nameOf(String id) => namesById[id]?.name ?? 'Serie sin identificar';
  Future<void> edit(Entry e) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SetEditor(
          widget.history,
          e.exercise,
          nameOf(e.exercise),
          existing: e,
        ),
      ),
    );
    if (mounted && changed == true) {
      final updated = widget.history.all();
      setState(() {
        rows = updated;
      });
    }
  }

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

  Widget row(Entry e) {
    final fault = switch ((cards[e.exercise], e.coaching)) {
      (final card?, final coaching?) => mainFault(card, coaching.reps),
      _ => null,
    };
    return Fold(
      nameOf(e.exercise),
      key: ValueKey(e.id),
      subtitle: [
        _when(e.date),
        e.reps == 1 ? '1 rep' : '${e.reps} reps',
        ?e.loadText,
      ].join(' · '),
      value: switch (e.score?.toStringAsFixed(1)) {
        final score? => Text(
          score,
          style: title,
          // Already large: scaled further it leaves no room for the row.
          textScaler: MediaQuery.textScalerOf(context)
              .clamp(maxScaleFactor: 1.3),
          semanticsLabel: 'nota $score',
        ),
        null => null,
      },
      children: [
        if (fault != null) Text(fault.phrase),
        if (e.manual)
          const Text('Registro manual, sin nota')
        else if (e.score == null)
          const Text('Sin nota'),
        if (e.tempo case final tempo?)
          Text(tempo, style: const TextStyle(color: muted)),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => edit(e),
            child: Text(e.load == null ? 'Agregar carga' : 'Editar carga'),
          ),
        ),
      ],
    );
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
                padding: page,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Todavía no hay series.'),
                    gap,
                    const Text(
                      'Grabá o registrá una serie para ver el resumen acá.',
                    ),
                  ],
                ),
              ),
            );
          }
          final names = entries.map((e) => e.exercise).toSet();
          final active = names.contains(selected) ? selected : null;
          final series = entries
              .where((e) => active == null || e.exercise == active)
              .toList();
          return ListView(
            padding: page,
            children: [
              if (names.length > 1) ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 8,
                    children: [
                      for (final id in [null, ...names])
                        ChoiceChip(
                          label: Text(id == null ? 'Todas' : nameOf(id)),
                          selected: active == id,
                          selectedColor: ink,
                          checkmarkColor: ground,
                          labelStyle: TextStyle(
                            color: active == id ? ground : ink,
                          ),
                          onSelected: (_) => setState(() => selected = id),
                        ),
                    ],
                  ),
                ),
                gap,
              ],
              if (series.any((e) => !e.manual))
                const Text('NOTA EXPERIMENTAL   /   10', style: mono),
              for (final (i, e) in series.indexed) ...[
                if (i > 0) const Divider(height: 1),
                row(e),
              ],
              gap,
              const Text(
                'Acá se guardan los resúmenes. Los videos son temporales.',
                style: TextStyle(color: muted),
              ),
              gap,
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
