import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'coach.dart';
import 'session.dart';
import 'style.dart';
import 'workout.dart';

const _store = FlutterSecureStorage();
const _keyName = 'openrouter_key';
const _modelName = 'openrouter_model';

Failure _failure(String text) => Failure('$text El informe local sigue acá.');

/// Models that reason spend most of their answer on it: with a small limit, or
/// without a low effort, the advice arrives cut or after the timeout.
Json coachBody(
  String model,
  String prompt,
  Object? schema,
  Json request, {
  bool reasoning = true,
}) => {
  'model': model,
  'max_tokens': 3000,
  if (reasoning) 'reasoning': {'effort': 'low'},
  'provider': {'data_collection': 'deny', 'require_parameters': true},
  'messages': [
    {'role': 'system', 'content': prompt},
    {'role': 'user', 'content': jsonEncode(request)},
  ],
  'response_format': {
    'type': 'json_schema',
    'json_schema': {'name': 'coach', 'strict': true, 'schema': schema},
  },
};

/// The provider's own text is never shown.
Failure coachFailure(Object? status) => _failure(switch (status) {
  400 => 'OpenRouter no aceptó el pedido. Revisá el nombre del modelo.',
  401 => 'OpenRouter rechazó la clave. Revisala en Ajustes del coach.',
  402 => 'Tu cuenta de OpenRouter no tiene crédito suficiente.',
  403 => 'OpenRouter bloqueó el pedido con tu clave.',
  // No endpoint meets the data policy and parameters.
  404 || 503 => 'Ese modelo no está disponible con la privacidad que pide la app. Probá con otro.',
  408 => 'El modelo tardó demasiado en responder.',
  // The user's own limit, or the provider's: free models reject often.
  429 => 'El modelo está saturado o llegaste a tu límite de uso. Probá de nuevo en un rato.',
  _ => 'OpenRouter no pudo responder. Probá de nuevo más tarde.',
});

/// Errors can also come inside a 200 body.
List<CoachPoint> parseCoach(Json request, int status, String body) {
  if (status != 200) throw coachFailure(status);
  final invalid = _failure(
    'La respuesta no pasó la revisión. Probá de nuevo o con otro modelo.',
  );
  try {
    final data = jsonDecode(body);
    if (data['error'] case final Map error) throw coachFailure(error['code']);
    final choice = data['choices'][0];
    if (choice['error'] case final Map error) {
      throw coachFailure(error['code']);
    }
    if (choice['finish_reason'] == 'length') {
      throw _failure('La respuesta llegó cortada. Probá con otro modelo.');
    }
    if (choice['finish_reason'] == 'error') throw coachFailure(null);
    return validateCoach(request, jsonDecode(choice['message']['content']));
  } on Failure {
    rethrow;
  } catch (_) {
    throw invalid;
  }
}

Future<List<CoachPoint>> requestCoach(Json request) async {
  final String? key, model;
  try {
    key = await _store.read(key: _keyName);
    model = (await _store.read(key: _modelName))?.trim();
  } catch (_) {
    throw _failure('No se pudo acceder al almacenamiento seguro.');
  }
  if (key == null || key.isEmpty) {
    throw _failure('Guardá tu clave en Ajustes del coach.');
  }
  if (model == null || model.isEmpty) {
    throw _failure('Elegí un modelo en Ajustes del coach.');
  }
  final prompt = await rootBundle.loadString('assets/coach/prompt.txt');
  final schema = jsonDecode(
    await rootBundle.loadString('assets/coach/schema.json'),
  );
  final client = HttpClient();
  Future<(int, String)> send({bool reasoning = true}) async {
    final req = await client.postUrl(
      Uri.https('openrouter.ai', '/api/v1/chat/completions'),
    );
    req.followRedirects = false;
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    req.headers.contentType = ContentType.json;
    req.add(
      utf8.encode(
        jsonEncode(
          coachBody(model!, prompt, schema, request, reasoning: reasoning),
        ),
      ),
    );
    final response = await req.close();
    return (response.statusCode, await utf8.decoder.bind(response).join());
  }

  try {
    const limit = Duration(seconds: 30);
    var (status, body) = await send().timeout(limit);
    // `require_parameters` also drops the models that do not reason.
    if (status == 404) {
      (status, body) = await send(reasoning: false).timeout(limit);
    }
    return parseCoach(request, status, body);
  } on Failure {
    rethrow;
  } on TimeoutException {
    throw _failure('El modelo tardó más de treinta segundos en responder.');
  } catch (_) {
    throw _failure('No pudimos conectar con OpenRouter. Revisá tu conexión.');
  } finally {
    client.close(force: true);
  }
}

class CoachSettings extends StatefulWidget {
  final History history;
  const CoachSettings(this.history, {super.key});
  @override
  State<CoachSettings> createState() => _CoachSettingsState();
}

class _CoachSettingsState extends State<CoachSettings> {
  final key = TextEditingController(), model = TextEditingController();
  Goal? goal;
  bool share = false, busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final storedGoal = await widget.history.goal();
      final storedShare = await widget.history.shareHistory();
      if (!mounted) return;
      setState(() {
        goal = storedGoal;
        share = storedShare;
      });
      final storedModel = await _store.read(key: _modelName);
      if (mounted && model.text.isEmpty) model.text = storedModel ?? '';
    } catch (_) {
      say('No se pudieron leer los ajustes guardados.');
    }
  }

  @override
  void dispose() {
    key.dispose();
    model.dispose();
    super.dispose();
  }

  void say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Runs one write at a time and reports its failure.
  Future<void> save(Future<void> Function() write, [String? done]) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await write();
      if (done != null) say(done);
    } catch (_) {
      say('No se pudo guardar. Probá de nuevo.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> saveKey() async {
    final value = key.text.trim();
    if (value.isEmpty) return say('Ingresá una clave antes de guardarla.');
    await save(() async {
      await _store.write(key: _keyName, value: value);
      key.clear();
    }, 'Clave guardada.');
  }

  Future<void> removeKey() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Borrar la clave guardada?'),
        content: const Text('Podés volver a ingresarla cuando quieras.'),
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
    if (confirmed != true || !mounted) return;
    await save(() async {
      await _store.delete(key: _keyName);
      key.clear();
    }, 'Clave borrada.');
  }

  Future<void> saveModel() {
    final value = model.text.trim();
    return save(
      () => value.isEmpty
          ? _store.delete(key: _modelName)
          : _store.write(key: _modelName, value: value),
      value.isEmpty ? 'Modelo borrado.' : 'Modelo guardado.',
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ajustes del coach')),
    body: SafeArea(
      child: ListView(
        padding: page,
        children: [
          const Text(
            'El informe local funciona sin clave. El coach envía a OpenRouter el ejercicio, las mediciones y los patrones de la serie y tu objetivo. Nunca el video, los puntos del cuerpo, tu perfil ni las fechas.',
          ),
          gap,
          TextField(
            controller: key,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Clave de OpenRouter'),
          ),
          gap,
          FilledButton(
            onPressed: busy ? null : saveKey,
            child: const Text('Guardar clave'),
          ),
          TextButton(
            onPressed: busy ? null : removeKey,
            child: const Text('Borrar clave'),
          ),
          gap,
          TextField(
            controller: model,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Modelo',
              hintText: 'proveedor/modelo',
            ),
          ),
          gap,
          OutlinedButton(
            onPressed: busy ? null : saveModel,
            child: const Text('Guardar modelo'),
          ),
          gap,
          const Text('Objetivo'),
          Wrap(
            spacing: 8,
            children: [
              for (final (value, label) in const [
                (null, 'Sin definir'),
                (Goal.strength, 'Fuerza'),
                (Goal.muscle, 'Músculo'),
                (Goal.technique, 'Técnica'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: goal == value,
                  onSelected: busy
                      ? null
                      : (_) => save(() async {
                          await widget.history.setGoal(value);
                          if (mounted) setState(() => goal = value);
                        }),
                ),
            ],
          ),
          gap,
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Incluir carga y serie anterior'),
            value: share,
            onChanged: busy
                ? null
                : (value) => save(() async {
                    await widget.history.setShareHistory(value);
                    if (mounted) setState(() => share = value);
                  }),
          ),
        ],
      ),
    ),
  );
}
