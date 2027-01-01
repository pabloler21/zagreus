import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'exercise_page.dart';
import 'marks.dart';
import 'provider.dart';
import 'result.dart';
import 'style.dart';
import 'workout.dart';

/// The one list of exercises. With [groups], each catalog group gets its label.
List<Widget> exerciseTiles(
  Iterable<Exercise> exercises, {
  bool groups = false,
  String Function(Exercise)? subtitle,
  Widget? trailing,
  void Function(Exercise)? onTap,
}) {
  String? group;
  return [
    for (final e in exercises) ...[
      if (groups && group != e.group)
        Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 4),
          child: Text((group = e.group).toUpperCase(), style: mono),
        ),
      const Divider(height: 1),
      ListTile(
        key: Key('coach_${e.id}'),
        contentPadding: EdgeInsets.zero,
        title: Text(e.name),
        subtitle: Text(
          subtitle?.call(e) ?? e.view,
          style: const TextStyle(color: muted),
        ),
        trailing: trailing,
        onTap: onTap == null ? null : () => onTap(e),
      ),
    ],
  ];
}

/// A picked exercise, null inside for "No sé cuál es".
typedef Choice = ({Exercise? exercise});

/// Up to three different exercises, newest set first, manual sets included.
List<String> recentExercises(List<Entry> entries) =>
    ([...entries]..sort((a, b) => b.date.compareTo(a.date)))
        .map((e) => e.exercise)
        .toSet()
        .take(3)
        .toList();

Widget _exerciseTile(Exercise e, ValueChanged<Exercise> onTap) => ListTile(
  key: Key('coach_${e.id}'),
  contentPadding: EdgeInsets.zero,
  title: Text(e.name),
  subtitle: Text(e.view, style: const TextStyle(color: muted)),
  trailing: const Glyph(Mark.next),
  onTap: () => onTap(e),
);

/// Exercises under their catalog group, one group open at a time.
class ExerciseGroups extends StatefulWidget {
  final Iterable<Exercise> exercises;
  final ValueChanged<Exercise> onTap;
  const ExerciseGroups(this.exercises, {required this.onTap, super.key});
  @override
  State<ExerciseGroups> createState() => _ExerciseGroupsState();
}

class _ExerciseGroupsState extends State<ExerciseGroups> {
  String? open;

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<Exercise>>{};
    for (final e in widget.exercises) {
      (groups[e.group] ??= []).add(e);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: group, value: items) in groups.entries) ...[
          const Divider(height: 1),
          MergeSemantics(
            child: Semantics(
              expanded: open == group,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(group),
                subtitle: Text(
                  '${items.length} ${items.length == 1 ? "ejercicio" : "ejercicios"}',
                  style: const TextStyle(color: muted),
                ),
                trailing: Glyph(open == group ? Mark.up : Mark.down),
                onTap: () =>
                    setState(() => open = open == group ? null : group),
              ),
            ),
          ),
          if (open == group)
            for (final e in items)
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: _exerciseTile(e, widget.onTap),
              ),
        ],
        const Divider(height: 1),
      ],
    );
  }
}

class CatalogPage extends StatefulWidget {
  final History history;
  final CoachRequest coach;
  const CatalogPage(this.history, {this.coach = requestCoach, super.key});
  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  late Future<(Map<String, Exercise>, List<String>)> content = load();

  Future<(Map<String, Exercise>, List<String>)> load() async {
    final catalog = await loadCatalog();
    var recent = const <String>[];
    try {
      recent = recentExercises([
        for (final e in await widget.history.all())
          if (catalog.containsKey(e.exercise)) e,
      ]);
    } catch (_) {
      // The list works without recents.
    }
    return (catalog, recent);
  }

  Future<void> details(Exercise exercise) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ExercisePage(widget.history, exercise, coach: widget.coach),
      ),
    );
    // A set written down on the card changes the recents.
    if (mounted) {
      setState(() {
        content = load();
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: const Back()),
    body: SafeArea(
      child: FutureBuilder(
        future: content,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('No se pudo abrir el catálogo.'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final (catalog, recent) = snapshot.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
            children: [
              Text('¿Qué vas a hacer?', style: heading.copyWith(fontSize: 38)),
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 24),
                const Text('RECIENTES', style: mono),
                for (final id in recent) _exerciseTile(catalog[id]!, details),
              ],
              const SizedBox(height: 24),
              const Text('POR MÚSCULO', style: mono),
              const SizedBox(height: 8),
              ExerciseGroups(catalog.values, onTap: details),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('No sé cuál es'),
                trailing: const Glyph(Mark.next),
                onTap: () => Navigator.pop<Choice>(context, (exercise: null)),
              ),
            ],
          );
        },
      ),
    ),
  );
}
