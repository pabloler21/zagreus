import 'package:material_ui/material_ui.dart';

import 'storage.dart';
import 'style.dart';
import 'marks.dart';

class Welcome extends StatefulWidget {
  final LocalHistory history;
  final Widget home;
  const Welcome(this.history, this.home, {super.key});
  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> {
  late Future<bool> accepted = widget.history.accepted();
  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: accepted,
    builder: (context, state) {
      if (state.data == true) return widget.home;
      return Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const Wordmark(),
              const SizedBox(height: 40),
              const Text('Antes de empezar', style: heading),
              gap,
              const Text(
                'Grabá una serie de hasta 60 segundos. Al terminar vas a ver tus repeticiones y qué podés corregir.',
              ),
              gap,
              const Text(
                'El video se analiza en este celular. El historial guarda fecha, ejercicio, repeticiones y nota. Podés borrarlo cuando quieras. El coach externo es opcional.',
              ),
              gap,
              const Text(
                'Las mediciones son experimentales y dependen del encuadre. Esto es feedback de técnica, no consejo médico.',
                style: TextStyle(color: muted),
              ),
              gap,
              if (state.hasError) ...[
                const Text('No se pudo abrir el almacenamiento local.'),
                TextButton(
                  onPressed: () => setState(() {
                    accepted = widget.history.accepted();
                  }),
                  child: const Text('Reintentar'),
                ),
              ] else if (state.data == false)
                FilledButton(
                  onPressed: () => setState(() {
                    accepted = widget.history.accept().then((_) => true);
                  }),
                  child: const Text('Entiendo y acepto'),
                )
              else
                const LinearProgressIndicator(),
            ],
          ),
        ),
      );
    },
  );
}
