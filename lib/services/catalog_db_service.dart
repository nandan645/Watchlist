import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class CatalogDbService {
  static final CatalogDbService _instance = CatalogDbService._internal();
  factory CatalogDbService() => _instance;
  CatalogDbService._internal();

  static const String _legacyCatalogKey = 'tmdb_offline_catalog_cache';

  Database? _db;
  Future<Database>? _openingFuture;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _openingFuture ??= _initDb();
    try {
      _db = await _openingFuture!;
      return _db!;
    } finally {
      _openingFuture = null;
    }
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final fullPath = p.join(dbPath, 'tmdb_catalog.db');

    final db = await openDatabase(
      fullPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE titles (
            key TEXT PRIMARY KEY,
            tmdb_id TEXT NOT NULL,
            media_type TEXT NOT NULL,
            title TEXT NOT NULL,
            title_lower TEXT NOT NULL,
            year TEXT NOT NULL,
            poster TEXT NOT NULL,
            popularity REAL NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('CREATE INDEX idx_titles_lower ON titles(title_lower)');
        await db.execute('CREATE INDEX idx_titles_pop ON titles(popularity DESC)');
      },
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA journal_mode = WAL');
        await db.rawQuery('PRAGMA synchronous = NORMAL');
      },
    );

    await _migrateLegacyPrefsIfNeeded(db);
    return db;
  }

  Future<void> _migrateLegacyPrefsIfNeeded(Database db) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_legacyCatalogKey);
      if (jsonStr == null || jsonStr.isEmpty) return;

      final List<dynamic> decoded = jsonDecode(jsonStr);
      final items = decoded.map((e) => Map<String, dynamic>.from(e)).toList();
      if (items.isNotEmpty) {
        await _upsertWithDb(db, items);
      }
      await prefs.remove(_legacyCatalogKey);
    } catch (_) {}
  }

  Future<void> upsertItems(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) return;
    final db = await database;
    await _upsertWithDb(db, items);
  }

  Future<void> _upsertWithDb(Database db, List<Map<String, dynamic>> items) async {
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final item in items) {
        final mediaType = item['media_type']?.toString() ?? '';
        final tmdbId = item['tmdb_id']?.toString() ?? '';
        final title = item['title']?.toString() ?? '';
        if (mediaType.isEmpty || tmdbId.isEmpty || title.isEmpty) continue;

        final popRaw = item['popularity'];
        final popularity = popRaw is num ? popRaw.toDouble() : 0.0;

        batch.insert(
          'titles',
          {
            'key': '${mediaType}_$tmdbId',
            'tmdb_id': tmdbId,
            'media_type': mediaType,
            'title': title,
            'title_lower': title.toLowerCase(),
            'year': item['year']?.toString() ?? '',
            'poster': item['poster']?.toString() ?? '',
            'popularity': popularity,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<int> getCount() async {
    final db = await database;
    final result = await db.rawQuery('SELECT COUNT(*) FROM titles');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  String _escapeLike(String input) {
    return input
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
  }

  Future<List<Map<String, dynamic>>> search(String query, {int limit = 20}) async {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return [];

    final db = await database;
    final escaped = _escapeLike(clean);
    final containsPattern = '%$escaped%';
    final prefixPattern = '$escaped%';

    final rows = await db.rawQuery(
      '''
      SELECT title, year, poster, media_type, tmdb_id
      FROM titles
      WHERE title_lower LIKE ? ESCAPE '\\'
      ORDER BY
        CASE WHEN title_lower LIKE ? ESCAPE '\\' THEN 0 ELSE 1 END,
        popularity DESC
      LIMIT ?
      ''',
      [containsPattern, prefixPattern, limit],
    );

    return rows
        .map((row) => {
              'title': row['title']?.toString() ?? '',
              'year': row['year']?.toString() ?? '',
              'poster': row['poster']?.toString() ?? '',
              'media_type': row['media_type']?.toString() ?? '',
              'tmdb_id': row['tmdb_id']?.toString() ?? '',
            })
        .toList();
  }
}
