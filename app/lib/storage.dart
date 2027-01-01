import 'package:sqflite/sqflite.dart';

import 'workout.dart';

class LocalHistory extends History {
  late final Future<Database> _db = openDatabase(
    'zagreus.db',
    version: 5,
    onUpgrade: (db, oldVersion, newVersion) => _run(db, migration(oldVersion)),
    onCreate: (db, version) => _run(db, migration(0)),
  );
  static const _schema =
      'CREATE TABLE sets(id TEXT PRIMARY KEY,date TEXT NOT NULL,exercise TEXT NOT NULL,reps INTEGER NOT NULL,score REAL)';

  /// Statements that take a database at version [from] (0 is new) to the latest.
  static List<String> migration(int from) => [
    if (from == 0) ...[
      _schema,
      'CREATE TABLE preferences(key TEXT PRIMARY KEY,value INTEGER NOT NULL)',
    ],
    if (from == 1) ...[
      'ALTER TABLE sets RENAME TO legacy',
      _schema,
      'INSERT INTO sets SELECT lower(hex(randomblob(16))),date,exercise,reps,score FROM legacy',
      'DROP TABLE legacy',
    ],
    if (from < 3) ...[
      'ALTER TABLE sets ADD COLUMN manual INTEGER NOT NULL DEFAULT 0',
      'ALTER TABLE sets ADD COLUMN load_kg REAL',
      'ALTER TABLE sets ADD COLUMN per_side INTEGER',
      'ALTER TABLE sets ADD COLUMN times TEXT',
      'CREATE TABLE profile(id INTEGER PRIMARY KEY CHECK(id=1),height_cm REAL,weight_kg REAL,weighed_at TEXT,age INTEGER,sex TEXT)',
    ],
    if (from < 4) 'ALTER TABLE sets ADD COLUMN coaching TEXT',
    if (from < 5) ...[
      'ALTER TABLE sets ADD COLUMN strength_kg REAL',
      'ALTER TABLE sets ADD COLUMN reference_kg REAL',
    ],
  ];

  static Future<void> _run(Database db, List<String> statements) async {
    for (final statement in statements) {
      await db.execute(statement);
    }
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
        'strength_kg': null,
        'reference_kg': null,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (count != 1) throw StateError('Missing set');
  }

  @override
  Future<void> setMark(Entry read, RankMark mark) async {
    await (await _db).update(
      'sets',
      {'strength_kg': mark.strengthKg, 'reference_kg': mark.referenceKg},
      where: 'id = ? AND strength_kg IS NULL AND load_kg = ? AND per_side = 0',
      whereArgs: [read.id, read.load!.kg],
    );
  }

  Future<int?> _preference(String key) async =>
      (await (await _db).query(
            'preferences',
            where: 'key = ?',
            whereArgs: [key],
          )).firstOrNull?['value']
          as int?;

  Future<void> _setPreference(String key, int? value) async {
    final db = await _db;
    if (value == null) {
      await db.delete('preferences', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.insert('preferences', {
        'key': key,
        'value': value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<bool> accepted() async => await _preference('notice_v1') != null;
  Future<void> accept() => _setPreference('notice_v1', 1);

  // Stored values: they must not follow the enum order.
  static const _goals = {Goal.strength: 1, Goal.muscle: 2, Goal.technique: 3};

  @override
  Future<Goal?> goal() async {
    final value = await _preference('goal');
    return _goals.keys.where((g) => _goals[g] == value).firstOrNull;
  }

  @override
  Future<void> setGoal(Goal? goal) => _setPreference('goal', _goals[goal]);
  @override
  Future<bool> shareHistory() async => await _preference('share_history') == 1;
  @override
  Future<void> setShareHistory(bool value) =>
      _setPreference('share_history', value ? 1 : 0);
  @override
  Future<bool> coachAccepted() async =>
      await _preference('coach_notice_v1') != null;
  @override
  Future<void> acceptCoach() => _setPreference('coach_notice_v1', 1);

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
