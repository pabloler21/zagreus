import 'session.dart';

List<Json> observations(Report report) => [
  for (final r in report.reps)
    if (r.error != null)
      {'rep_id': r.number, 'error_id': r.error, 'excess_deg': r.excess},
];

List<Rep> localAdvice(Report report) {
  final flags = report.reps.where((r) => r.error != null).toList();
  flags.sort((a, b) => b.excess!.compareTo(a.excess!));
  return flags;
}

List<Rep> validateAdvice(Report report, Object? response) {
  const invalid = FormatException('Unverified recommendation');
  if (response is! Json || response.length != 1) throw invalid;
  final rows = response['recommendations'];
  if (rows is! List || rows.isEmpty || rows.length > 3) throw invalid;
  final chosen = <Rep>[];
  for (final row in rows) {
    if (row is! Json ||
        row.length != 2 ||
        row['rep_id'] is! int ||
        row['error_id'] is! String) {
      throw invalid;
    }
    final r = report.reps
        .where((r) => r.number == row['rep_id'] && r.error == row['error_id'])
        .firstOrNull;
    if (r == null || chosen.contains(r)) throw invalid;
    chosen.add(r);
  }
  return chosen;
}
