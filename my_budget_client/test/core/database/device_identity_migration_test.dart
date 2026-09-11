// The v28 -> v29 step: this install takes a device id of its own.
//
// Restoring a backup used to hand the restoring device the exporting device's
// `local_device_id`, and two installs answering to one id is what switched
// real-time sync off without any error to show for it: the server broadcasts
// `sync_available` to every connected device EXCEPT the one whose id pushed,
// so the twin was skipped along with the pusher and neither ever heard that
// the other had changed anything. [AppDatabase.regenerateDeviceIdentity]
// carries the rest of the reasoning.
//
// Driven through a real `onUpgrade` rather than by calling the function alone,
// for the reason the dedupe tests next door give: a bug in the `from < 29`
// guard skips the step entirely and no test of the function by itself notices.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/core/database/app_database.dart'
    hide Transaction;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late File file;

  /// The id both twins were left holding.
  const sharedId = '1eb062f5-b995-473c-a5ec-45d5b4f4373e';

  /// Builds a device at the current schema, then winds `user_version` back to
  /// 28 so the next open runs only the step under test.
  Future<void> buildFixture(void Function(sqlite3.Database raw) seed) async {
    final db = AppDatabase.forTesting(NativeDatabase(file));
    await db.customSelect('SELECT 1').get();
    await db.close();

    final raw = sqlite3.sqlite3.open(file.path);
    seed(raw);
    raw.execute('PRAGMA user_version = 28;');
    raw.dispose();
  }

  void putSetting(sqlite3.Database raw, String key, String value) {
    raw.execute(
      'INSERT INTO settings (key, value, modified_at) VALUES (?, ?, 1) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      [key, value],
    );
  }

  Future<AppDatabase> openUpgraded() async {
    final db = AppDatabase.forTesting(NativeDatabase(file));
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data['user_version'], db.schemaVersion);
    return db;
  }

  Future<String?> settingValue(AppDatabase db, String key) async {
    final rows = await db
        .customSelect("SELECT value FROM settings WHERE key = '$key'")
        .get();
    return rows.isEmpty ? null : rows.first.read<String>('value');
  }

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('mybudget_device_id_test');
    file = File('${tempDir.path}/v28.sqlite');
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

  test('the upgrade replaces the id the backup handed this device', () async {
    await buildFixture((raw) => putSetting(raw, 'local_device_id', sharedId));

    final db = await openUpgraded();
    addTearDown(db.close);

    final id = await settingValue(db, 'local_device_id');
    expect(id, isNotNull);
    expect(id, isNot(sharedId));
    // A v4 UUID, not an empty string or a placeholder: the id is compared
    // against other devices' ids and has to be unguessable, not merely absent.
    expect(
      id,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
          r'[0-9a-f]{12}$',
        ),
      ),
    );
  });

  test('two devices that shared an id no longer share one', () async {
    // The pair as the user's phone and desktop stood: one backup restored onto
    // the other, so both carry the same id and neither can tell which of them
    // is the copy.
    final ids = <String>[];
    for (var i = 0; i < 2; i++) {
      file = File('${tempDir.path}/twin$i.sqlite');
      await buildFixture((raw) => putSetting(raw, 'local_device_id', sharedId));

      final db = await openUpgraded();
      ids.add((await settingValue(db, 'local_device_id'))!);
      await db.close();
    }

    expect(ids[0], isNot(ids[1]));
    expect(ids, everyElement(isNot(sharedId)));
  });

  test('leaves every other setting alone', () async {
    await buildFixture((raw) {
      putSetting(raw, 'local_device_id', sharedId);
      putSetting(raw, 'main_currency_code', 'RSD');
      putSetting(raw, 'server_sync_url', 'https://mine.example');
    });

    final db = await openUpgraded();
    addTearDown(db.close);

    // The address and token of the server this device syncs with are what make
    // the new id reach anyone; a step that cleared them would trade one silent
    // failure for another.
    expect(await settingValue(db, 'main_currency_code'), 'RSD');
    expect(await settingValue(db, 'server_sync_url'), 'https://mine.example');
  });

  test('gives an install with no id at all a usable one', () async {
    // `local_device_id` is seeded at creation, so this is the shape a database
    // takes only after a restore written by a build old enough to have deleted
    // the row without putting one back.
    await buildFixture(
      (raw) => raw.execute("DELETE FROM settings WHERE key = 'local_device_id'"),
    );

    final db = await openUpgraded();
    addTearDown(db.close);

    expect(await settingValue(db, 'local_device_id'), isNotEmpty);
  });

  test('does not queue the new id to be pushed anywhere', () async {
    // `local_device_id` is the one value that must differ between devices, so
    // an entry offering it to the server is the exact opposite of the point.
    // The push refuses device-local keys anyway; what this pins is that the
    // entry is not left sitting in the queue to be re-skipped forever.
    await buildFixture((raw) => putSetting(raw, 'local_device_id', sharedId));

    final db = await openUpgraded();
    addTearDown(db.close);

    final queued = await db
        .customSelect(
          "SELECT COUNT(*) AS n FROM sync_push_queue "
          "WHERE changed_table_name = 'settings' "
          "AND record_key = 'local_device_id'",
        )
        .getSingle();
    expect(queued.read<int>('n'), 0);
  });

  test('does not restamp the rows that are already attributed', () async {
    // `device_id` on a row says who authored it, and that did not change when
    // this device renamed itself. Rewriting them would hand every row on the
    // device the same fresh id and destroy the one thing the column is for.
    await buildFixture((raw) {
      putSetting(raw, 'local_device_id', sharedId);
      raw.execute("UPDATE categories SET device_id = 'some-other-device'");
    });

    final db = await openUpgraded();
    addTearDown(db.close);

    final rows = await db
        .customSelect(
          "SELECT COUNT(*) AS n FROM categories WHERE device_id = 'some-other-device'",
        )
        .getSingle();
    expect(rows.read<int>('n'), greaterThan(0));
  });
}
