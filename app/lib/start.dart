import 'package:material_ui/material_ui.dart';

import 'marks.dart';
import 'press_guide.dart';
import 'style.dart';

const movements = [
  ('coach_curl_side', 'Curl de bíceps', 'De costado'),
  ('coach_shoulder_press_front', 'Press de hombros', 'De frente'),
  ('coach_squat_side', 'Sentadilla', 'De costado'),
  ('coach_bench_side', 'Press de banca', 'De costado'),
];

class StartPage extends StatelessWidget {
  final VoidCallback capture, demo, history, settings, catalog;
  final String message;
  const StartPage({
    required this.capture,
    required this.catalog,
    required this.demo,
    required this.history,
    required this.settings,
    required this.message,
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
              'Analizá curl, press de hombros, press de banca o sentadilla. Para otros ejercicios, usá el registro manual.',
              style: TextStyle(fontSize: 16, height: 1.4, color: muted),
              textAlign: TextAlign.center,
            ),
            if (message.isNotEmpty) ...[gap, Text(message)],
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: capture,
              icon: const Glyph(Mark.camera, size: 24),
              label: const Text('Grabar serie'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: catalog,
                    child: const Text('Ejercicios'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextButton(
                    onPressed: demo,
                    child: const Text(
                      'Probar sin cámara',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ),
            gap,
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Cómo ubicar la cámara'),
              subtitle: const Text(
                'Ver ejercicios y ángulos',
                style: TextStyle(color: muted),
              ),
              trailing: const Glyph(Mark.next),
              onTap: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => const FramingGuide(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FramingGuide extends StatelessWidget {
  const FramingGuide({super.key});
  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Cómo grabarte', style: heading.copyWith(fontSize: 36)),
          gap,
          const Text(
            'Apoyá el celular y alejate hasta que se vean las manos y los pies durante todo el movimiento. Para press de banca, ponelo de costado a la altura del banco, con hombro, cadera, codo y muñeca en cuadro.',
          ),
          gap,
          for (final item in movements) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(item.$2, style: const TextStyle(fontSize: 17)),
                  Text(item.$3, style: const TextStyle(color: muted)),
                ],
              ),
            ),
          ],
          const Divider(),
          gap,
          const Text(
            'Una persona y un ejercicio por serie. Grabá hasta 60 segundos. El ejercicio se detecta al terminar.',
          ),
          gap,
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Entendido'),
          ),
        ],
      ),
    ),
  );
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
