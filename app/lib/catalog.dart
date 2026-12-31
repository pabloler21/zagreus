import 'package:flutter/services.dart';
import 'package:yaml/yaml.dart';

import 'rules.dart';

class Exercise {
  final String id, group, name, pattern, view, guide;
  Exercise(this.id, this.group, YamlMap data)
    : name = data['name'],
      pattern = data['pattern'],
      view = data['view'],
      guide = data['guide'];

  bool get measurable => exercises.contains(id);
  String get level => measurable ? 'Experimental' : 'Guía';
}

Map<String, Exercise>? _loaded;

Future<Map<String, Exercise>> loadCatalog() async {
  if (_loaded case final cached?) return cached;
  final data = loadYaml(await rootBundle.loadString('assets/catalog.yaml'));
  if (data['version'] != 1) throw const FormatException('Catalog version');
  final catalog = <String, Exercise>{};
  for (final group in (data['groups'] as YamlMap).entries) {
    for (final entry in (group.value as YamlMap).entries) {
      if (catalog.containsKey(entry.key)) {
        throw const FormatException('Duplicate exercise');
      }
      catalog[entry.key] = Exercise(entry.key, group.key, entry.value);
    }
  }
  return _loaded = Map.unmodifiable(catalog);
}
