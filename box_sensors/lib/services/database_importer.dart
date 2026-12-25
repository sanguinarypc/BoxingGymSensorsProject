import 'dart:io';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// Call these methods before you ever use DatabaseHelper.database.
class DatabaseImporter {
  DatabaseImporter._();
  static final instance = DatabaseImporter._();

  /// Tables every Box Sensors database has.
  static const _requiredTables = {
    'matches',
    'events',
    'rounds',
    'messages',
    'settings',
  };

  /// Overwrites your app’s on-device DB with the one at [sourceFile].
  ///
  /// The file is checked first: if it is not a Box Sensors database, a
  /// [FormatException] is thrown and the current DB is left untouched.
  Future<void> importFromFile(File sourceFile) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final dbPath = join(docsDir.path, 'messages.db');

    // Check the new file BEFORE touching the current DB.
    await _checkIsAppDatabase(sourceFile.path);

    // Keep a copy of the current DB, to put it back if the copy fails.
    final backupPath = '$dbPath.bak';
    final hasCurrentDb = await databaseExists(dbPath);
    if (hasCurrentDb) {
      await File(dbPath).copy(backupPath);
    }

    try {
      // Close and delete any existing DB so the copy is clean
      if (hasCurrentDb) {
        await deleteDatabase(dbPath);
      }

      // Copy it in place
      await sourceFile.copy(dbPath);
    } catch (_) {
      if (hasCurrentDb) {
        await File(backupPath).copy(dbPath);
      }
      rethrow;
    }

    if (hasCurrentDb) {
      await File(backupPath).delete();
    }
  }

  /// Throws a [FormatException] if [path] is not a Box Sensors database.
  Future<void> _checkIsAppDatabase(String path) async {
    Database? db;
    try {
      db = await openReadOnlyDatabase(path, singleInstance: false);
      final version =
          Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')) ?? 0;
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tables = rows.map((row) => row['name']).toSet();
      if (version < 1 || !tables.containsAll(_requiredTables)) {
        throw const FormatException(
          'The selected file is not a Box Sensors database.',
        );
      }
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('The selected file is not a valid database.');
    } finally {
      await db?.close();
    }
  }

  /// Overwrites your app’s on-device DB with an asset packaged in your APK/AAB.
  /// Example: if your asset is at assets/prebuilt/messages.db, call:
  /// await DatabaseImporter.instance.importFromAsset('assets/prebuilt/messages.db');
  Future<void> importFromAsset(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List();

    final docsDir = await getApplicationDocumentsDirectory();
    final dbPath = join(docsDir.path, 'messages.db');

    if (await databaseExists(dbPath)) {
      await deleteDatabase(dbPath);
    }

    final file = File(dbPath);
    await file.writeAsBytes(bytes, flush: true);
  }
  
}
