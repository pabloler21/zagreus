import 'package:sqflite/sqflite.dart';

import 'history.dart';

class LocalHistory extends History {
  late final Future<Database> _db = openDatabase(
    'zagreus.db',
    version: 1,
    onCreate: (db, version) async {
      await db.execute(
        'CREATE TABLE sets(date TEXT PRIMARY KEY,exercise TEXT NOT NULL,reps INTEGER NOT NULL,score REAL)',
      );
      await db.execute(
        'CREATE TABLE preferences(key TEXT PRIMARY KEY,value INTEGER NOT NULL)',
      );
    },
  );
  Future<bool> accepted() async => (await (await _db).query(
    'preferences',
    where: 'key = ?',
    whereArgs: ['notice_v1'],
  )).isNotEmpty;
  Future<void> accept() async {
    await (await _db).insert('preferences', {
      'key': 'notice_v1',
      'value': 1,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<List<Entry>> all() async => (await (await _db).query(
    'sets',
    orderBy: 'date DESC',
  )).map(Entry.parse).toList();
  @override
  Future<void> clear() async {
    await (await _db).delete('sets');
  }

  @override
  Future<void> save(Entry item) async {
    await (await _db).insert('sets', item.toJson());
  }
}
