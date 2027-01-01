import 'package:material_ui/material_ui.dart';

import 'profile.dart';
import 'rank.dart';
import 'standings.dart';
import 'style.dart';
import 'workout.dart';

/// The rank of the saved set's exercise in the report, or what keeps the set
/// from counting. It carries the load button.
class RankBlock extends StatefulWidget {
  final History history;
  final Entry entry;
  final String name;
  final VoidCallback editLoad;
  const RankBlock(
    this.history,
    this.entry,
    this.name,
    this.editLoad, {
    super.key,
  });
  @override
  State<RankBlock> createState() => _RankBlockState();
}

class _RankBlockState extends State<RankBlock> {
  /// Null while reading and after a failure: only the load button then.
  Standings? standings;
  int reading = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(RankBlock old) {
    super.didUpdateWidget(old);
    if (old.entry != widget.entry) load();
  }

  Future<void> load() async {
    final id = ++reading;
    Standings? found;
    try {
      found = await loadStandings(widget.history);
    } catch (_) {
      // The report works without a rank.
    }
    if (mounted && id == reading) setState(() => standings = found);
  }

  Future<void> completeProfile() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProfilePage(widget.history)),
    );
    if (mounted) await load();
  }

  @override
  Widget build(BuildContext context) {
    final found = standings, coaching = widget.entry.coaching;
    // Minors get no rank, and a set without measurements cannot tell whether
    // its reps were complete.
    final silent =
        found == null ||
        found.minor ||
        coaching == null ||
        coaching.version == 1;
    final gap = silent ? null : found.gap(widget.entry);
    final place = silent || gap != null
        ? null
        : found.lifts[widget.entry.exercise];
    final why = switch (gap) {
      RankGap.reps =>
        'Ninguna repetición completa: esta serie no suma para tu rango.',
      RankGap.table => 'El rango compara con tablas de mujeres y de hombres. Con «Otro» no hay rango.',
      RankGap.perSide => 'El rango necesita los kilos en total, con la barra.',
      RankGap.tooHeavy => 'El rango toma hasta 600 kg.',
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (why != null) Semantics(liveRegion: true, child: Text(why)),
        if (gap == RankGap.profile)
          OutlinedButton(
            onPressed: completeProfile,
            child: const Text(
              'Completá tus datos para ver tu rango',
              textAlign: TextAlign.center,
            ),
          ),
        if (place != null)
          Semantics(
            liveRegion: true,
            container: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Text(
                  'Tu rango en ${widget.name.toLowerCase()}',
                  style: const TextStyle(color: muted),
                ),
                RankView(place),
              ],
            ),
          ),
        if (gap == RankGap.load)
          OutlinedButton(
            onPressed: widget.editLoad,
            child: const Text('¿Cuánto levantaste?'),
          )
        else
          TextButton(
            onPressed: widget.editLoad,
            child: Text(widget.entry.loadLabel),
          ),
      ],
    );
  }
}
