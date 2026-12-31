import 'package:sqflite/sqflite.dart';

import 'workout.dart';

class LocalHistory extends History {
  late final Future<Database> _db = openDatabase(
    'zagreus.db',
    version: 3,
    onUpgrade: (db, oldVersion, newVersion) async {
      if (oldVersion < 2) {
        await db.execute('ALTER TABLE sets RENAME TO legacy');
        await db.execute(_schema);
        await db.execute(
          'INSERT INTO sets SELECT lower(hex(randomblob(16))),date,exercise,reps,score FROM legacy',
        );
        await db.execute('DROP TABLE legacy');
      }
      await _extend(db);
    },
    onCreate: (db, version) async {
      await db.execute(_schema);
      await _extend(db);
      await db.execute(
        'CREATE TABLE preferences(key TEXT PRIMARY KEY,value INTEGER NOT NULL)',
      );
    },
  );
  static const _schema =
      'CREATE TABLE sets(id TEXT PRIMARY KEY,date TEXT NOT NULL,exercise TEXT NOT NULL,reps INTEGER NOT NULL,score REAL)';
  static Future<void> _extend(Database db) async {
    await db.execute(
      'ALTER TABLE sets ADD COLUMN manual INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute('ALTER TABLE sets ADD COLUMN load_kg REAL');
    await db.execute('ALTER TABLE sets ADD COLUMN per_side INTEGER');
    await db.execute('ALTER TABLE sets ADD COLUMN times TEXT');
    await db.execute(
      'CREATE TABLE profile(id INTEGER PRIMARY KEY CHECK(id=1),height_cm REAL,weight_kg REAL,weighed_at TEXT,age INTEGER,sex TEXT)',
    );
  }

  @override
  Future<Profile> profile() async {
    final row = (await (await _db).query('profile')).firstOrNull;
    return row == null ? const Profile() : Profile.parse(row);
  }

  @override
  Future<void> setProfile(Profile profile) async {
    final db = await _db;
    final row = profile.toRow();
    if (row.values.every((value) => value == null)) {
      await db.delete('profile');
    } else {
      await db.insert('profile', {
        'id': 1,
        ...row,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  @override
  Future<void> setLoad(String id, Load? load) async {
    final count = await (await _db).update(
      'sets',
      {
        'load_kg': load?.kg,
        'per_side': load == null
            ? null
            : load.perSide
            ? 1
            : 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (count != 1) throw StateError('Missing set');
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
  Future<Entry?> find(String id) async {
    final row = (await (await _db).query(
      'sets',
      where: 'id = ?',
      whereArgs: [id],
    )).firstOrNull;
    return row == null ? null : Entry.parse(row);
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
