import 'package:material_ui/material_ui.dart';

import 'offline.dart';
import 'result.dart';
import 'style.dart';

void main() => runApp(
  MaterialApp(
    theme: night,
    debugShowCheckedModeBanner: false,
    home: const Preview(),
    builder: (context, child) => ColoredBox(
      color: surface,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: child,
        ),
      ),
    ),
  ),
);

class Preview extends StatelessWidget {
  const Preview({super.key});
  Future<void> choose(BuildContext context, String key) async {
    final report = await example(key);
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Simulación')),
          body: Result(report, '', () => Navigator.pop(context), null),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
        children: [
          const Text('ZAGREUS   /   SIMULACIÓN', style: mono),
          const SizedBox(height: 56),
          const Text('Probá una serie', style: heading),
          gap,
          const Text(
            'Elegí un movimiento para ver cómo se cuentan las repeticiones y qué marca el análisis. Los ejemplos son sintéticos.',
            style: TextStyle(color: muted, fontSize: 17, height: 1.4),
          ),
          const SizedBox(height: 36),
          for (final row in const [
            ('01', 'curl_side0', 'Curl de bíceps', 'De costado'),
            ('02', 'shoulder_press_front0', 'Press de hombros', 'De frente'),
            ('03', 'squat_left', 'Sentadilla', 'De costado'),
            ('04', 'empty', 'Sin persona', 'Sin detección'),
          ]) ...[
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Text(row.$1, style: mono),
              title: Text(row.$3),
              subtitle: Text(row.$4, style: const TextStyle(color: muted)),
              trailing: const Icon(Icons.arrow_forward),
              onTap: () => choose(context, row.$2),
            ),
          ],
          const Divider(),
          gap,
          const Text(
            'Análisis experimental. Los ejemplos no se guardan.',
            style: TextStyle(color: muted),
          ),
        ],
      ),
    ),
  );
}
