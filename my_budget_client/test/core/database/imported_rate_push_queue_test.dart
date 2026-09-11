// Restoring a backup used to leave the device owing the server the whole
// bundled rate history.
//
// The import writes every rate the file carries through the ordinary insert
// trigger, so each one becomes a queue entry saying "the server has not been
// told about this row". A backup taken before the bundle was trimmed carries
// ~192 000 of them, and the queue drains oldest first: the transactions the
// person entered afterwards sat behind the entire reference table, and the sync
// screen reported six figures of pending changes for data the server fetches
// for itself.
//
// Two halves, because a device can arrive at that state either way: the import
// must stop creating the entries, and a device that already has them must have
// them taken out.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/core/database/app_database.dart'
    hide Transaction;
import 'package:my_budget_client/core/services/android_file_picker_service.dart';
import 'package:my_budget_client/core/services/data_export_service.dart';
import 'package:my_budget_client/core/services/data_import_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

/// Rows a bulk write covers. The reference history is recognised by its shape -
/// one `modified_at` shared by a thousand rows or more - so a fixture has to be
/// that big to look like one.
const _bulkRowCount = 1200;

/// Queued keys naming a rate, however the entries got there.
Future<List<String>> _queuedRateKeys(AppDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT DISTINCT record_key FROM sync_push_queue "
        "WHERE changed_table_name = 'exchange_rates'",
      )
      .get();
  return rows.map((r) => r.read<String>('record_key')).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('restoring a backup', () {
    late AppDatabase db;
    late DataExportService exporter;
    late DataImportService importer;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      exporter = DataExportService(db);
      importer = DataImportService(db, AndroidFilePickerService());
      await db.delete(db.exchangeRates).go();
      await db.customStatement('DELETE FROM sync_push_queue');
    });

    tearDown(() async {
      await db.close();
    });

    /// A backup carrying a published history: one day per row, all written at
    /// once, which is what the restore hands back.
    Future<String> backupWithBulkRates() async {
      await db.batch((batch) {
        batch.insertAll(db.exchangeRates, [
          for (var i = 0; i < _bulkRowCount; i++)
            ExchangeRatesCompanion.insert(
              fromCurrencyCode: 'EUR',
              toCurrencyCode: 'CHF',
              rate: 0.95,
              preset: 1,
              date: DateTime.utc(2024, 4, 1).add(Duration(days: i)),
              modifiedAt: const Value(1760000000),
            ),
        ]);
      });

      final doc =
          jsonDecode(await exporter.buildJsonBackup()) as Map<String, dynamic>;
      // A current backup carries only the pairs the device prices something
      // in; the file this is about is an old one, written when the export
      // carried the whole published history.
      doc['exchange_rates'] = [
        for (final rate in await db.select(db.exchangeRates).get())
          rate.toJson(),
      ];
      return jsonEncode(doc);
    }

    test('does not queue the rate history it carries', () async {
      final backup = await backupWithBulkRates();
      await db.customStatement('DELETE FROM sync_push_queue');

      await importer.importContent(backup, isCsv: false);

      expect(await _queuedRateKeys(db), isEmpty);
    });

    test('keeps the rates themselves', () async {
      // Only the note is dropped. The rows are the reason the backup exists.
      final backup = await backupWithBulkRates();

      await importer.importContent(backup, isCsv: false);

      final rates = await db.select(db.exchangeRates).get();
      expect(rates, hasLength(_bulkRowCount));
    });
  });

  group('a device that already carries the backlog', () {
    late Directory tempDir;
    late File file;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('mybudget_rate_queue_test');
      file = File('${tempDir.path}/v26.sqlite');
    });

    tearDown(() {
      // Windows keeps a handle on a database file a failed test left open; the
      // fixture is a temp directory either way and losing it is not a failure.
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } on FileSystemException {
        // Nothing to do about it here.
      }
    });

    /// Builds a device holding the imported history, then winds `user_version`
    /// back so the next open runs the step under test against real data.
    Future<void> buildFixture() async {
      final db = AppDatabase.forTesting(NativeDatabase(file));
      await db.customSelect('SELECT 1').get();
      await db.delete(db.exchangeRates).go();
      await db.customStatement('DELETE FROM sync_push_queue');
      await db.close();

      final raw = sqlite3.sqlite3.open(file.path);
      // Written one row at a time through the real triggers, which is what
      // queued them on the device this comes from.
      final bulk = raw.prepare(
        'INSERT INTO exchange_rates (from_currency_code, to_currency_code, '
        'rate, preset, date, modified_at) VALUES (?, ?, ?, 1, ?, 1760000000)',
      );
      for (var i = 0; i < _bulkRowCount; i++) {
        bulk.execute(['EUR', 'CHF', 0.95, 1711929600000 + i * 86400000]);
      }
      bulk.dispose();
      // One rate a person typed: its own stamp, shared with nothing.
      raw.execute(
        'INSERT INTO exchange_rates (from_currency_code, to_currency_code, '
        'rate, preset, date, modified_at) '
        "VALUES ('EUR', 'XAU', 0.0004, 1, 1711929600000, 1750000000)",
      );
      raw.execute('PRAGMA user_version = 26;');
      raw.dispose();
    }

    test('drops the imported history and keeps what was typed', () async {
      await buildFixture();

      final db = AppDatabase.forTesting(NativeDatabase(file));
      final queued = await _queuedRateKeys(db);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), db.schemaVersion);
      await db.close();

      expect(queued.where((k) => k.contains('CHF')), isEmpty);
      expect(queued.where((k) => k.contains('XAU')), hasLength(1));
    });

    test('leaves the rate rows alone', () async {
      // A queue entry is bookkeeping. Dropping it says nothing about the row it
      // names, which the device still needs to convert money.
      await buildFixture();

      final db = AppDatabase.forTesting(NativeDatabase(file));
      final rates = await db.select(db.exchangeRates).get();
      await db.close();

      expect(rates, hasLength(_bulkRowCount + 1));
    });
  });
}
