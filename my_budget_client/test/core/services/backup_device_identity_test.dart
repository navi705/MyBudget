// A backup carries the budget, not the device that made it.
//
// The settings table is keyed by `key` alone, so `local_device_id` in a backup
// file overwrites the restoring device's own id and leaves two installs
// answering to one identity. That is not cosmetic. The sync server skips the
// doorbell for the device id that pushed, so it skips the twin with it: the
// other device is never told anything changed and falls back to the five-minute
// timer or a Sync press by hand - which is exactly the symptom this pins. The
// last-write-wins tie-break compares device ids too, and two equal ids cannot
// break a tie. `server_sync_token` is a secret that must not be written into a
// file the user mails to themselves, and `server_sync_url` / `sync_folder_path`
// describe where THIS machine syncs, not where the next one should.
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/core/database/app_database.dart'
    hide Transaction;
import 'package:my_budget_client/core/services/android_file_picker_service.dart';
import 'package:my_budget_client/core/services/data_export_service.dart';
import 'package:my_budget_client/core/services/data_import_service.dart';
import 'package:my_budget_client/core/sync/device_local_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late DataExportService exporter;
  late DataImportService importer;

  /// What the exporting device holds.
  const exportingDevice = 'device-that-made-the-backup';

  /// What the restoring device holds, and must still hold afterwards.
  const restoringDevice = 'device-doing-the-restore';

  Future<void> putSetting(String key, String value) => db
      .into(db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: key, value: value),
      );

  Future<String?> settingValue(String key) async {
    final rows = await (db.select(
      db.settings,
    )..where((s) => s.key.equals(key))).get();
    return rows.isEmpty ? null : rows.first.value;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    exporter = DataExportService(db);
    importer = DataImportService(db, AndroidFilePickerService());
    // Forces the seed so the restore has the reference rows it expects.
    await db.select(db.styles).get();
  });

  tearDown(() async {
    await db.close();
  });

  group('the backup file', () {
    test('leaves out every setting that describes this device', () async {
      for (final key in kDeviceLocalSettingKeys) {
        await putSetting(key, 'value-of-$key');
      }
      await putSetting('main_currency_code', 'EUR');

      final backup =
          jsonDecode(await exporter.buildJsonBackup()) as Map<String, dynamic>;
      final keys = (backup['settings'] as List)
          .map((row) => (row as Map<String, dynamic>)['key'] as String)
          .toSet();

      expect(keys.intersection(kDeviceLocalSettingKeys), isEmpty);
      // The settings that are about the budget still travel.
      expect(keys, contains('main_currency_code'));
    });

    test('does not carry the sync token off the device', () async {
      await putSetting('server_sync_token', 'super-secret-token');

      final backup = await exporter.buildJsonBackup();

      expect(backup, isNot(contains('super-secret-token')));
    });
  });

  group('restoring a backup', () {
    /// A file as an older build wrote it: the device-local rows are in there,
    /// because the export only started leaving them out now.
    String legacyBackup() => jsonEncode({
      'version': 2,
      'timestamp': DateTime(2025, 1, 1).toIso8601String(),
      'settings': [
        for (final key in kDeviceLocalSettingKeys)
          {'key': key, 'value': 'from-the-other-device', 'modifiedAt': 1},
        {'key': 'main_currency_code', 'value': 'RSD', 'modifiedAt': 1},
      ],
    });

    test('keeps this device its own identity', () async {
      await putSetting('local_device_id', restoringDevice);

      await importer.importContent(legacyBackup(), isCsv: false);

      expect(await settingValue('local_device_id'), restoringDevice);
    });

    test('keeps this device its own server credentials', () async {
      await putSetting('server_sync_url', 'https://mine.example');
      await putSetting('server_sync_token', 'mine');
      await putSetting('sync_folder_path', '/mine');

      await importer.importContent(legacyBackup(), isCsv: false);

      expect(await settingValue('server_sync_url'), 'https://mine.example');
      expect(await settingValue('server_sync_token'), 'mine');
      expect(await settingValue('sync_folder_path'), '/mine');
    });

    test('still replaces the settings that are about the budget', () async {
      await putSetting('main_currency_code', 'EUR');

      await importer.importContent(legacyBackup(), isCsv: false);

      expect(await settingValue('main_currency_code'), 'RSD');
    });

    test('attributes a restored row to the device doing the restoring', () async {
      // The other half of keeping our own id: the rows that come in are ours
      // now. `device_id` is the tie-break half of `(modified_at, device_id)`,
      // and while the restore wiped `local_device_id` there was no id to stamp
      // them with, so a whole restored budget arrived unattributed and every
      // same-millisecond conflict over those rows compared '' against '' and
      // was decided by neither side.
      await putSetting('local_device_id', restoringDevice);

      await importer.importContent(
        jsonEncode({
          'version': 2,
          'timestamp': DateTime(2025, 1, 1).toIso8601String(),
          'categories': [
            {
              'id': 'cat-from-the-file',
              'name': 'Groceries',
              'type': 0,
              'modifiedAt': 1,
              'isDeleted': false,
            },
          ],
        }),
        isCsv: false,
      );

      final restored = await (db.select(
        db.categories,
      )..where((c) => c.id.equals('cat-from-the-file'))).getSingle();
      expect(restored.deviceId, restoringDevice);
    });

    test('two installs restored from one file do not share an id', () async {
      // The exporting device's file, restored onto a device that has an id of
      // its own. Sharing one id is what silently switched real-time sync off:
      // the server skips the doorbell for the id that pushed.
      await putSetting('local_device_id', restoringDevice);

      await importer.importContent(
        jsonEncode({
          'version': 2,
          'timestamp': DateTime(2025, 1, 1).toIso8601String(),
          'settings': [
            {
              'key': 'local_device_id',
              'value': exportingDevice,
              'modifiedAt': 1,
            },
          ],
        }),
        isCsv: false,
      );

      expect(await settingValue('local_device_id'), isNot(exportingDevice));
    });
  });
}
