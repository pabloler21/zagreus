import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'style.dart';
import 'workout.dart';

/// A pasted value can bring symbols or spaces along: only the number stays.
final wholeOnly = [FilteringTextInputFormatter.digitsOnly],
    decimalOnly = [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))];

double? decimalInput(String input) {
  final text = input.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(text)) return null;
  final value = double.tryParse(text);
  return value != null && value.isFinite ? value : null;
}

class ProfilePage extends StatefulWidget {
  final History history;
  const ProfilePage(this.history, {super.key});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final form = GlobalKey<FormState>();
  final height = TextEditingController(),
      weight = TextEditingController(),
      age = TextEditingController();
  Profile? original;
  String? sex, error;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final p = await widget.history.profile();
      if (!mounted) return;
      height.text = decimalText(p.heightCm);
      weight.text = decimalText(p.weightKg);
      age.text = p.age?.toString() ?? '';
      sex = p.sex;
      setState(() => original = p);
    } catch (_) {
      if (mounted) setState(() => error = 'No se pudo abrir el perfil.');
    }
  }

  @override
  void dispose() {
    height.dispose();
    weight.dispose();
    age.dispose();
    super.dispose();
  }

  Future<void> persist(Profile profile) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.history.setProfile(profile);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = 'No se pudo guardar el cambio. Volvé a intentar.';
        });
      }
    }
  }

  void save() {
    if (!form.currentState!.validate()) return;
    final kg = decimalInput(weight.text);
    persist(
      Profile(
        heightCm: decimalInput(height.text),
        weightKg: kg,
        weighedAt: kg == null
            ? null
            : kg == original!.weightKg
            ? original!.weighedAt
            : DateTime.now().toUtc(),
        age: int.tryParse(age.text.trim()),
        sex: sex,
      ),
    );
  }

  Future<void> remove() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Borrar el perfil?'),
        content: const Text(
          'Se borrarán tus datos personales de este celular. Se conservan las series del historial y sus rangos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Borrar'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await persist(const Profile());
  }

  Widget field(
    String label,
    TextEditingController controller,
    (int, int) range, {
    bool integer = false,
  }) => TextFormField(
    controller: controller,
    keyboardType: TextInputType.numberWithOptions(decimal: !integer),
    inputFormatters: integer ? wholeOnly : decimalOnly,
    decoration: InputDecoration(labelText: label),
    maxLength: integer ? 3 : 7,
    validator: (text) {
      final input = text?.trim() ?? '';
      if (input.isEmpty) return null;
      final value = integer ? int.tryParse(input) : decimalInput(input);
      return value != null && value >= range.$1 && value <= range.$2
          ? null
          : 'Tiene que ser un número de ${range.$1} a ${range.$2}.';
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Tus datos')),
    body: SafeArea(
      child: original == null
          ? Center(
              child: error == null
                  ? const CircularProgressIndicator()
                  : Text(error!),
            )
          : Form(
              key: form,
              child: SingleChildScrollView(
                padding: page,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('SOLO EN ESTE CELULAR', style: mono),
                    gap,
                    const Text(
                      'Todos los datos son opcionales. El peso, la edad y el sexo sirven para calcular tu rango. No afectan la nota ni se envían al coach.',
                    ),
                    gap,
                    field('Altura (cm)', height, Profile.heights),
                    field('Peso corporal (kg)', weight, Profile.weights),
                    if (original?.weighedAt case final date?)
                      Text(
                        'Último cambio de peso · ${date.toLocal().toString().substring(0, 10)}',
                        style: const TextStyle(color: muted),
                      ),
                    field('Edad (años)', age, Profile.ages, integer: true),
                    DropdownButtonFormField<String>(
                      initialValue: sex?.split('_').first ?? '',
                      decoration: const InputDecoration(labelText: 'Sexo'),
                      items: const [
                        DropdownMenuItem(value: '', child: Text('Sin indicar')),
                        DropdownMenuItem(
                          value: 'female',
                          child: Text('Femenino'),
                        ),
                        DropdownMenuItem(
                          value: 'male',
                          child: Text('Masculino'),
                        ),
                        DropdownMenuItem(value: 'other', child: Text('Otro')),
                      ],
                      onChanged: (value) =>
                          setState(() => sex = value == '' ? null : value),
                    ),
                    if (sex?.startsWith('other') ?? false)
                      DropdownButtonFormField<String>(
                        initialValue: sex,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '¿Con qué tabla te comparamos?',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'other',
                            child: Text('Sin indicar'),
                          ),
                          DropdownMenuItem(
                            value: 'other_female',
                            child: Text('Mujeres'),
                          ),
                          DropdownMenuItem(
                            value: 'other_male',
                            child: Text('Hombres'),
                          ),
                        ],
                        onChanged: (value) => setState(() => sex = value),
                      ),
                    gap,
                    const Text('Calorías · Sin estimación', style: mono),
                    const SizedBox(height: 6),
                    const Text(
                      'Todavía no validamos un método para estimar el gasto por serie.',
                      style: TextStyle(color: muted),
                    ),
                    if (error != null) Text(error!),
                    gap,
                    FilledButton(
                      onPressed: saving ? null : save,
                      child: const Text('Guardar perfil'),
                    ),
                    TextButton(
                      onPressed: saving ? null : remove,
                      child: const Text('Borrar perfil'),
                    ),
                  ],
                ),
              ),
            ),
    ),
  );
}
