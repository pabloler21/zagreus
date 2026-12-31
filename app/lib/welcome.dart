import 'package:material_ui/material_ui.dart';

import 'storage.dart';
import 'style.dart';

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
              const Text('ZAGREUS   /   01', style: mono),
              const SizedBox(height: 56),
              const Text('Antes de empezar', style: heading),
              gap,
              const Text(
                'Las mediciones son experimentales. La perspectiva y el encuadre pueden cambiar la nota. Esto es feedback de técnica, no consejo médico.',
              ),
              gap,
              const Text(
                'El análisis se hace en este dispositivo. Guardamos fecha, ejercicio, cantidad y nota. Podés borrar el historial. El coach externo es opcional.',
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
