import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'history.dart';
import 'session.dart';
import 'style.dart';

Future<List<Entry>> reconcile(List<Entry> local, List<dynamic> rows) async {
  final entries = {for (final e in local) e.id: e};
  final added = <Entry>[];
  for (final raw in rows) {
    final row = raw as Json;
    if (row.length != 5 ||
        !row.containsKey('score') ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(row['id']) ||
        !const [
          'curl_side',
          'squat_side',
          'shoulder_press_front',
        ].contains(row['exercise'])) {
      throw const FormatException();
    }
    final item = Entry.parse(row);
    if (!item.date.isUtc ||
        item.date.toIso8601String() != row['date'] ||
        item.reps <= 0 ||
        item.reps > 1000 ||
        item.score != null &&
            (!item.score!.isFinite || item.score! < 0 || item.score! > 10)) {
      throw const FormatException();
    }
    final old = entries[item.id];
    if (old == null) {
      added.add(item);
      entries[item.id] = item;
    } else if (old.date != item.date ||
        old.exercise != item.exercise ||
        old.reps != item.reps ||
        old.score != item.score) {
      throw const Failure(
        'Hay series en conflicto. Se conservó el historial local.',
      );
    }
  }
  return added;
}

Future<int> exchange(History history, Uri uri, String token) async {
  if (uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.path != '/sync' ||
      token.length < 32) {
    throw const Failure(
      'Revisá la dirección HTTPS y el token de sincronización.',
    );
  }
  final local = await history.all();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  Future<int> send() async {
    final request = await client.postUrl(uri);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    request.add(utf8.encode(jsonEncode(local.map((e) => e.toJson()).toList())));
    final response = await request.close();
    if (response.statusCode == 409) {
      throw const Failure('Hay series en conflicto.');
    }
    if (response.statusCode != 200) {
      throw const Failure('Revisá el servicio y el token.');
    }
    final bytes = <int>[];
    await for (final part in response) {
      if (bytes.length + part.length > 262144) throw const FormatException();
      bytes.addAll(part);
    }
    final added = await reconcile(local, jsonDecode(utf8.decode(bytes)));
    await history.importAll(added);
    return added.length;
  }

  try {
    return await send().timeout(const Duration(seconds: 30));
  } finally {
    client.close(force: true);
  }
}

class SyncPage extends StatefulWidget {
  final History history;
  const SyncPage(this.history, {super.key});
  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final url = TextEditingController(), token = TextEditingController();
  bool busy = false;
  String status = '';
  @override
  void dispose() {
    url.dispose();
    token.dispose();
    super.dispose();
  }

  Future<void> sync() async {
    if (busy) return;
    final address = url.text.trim();
    final secret = token.text.trim();
    if (address.isEmpty || secret.isEmpty) {
      setState(() => status = 'Ingresá la dirección HTTPS y el token.');
      return;
    }
    late final Uri endpoint;
    try {
      endpoint = Uri.parse(address);
    } on FormatException {
      setState(() => status = 'Revisá la dirección HTTPS.');
      return;
    }
    setState(() => busy = true);
    try {
      final count = await exchange(widget.history, endpoint, secret);
      if (mounted) setState(() => status = 'Series importadas · $count');
    } catch (e) {
      if (mounted) {
        setState(
          () => status = e is Failure
              ? e.message
              : 'No se pudo completar la sincronización.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          token.clear();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Sincronizar')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Se combinarán las series locales con tu servidor privado. Se comparten identificador, fecha, ejercicio, cantidad y nota. Las series borradas en este teléfono podrían volver a aparecer.',
          ),
          gap,
          TextField(
            controller: url,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'https://tu-servidor/sync',
            ),
          ),
          TextField(
            controller: token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Token privado de sincronización',
            ),
          ),
          gap,
          FilledButton(
            onPressed: busy ? null : sync,
            child: const Text('Combinar historiales'),
          ),
          gap,
          Text(status),
        ],
      ),
    ),
  );
}
