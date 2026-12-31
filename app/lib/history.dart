import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'set_editor.dart';
import 'style.dart';
import 'workout.dart';
export 'workout.dart';

class ProgressPage extends StatefulWidget {
  final History history;
  const ProgressPage(this.history, {super.key});
  @override
  State<ProgressPage> createState() => _ProgressPageState();
}

class _ProgressPageState extends State<ProgressPage> {
  late Future<List<Entry>> rows = load();
  Map<String, Exercise> namesById = {};
  Future<List<Entry>> load() async {
    final entries = await widget.history.all();
    if (entries.any((e) => e.manual)) {
      namesById = await loadCatalog();
    }
    return entries;
  }

  String nameOf(String id) => namesById[id]?.name ?? exerciseTitle(id);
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
                    const Text('Todavía no hay series.'),
                    gap,
                    const Text(
                      'Grabá una serie o registrala desde Ejercicios para ver el resumen acá.',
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
                      label: Text(nameOf(name)),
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
              if (series.any((e) => !e.manual))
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
                    Text(e.summary),
                  ],
                ),
                const SizedBox(height: 8),
                if (e.manual)
                  const Text('Registro manual · Sin nota', style: mono),
                if (e.tempo case final tempo?)
                  Text(tempo, style: const TextStyle(color: muted)),
                if (e.score != null)
                  LinearProgressIndicator(
                    value: e.score! / 10,
                    backgroundColor: line,
                    color: ink,
                    minHeight: 8,
                  ),
                TextButton(onPressed: () => edit(e), child: Text(e.loadLabel)),
                const Divider(),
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
