import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'exercise_page.dart';
import 'fold.dart';
import 'main_fault.dart';
import 'marks.dart';
import 'offline.dart';
import 'press_guide.dart';
import 'profile.dart';
import 'provider.dart';
import 'rank.dart';
import 'standings.dart';
import 'strength.dart';
import 'style.dart';
import 'workout.dart';

typedef _Last = ({
  Entry entry,
  String name,
  String? cue,
  Placement? rank,
  (String, String) demo,
});

/// The exercises with a clip of a real person, made by eval/demos.py.
const _clips = {
  'squat_side',
  'deadlift',
  'lunge',
  'push_up',
  'pull_up',
  'pulldown',
  'shoulder_press_front',
  'triceps_pushdown',
  'crunch',
};

class StartPage extends StatefulWidget {
  final History history;
  final VoidCallback capture, openRanks;

  /// Changes when a set may have been written down: home reads it again.
  final int visit;
  const StartPage(
    this.history, {
    required this.capture,
    required this.openRanks,
    this.visit = 0,
    super.key,
  });
  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  /// Null while reading, a null [_Last] inside without a set to show.
  (_Last?,)? read;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(StartPage old) {
    super.didUpdateWidget(old);
    if (old.visit != widget.visit) load();
  }

  Future<void> load() async {
    _Last? last;
    try {
      final entries = await widget.history.all();
      if (entries.isNotEmpty) {
        final entry = entries.reduce((a, b) => b.date.isAfter(a.date) ? b : a);
        final catalog = await loadCatalog();
        final name = catalog[entry.exercise]?.name;
        final demo = _clips.contains(entry.exercise)
            ? entry.exercise
            : 'deadlift';
        if (name != null) {
          final coaching = entry.manual ? null : entry.coaching;
          final card = coaching == null
              ? null
              : (await loadCards())[entry.exercise];
          final fault = card == null ? null : mainFault(card, coaching!.reps);
          last = (
            entry: entry,
            name: name,
            cue: fault?.cue,
            rank: await rankOf(entry.exercise),
            demo: (demo, catalog[demo]!.name),
          );
        }
      }
    } catch (_) {
      // The empty home still records.
    }
    if (mounted) setState(() => read = (last,));
  }

  /// A failure only leaves home without a rank.
  Future<Placement?> rankOf(String exercise) async {
    try {
      if (!(await loadStrength()).exercises.contains(exercise)) return null;
      return (await loadStandings(widget.history)).lifts[exercise];
    } catch (_) {
      return null;
    }
  }

  Widget get wordmark => const FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Wordmark(),
  );

  Widget get record => FilledButton.icon(
    onPressed: widget.capture,
    icon: const Glyph(Mark.camera, size: 24),
    label: const Text('Grabar serie'),
  );

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 540),
      child: switch (read) {
        null => Padding(
          padding: page,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [wordmark, const Spacer(), record],
          ),
        ),
        (null,) => empty(context),
        (final _Last last,) => lastSet(last),
      },
    ),
  );

  /// The figure takes what the text leaves; with large text the page scrolls.
  Widget lastSet(_Last last) {
    final (:entry, :name, :cue, :rank, :demo) = last;
    final reps = '${entry.reps} ${entry.reps == 1 ? "rep" : "reps"}';
    return CustomScrollView(
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: page,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                wordmark,
                gap,
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 144,
                        maxHeight: 344,
                      ),
                      child: Tracked(demo, key: ValueKey(demo)),
                    ),
                  ),
                ),
                Text(
                  cue == null
                      ? 'Última serie'
                      : 'Para la próxima serie de ${name.toLowerCase()}',
                  style: mono,
                ),
                const SizedBox(height: 8),
                Text(cue ?? '$name, $reps', style: headline),
                if (rank == null)
                  gap
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: rankLink(rank, name),
                  ),
                record,
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Quiet on purpose: what a rank is and how far the next one is belong to
  /// the profile, where this leads.
  Widget rankLink(Placement rank, String name) => TextButton(
    onPressed: widget.openRanks,
    style: TextButton.styleFrom(
      foregroundColor: muted,
      padding: EdgeInsets.zero,
      minimumSize: const Size(0, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    child: Row(
      spacing: 10,
      children: [
        Emblem(rank.id, size: 24),
        Expanded(
          child: Text(
            'Tu rango en ${name.toLowerCase()}',
            semanticsLabel:
                'Tu rango en ${name.toLowerCase()}: '
                '${rankLabel(rank.name, rank.division)}',
          ),
        ),
        const Glyph(Mark.next),
      ],
    ),
  );

  Widget empty(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return ListView(
      shrinkWrap: true,
      padding: page,
      children: [
        wordmark,
        SizedBox(height: height < 700 ? 18 : 36),
        SizedBox(
          height: (height * .31).clamp(144.0, 300.0),
          child: const PressGuide(),
        ),
        SizedBox(height: height < 700 ? 18 : 32),
        Text(
          'Grabá tu serie',
          style: heading.copyWith(fontSize: 46),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),
        const Text(
          'Contá las repeticiones y mirá las mediciones de cada serie. El análisis es experimental.',
          style: TextStyle(fontSize: 16, height: 1.4, color: muted),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        record,
      ],
    );
  }
}

/// A real person being tracked, with the points our own model found.
/// The image itself stops for reduced motion and rests after a few reps.
class Tracked extends StatelessWidget {
  final (String, String) exercise;
  const Tracked(this.exercise, {super.key});

  @override
  Widget build(BuildContext context) {
    final (id, name) = exercise;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        children: [
          // Positioned: the picture takes what is left and never asks for more.
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.asset(
                        'assets/local/demo_$id.webp',
                        excludeFromSemantics: true,
                        // The clips are not in the repository.
                        errorBuilder: (_, _, _) => ExcludeSemantics(
                          child: Movement(
                            id,
                            height: double.infinity,
                            cycles: 2,
                            caption: false,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Ejemplo: ${name.toLowerCase()}',
            style: mono,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class ProfileTab extends StatefulWidget {
  final History history;
  const ProfileTab(this.history, {super.key});
  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  /// Null while reading and after a failure: the tab then has no ranks.
  (Standings, Map<String, Exercise>)? read;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    (Standings, Map<String, Exercise>)? found;
    try {
      found = (await loadStandings(widget.history), await loadCatalog());
    } catch (_) {
      // The links below still work.
    }
    if (mounted) setState(() => read = found);
  }

  static String needed(List<String> missing) {
    final names = [
      for (final id in missing)
        const {
          'weight': 'tu peso',
          'age': 'tu edad',
          'sex': 'tu sexo',
          'table': 'la tabla con la que compararte',
        }[id]!,
    ];
    final last = names.removeLast();
    final listed = names.isEmpty ? last : '${names.join(', ')} y $last';
    return 'El rango necesita $listed.';
  }

  List<Widget> ranks(Standings found, Map<String, Exercise> names) {
    if (found.minor) {
      return const [Text('Los rangos son para mayores de 18 años.')];
    }
    final overall = found.overall;
    return [
      if (overall == null) ...[
        const Text('Sin rango general', style: title),
      ] else
        Row(
          spacing: 16,
          children: [
            Emblem(overall.id, size: 84),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  const Text('Rango general', style: TextStyle(color: muted)),
                  Text(
                    rankLabel(overall.name, overall.division),
                    style: title,
                    // Scaled further, the longest name breaks by the emblem.
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.3),
                  ),
                  RankBar(overall),
                ],
              ),
            ),
          ],
        ),
      const SizedBox(height: 8),
      const Text(
        'Cada ejercicio tiene su rango, según tu mejor serie. El general es el promedio de los tres.',
        style: TextStyle(color: muted, height: 1.4),
      ),
      if (found.missing.isNotEmpty) ...[gap, Text(needed(found.missing))],
      for (final MapEntry(key: id, value: lift) in found.lifts.entries) ...[
        const Divider(height: 32),
        Text(names[id]?.name ?? id, style: const TextStyle(color: muted)),
        const SizedBox(height: 8),
        if (lift == null) const Text('Sin rango') else RankView(lift),
      ],
      gap,
      Fold(
        'Qué es este rango',
        children: [
          for (final text in [
            'De menor a mayor: ${found.scale.names.join(', ')}.',
            'Compara tu máximo estimado con el de quienes compiten sin equipo de ayuda y con control antidoping, del mismo sexo, peso corporal y edad.',
            'Es una aproximación, no un nivel certificado ni un dato médico.',
            'Los kilos son los que declarás: la cámara no los comprueba.',
            'Cuentan solo las repeticiones completas que el análisis vio, hasta 5.',
            'Las referencias salen de los datos de OpenPowerlifting, openpowerlifting.org.',
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                text,
                style: const TextStyle(color: muted, height: 1.4),
              ),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Perfil')),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (read case (final found, final names)) ...[
              ...ranks(found, names),
              const Divider(height: 32),
            ],
            for (final (name, subtitle, screen) in [
              (
                'Tus datos',
                'Altura, peso, edad y sexo opcionales.',
                ProfilePage(widget.history),
              ),
              (
                'Ajustes del coach',
                'Clave, modelo y objetivo para consultar al coach.',
                CoachSettings(widget.history),
              ),
            ]) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(name),
                subtitle: Text(subtitle, style: const TextStyle(color: muted)),
                trailing: const Glyph(Mark.next),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => screen),
                  );
                  if (mounted) await load();
                },
              ),
              const Divider(),
            ],
            gap,
            const Text('El análisis se hace en este celular.'),
            gap,
            const Text(
              'Esto es feedback de técnica, no consejo médico.',
              style: TextStyle(color: muted),
            ),
          ],
        ),
      ),
    ),
  );
}
