import 'package:sqflite/sqflite.dart';

import 'history.dart';

class LocalHistory extends History {
  late final Future<Database> _db = openDatabase(
    'zagreus.db',
    version: 2,
    onUpgrade: (db, oldVersion, newVersion) async {
      await db.execute('ALTER TABLE sets RENAME TO legacy');
      await db.execute(_schema);
      await db.execute(
        'INSERT INTO sets SELECT lower(hex(randomblob(16))),date,exercise,reps,score FROM legacy',
      );
      await db.execute('DROP TABLE legacy');
    },
    onCreate: (db, version) async {
      await db.execute(_schema);
      await db.execute(
        'CREATE TABLE preferences(key TEXT PRIMARY KEY,value INTEGER NOT NULL)',
      );
    },
  );
  static const _schema =
      'CREATE TABLE sets(id TEXT PRIMARY KEY,date TEXT NOT NULL,exercise TEXT NOT NULL,reps INTEGER NOT NULL,score REAL)';
  @override
  Future<void> importAll(List<Entry> rows) async {
    await (await _db).transaction((tx) async {
      for (final e in rows) {
        await tx.insert('sets', e.toJson());
      }
    });
  }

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
