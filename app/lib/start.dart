import 'package:material_ui/material_ui.dart';

import 'marks.dart';
import 'press_guide.dart';
import 'style.dart';

class StartPage extends StatelessWidget {
  final VoidCallback capture, history, settings;
  const StartPage({
    required this.capture,
    required this.history,
    required this.settings,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final compact =
        MediaQuery.sizeOf(context).width < 380 ||
        MediaQuery.textScalerOf(context).scale(14) > 17;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 18),
          children: [
            Row(
              children: [
                const Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Wordmark(),
                  ),
                ),
                if (compact)
                  IconButton(
                    onPressed: history,
                    tooltip: 'Historial',
                    icon: const Glyph(Mark.history),
                  )
                else
                  TextButton.icon(
                    onPressed: history,
                    label: const Text('Historial'),
                    icon: const Glyph(Mark.history, size: 19),
                  ),
                IconButton(
                  onPressed: settings,
                  tooltip: 'Ajustes',
                  icon: const Glyph(Mark.adjustments),
                ),
              ],
            ),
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
            FilledButton.icon(
              onPressed: capture,
              icon: const Glyph(Mark.camera, size: 24),
              label: const Text('Grabar serie'),
            ),
          ],
        ),
      ),
    );
  }
}

class Options extends StatelessWidget {
  final Widget coach, profile;
  const Options({required this.coach, required this.profile, super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ajustes')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(22),
        children: [
          const Text('FUNCIONES OPCIONALES', style: mono),
          gap,
          const Text(
            'Podés grabar y recibir recomendaciones sin configurar nada. El análisis se hace en este celular.',
          ),
          gap,
          for (final (title, subtitle, page) in [
            ('Mi perfil', 'Altura, peso, edad y sexo opcionales.', profile),
            (
              'Ajustes del coach',
              'Clave, modelo y objetivo para consultar al coach.',
              coach,
            ),
          ]) ...[
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(title),
              subtitle: Text(subtitle, style: const TextStyle(color: muted)),
              trailing: const Glyph(Mark.next),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => page),
              ),
            ),
          ],
          const Divider(),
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
