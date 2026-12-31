import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'coach.dart';
import 'session.dart';
import 'style.dart';

const _store = FlutterSecureStorage();
const _name = 'openrouter_key';

Future<List<Rep>> requestRanking(Report report) async {
  final key = await _store.read(key: _name);
  if (key == null || key.isEmpty) {
    throw const Failure('Guardá tu clave en Ajustes del coach.');
  }
  final prompt = await rootBundle.loadString('assets/coach/prompt.txt');
  final schema = jsonDecode(
    await rootBundle.loadString('assets/coach/schema.json'),
  );
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  Future<List<Rep>> send() async {
    final req = await client.postUrl(
      Uri.https('openrouter.ai', '/api/v1/chat/completions'),
    );
    req.followRedirects = false;
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    req.headers.contentType = ContentType.json;
    req.add(
      utf8.encode(
        jsonEncode({
          'model': 'openrouter/free',
          'max_tokens': 300,
          'messages': [
            {'role': 'system', 'content': prompt},
            {'role': 'user', 'content': jsonEncode(observations(report))},
          ],
          'response_format': {
            'type': 'json_schema',
            'json_schema': {'name': 'coach', 'strict': true, 'schema': schema},
          },
        }),
      ),
    );
    final response = await req.close();
    if (response.statusCode != 200) throw const FormatException();
    final body = jsonDecode(await utf8.decoder.bind(response).join());
    return validateAdvice(
      report,
      jsonDecode(body['choices'][0]['message']['content']),
    );
  }

  try {
    return await send().timeout(const Duration(seconds: 20));
  } finally {
    client.close(force: true);
  }
}

class CoachSettings extends StatefulWidget {
  const CoachSettings({super.key});
  @override
  State<CoachSettings> createState() => _CoachSettingsState();
}

class _CoachSettingsState extends State<CoachSettings> {
  final key = TextEditingController();
  String status = '';
  bool busy = false;
  @override
  void dispose() {
    key.dispose();
    super.dispose();
  }

  Future<void> update(bool remove) async {
    if (busy) return;
    final value = key.text.trim();
    if (!remove && value.isEmpty) {
      setState(() => status = 'Ingresá una clave antes de guardarla.');
      return;
    }
    if (remove) {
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
    }
    setState(() => busy = true);
    try {
      if (remove) {
        await _store.delete(key: _name);
      } else {
        await _store.write(key: _name, value: value);
      }
      if (mounted) {
        setState(() {
          key.clear();
          status = remove ? 'Clave borrada.' : 'Clave guardada.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => status = 'No se pudo acceder al almacenamiento seguro.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ajustes del coach')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Las recomendaciones locales funcionan sin clave. Si pedís priorizar con OpenRouter, enviamos solo los números de repetición, los identificadores de error y los grados de exceso a su modelo gratuito.',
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
            onPressed: busy ? null : () => update(false),
            child: const Text('Guardar clave'),
          ),
          TextButton(
            onPressed: busy ? null : () => update(true),
            child: const Text('Borrar clave'),
          ),
          Text(status),
        ],
      ),
    ),
  );
}

class CoachAction extends StatefulWidget {
  final Report report;
  const CoachAction(this.report, {super.key});
  @override
  State<CoachAction> createState() => _CoachActionState();
}

class _CoachActionState extends State<CoachAction> {
  String message = '';
  bool busy = false;
  Future<void> rank() async {
    setState(() => busy = true);
    try {
      final items = await requestRanking(widget.report);
      if (mounted) {
        setState(
          () => message = items
              .map((r) => 'Rep ${r.number} · ${r.cue}')
              .join('\n'),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => message = e is Failure
              ? e.message
              : 'No se pudo validar la respuesta. Usá las sugerencias locales.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (message.isNotEmpty) Text(message),
      TextButton(
        onPressed: busy ? null : rank,
        child: Text(busy ? 'Consultando…' : 'Priorizar con OpenRouter'),
      ),
    ],
  );
}
