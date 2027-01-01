import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'exercise_page.dart';
import 'main_fault.dart';
import 'marks.dart';
import 'offline.dart';
import 'press_guide.dart';
import 'profile.dart';
import 'provider.dart';
import 'style.dart';
import 'workout.dart';

typedef _Last = ({Entry entry, String name, String? cue});

class StartPage extends StatefulWidget {
  final History history;
  final VoidCallback capture;

  /// Changes when a set may have been written down: home reads it again.
  final int visit;
  const StartPage(
    this.history, {
    required this.capture,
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
        final name = (await loadCatalog())[entry.exercise]?.name;
        if (name != null) {
          final coaching = entry.manual ? null : entry.coaching;
          final card = coaching == null
              ? null
              : (await loadCards())[entry.exercise];
          final fault = card == null ? null : mainFault(card, coaching!.reps);
          last = (entry: entry, name: name, cue: fault?.cue);
        }
      }
    } catch (_) {
      // The empty home still records.
    }
    if (mounted) setState(() => read = (last,));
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
    final (:entry, :name, :cue) = last;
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
                      child: Movement(
                        entry.exercise,
                        key: ValueKey(entry.exercise),
                        height: double.infinity,
                        cycles: 2,
                      ),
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
                gap,
                record,
              ],
            ),
          ),
        ),
      ],
    );
  }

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

class ProfileTab extends StatelessWidget {
  final History history;
  const ProfileTab(this.history, {super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Perfil')),
    body: SafeArea(
      child: ListView(
        padding: page,
        children: [
          for (final (name, subtitle, screen) in [
            (
              'Tus datos',
              'Altura, peso, edad y sexo opcionales.',
              ProfilePage(history),
            ),
            (
              'Ajustes del coach',
              'Clave, modelo y objetivo para consultar al coach.',
              CoachSettings(history),
            ),
          ]) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(name),
              subtitle: Text(subtitle, style: const TextStyle(color: muted)),
              trailing: const Glyph(Mark.next),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => screen),
              ),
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
  );
}
