import 'package:material_ui/material_ui.dart';

import 'profile.dart' show decimalInput, decimalOnly, wholeOnly;
import 'workout.dart';
import 'style.dart';

class SetEditor extends StatefulWidget {
  final History history;
  final Entry? existing;
  final String exercise, name;
  const SetEditor(
    this.history,
    this.exercise,
    this.name, {
    this.existing,
    super.key,
  });
  @override
  State<SetEditor> createState() => _SetEditorState();
}

class _SetEditorState extends State<SetEditor> {
  final reps = TextEditingController();
  late final weight = TextEditingController(
    text: decimalText(widget.existing?.load?.kg),
  );
  late bool perSide = widget.existing?.load?.perSide ?? false;
  bool saving = false;
  String? error;
  @override
  void dispose() {
    reps.dispose();
    weight.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final existing = widget.existing;
    final n = int.tryParse(reps.text.trim());
    if (existing == null && (n == null || n < 1)) {
      setState(() => error = 'Ingresá las repeticiones completas.');
      return;
    }
    final kg = decimalInput(weight.text);
    if (weight.text.trim().isNotEmpty && kg == null) {
      setState(
        () => error = 'La carga tiene que ser un número, por ejemplo 82,5.',
      );
      return;
    }
    final load = kg == null ? null : (kg: kg, perSide: perSide);
    setState(() => saving = true);
    try {
      if (existing == null) {
        await widget.history.save(
          Entry(
            DateTime.now().toUtc(),
            widget.exercise,
            n!,
            null,
            manual: true,
            load: load,
          ),
        );
      } else {
        await widget.history.setLoad(existing.id, load);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          error = 'No se guardó la serie. Revisá el historial.';
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.existing == null ? 'Registro manual' : 'Editar carga'),
    ),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.name, style: title),
            gap,
            if (widget.existing == null) ...[
              const Text(
                'Esta serie se guarda sin video, análisis ni nota.',
                style: TextStyle(color: muted),
              ),
              gap,
              TextField(
                controller: reps,
                keyboardType: TextInputType.number,
                inputFormatters: wholeOnly,
                maxLength: 4,
                decoration: const InputDecoration(labelText: 'Repeticiones'),
              ),
            ],
            TextField(
              controller: weight,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: decimalOnly,
              maxLength: 8,
              decoration: const InputDecoration(
                labelText: 'Carga (kg)',
                helperText: 'Opcional. Dejá vacío para omitir la carga.',
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final side in [false, true])
                  ChoiceChip(
                    label: Text(side ? 'Por lado' : 'Total'),
                    selected: side == perSide,
                    onSelected: (_) => setState(() => perSide = side),
                  ),
              ],
            ),
            gap,
            Text(
              perSide ? 'Anotá los kilos de un lado, sin sumar el otro.' : 'Anotá la carga externa completa, incluida la barra si la usaste.',
              style: const TextStyle(color: muted),
            ),
            if (error != null) ...[gap, Text(error!)],
            gap,
            FilledButton(
              onPressed: saving ? null : save,
              child: Text(
                widget.existing == null ? 'Guardar serie' : 'Guardar carga',
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
