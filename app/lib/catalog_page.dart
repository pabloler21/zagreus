import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'marks.dart';
import 'set_editor.dart';
import 'style.dart';
import 'workout.dart';

class CatalogPage extends StatefulWidget {
  final History history;
  final bool allowCapture;
  const CatalogPage(this.history, {this.allowCapture = true, super.key});
  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  late final catalog = loadCatalog();
  String? group;

  Future<void> details(Exercise exercise) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${exercise.group}   /   ${exercise.level}'.toUpperCase(),
                style: mono,
              ),
              gap,
              Text(exercise.name, style: heading.copyWith(fontSize: 38)),
              gap,
              Text(
                '${exercise.pattern} · ${exercise.view}',
                style: const TextStyle(fontSize: 17),
              ),
              const SizedBox(height: 8),
              Text(exercise.guide, style: const TextStyle(height: 1.4)),
              gap,
              const Divider(),
              gap,
              Text(
                exercise.measurable
                    ? 'La medición es experimental. El ejercicio se verifica al terminar la grabación.'
                    : 'Solo guía y registro manual. Este ejercicio todavía no tiene análisis ni nota.',
                style: const TextStyle(color: muted, height: 1.4),
              ),
              gap,
              if (exercise.measurable && widget.allowCapture) ...[
                FilledButton(
                  onPressed: () => Navigator.pop(context, 'capture'),
                  child: const Text('Grabar este ejercicio'),
                ),
                gap,
              ],
              OutlinedButton(
                onPressed: () => Navigator.pop(context, 'manual'),
                child: const Text('Registrar serie manual'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Volver al catálogo'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'capture') {
      Navigator.pop(context, exercise);
      return;
    }
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SetEditor(widget.history, exercise.id, exercise.name),
      ),
    );
    if (mounted && saved == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Serie guardada en el historial.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ejercicios')),
    body: SafeArea(
      child: FutureBuilder<Map<String, Exercise>>(
        future: catalog,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('No se pudo abrir el catálogo.'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final items = snapshot.data!.values;
          final groups = items.map((e) => e.group).toSet();
          final filtered = items.where(
            (e) => group == null || e.group == group,
          );
          return ListView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
            children: [
              Text('Elegí un ejercicio', style: heading.copyWith(fontSize: 38)),
              gap,
              Text(
                '${items.where((e) => e.measurable).length} con análisis experimental. Los demás tienen guía y registro manual.',
                style: const TextStyle(color: muted, height: 1.35),
              ),
              gap,
              Wrap(
                spacing: 8,
                children: [
                  for (final name in <String?>[null, ...groups])
                    ChoiceChip(
                      label: Text(name ?? 'Todos'),
                      selected: group == name,
                      selectedColor: ink,
                      checkmarkColor: ground,
                      labelStyle: TextStyle(
                        color: group == name ? ground : ink,
                      ),
                      onSelected: (_) => setState(() => group = name),
                    ),
                ],
              ),
              gap,
              for (final exercise in filtered) ...[
                const Divider(height: 1),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(exercise.name),
                  subtitle: Text(
                    '${exercise.level} · ${exercise.view}',
                    style: const TextStyle(color: muted),
                  ),
                  trailing: const Glyph(Mark.next),
                  onTap: () => details(exercise),
                ),
              ],
              const Divider(height: 1),
            ],
          );
        },
      ),
    ),
  );
}
