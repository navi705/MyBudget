import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_budget_client/core/database/app_database.dart';
import 'package:my_budget_client/core/services/server_sync_service.dart';
import 'package:my_budget_client/data/repositories/local_db/local_settings_repository.dart';
import 'package:my_budget_client/domain/entities/settings.dart' as domain;
import 'package:shared_preferences/shared_preferences.dart';

/// Getting out of the hole in [server_sync_resend_everything_test] without a
/// person pressing anything.
///
/// A wiped server is invisible to the incremental protocol: the device owes
/// nothing, so it sends nothing, and its cursor sits above every sequence
/// number the empty database will hand out for a long while. `resendEverything`
/// fixes it, but only once somebody notices and taps the button.
///
/// So the server names the data it holds. The id is reissued whenever every
/// synced table is empty, and a device that sees the name change knows its
/// upload was thrown away and offers it again by itself. Nothing else about the
/// protocol changes: an id it has never seen is simply learned, and an id that
/// matches means the copy it was counting on is still there.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LocalSettingsRepository settingsRepository;
  late ServerSyncService service;

  /// What the server calls its data right now. Changing it is a wipe.
  late String? datasetId;

  /// One decoded JSON body per push request, in order.
  late List<Map<String, dynamic>> pushBodies;

  /// Every `last_sync` a pull asked for, in order.
  late List<String> pullCursors;

  Map<String, dynamic> emptyPage() => {
    'changes': <String, dynamic>{},
    'server_timestamp': 1,
    'has_more': false,
    if (datasetId != null) 'dataset_id': datasetId,
  };

  /// Every row of [table] across every push body so far.
  List<Map<String, dynamic>> pushed(String table) => pushBodies
      .expand((b) => (b[table] as List? ?? const []))
      .cast<Map<String, dynamic>>()
      .toList();

  Future<void> setSetting(String key, String value) =>
      settingsRepository.setSetting(
        domain.Settings(key: key, value: value, device: 'test-device'),
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    // Drift connects lazily, and the push-queue triggers are created after the
    // reference data is seeded. Force the open here so the queue starts out
    // holding only what the seeding meant to queue.
    await db.select(db.styles).get();
    settingsRepository = LocalSettingsRepository(db);
    pushBodies = [];
    pullCursors = [];
    datasetId = 'dataset-a';

    await setSetting('server_sync_enabled', 'true');
    await setSetting('server_sync_url', 'http://localhost:58080');

    service = ServerSyncService(
      database: db,
      settingsRepository: settingsRepository,
      httpClient: MockClient((request) async {
        if (request.method == 'POST') {
          pushBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response('{"status":"ok"}', 200);
        }
        pullCursors.add(request.url.queryParameters['last_sync'] ?? '');
        return http.Response(jsonEncode(emptyPage()), 200);
      }),
    );
  });

  tearDown(() async => db.close());

  Future<void> insertStyleRaw(String id) {
    return db.customStatement(
      'INSERT INTO styles (id, name, color_hex, icon_name, icon_type, '
      'modified_at, is_deleted) '
      "VALUES ('$id', 'Style $id', '#123456', 'star', 0, 1, 0)",
    );
  }

  /// A device that has told the server everything it has, and knows what the
  /// server called that data. The state every one of these tests starts from.
  Future<void> syncedAndUpToDate() async {
    await insertStyleRaw('s1');
    await service.sync();
    expect(await service.getPendingChangesCount(), 0);
    pushBodies = [];
    pullCursors = [];
  }

  test('the id the server reports is remembered', () async {
    await syncedAndUpToDate();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(serverDatasetIdKey), 'dataset-a');
  });

  test('the same id twice is not an event', () async {
    await syncedAndUpToDate();

    await service.sync();

    expect(pushed('styles'), isEmpty);
  });

  test('a new id re-uploads what the server was already told', () async {
    await syncedAndUpToDate();

    datasetId = 'dataset-b';
    await service.sync();

    expect(
      pushed('styles').map((r) => r['id']),
      contains('s1'),
      reason: 'the server threw the row away; the device offers it again',
    );
  });

  test('a new id also takes the pull cursor back to the start', () async {
    // Both halves or neither: a device that re-uploads but keeps a cursor of
    // 900 is still deaf to the first 900 changes the new database makes.
    final prefs = await SharedPreferences.getInstance();
    await syncedAndUpToDate();
    await prefs.setInt(serverPullCursorKey, 900);

    datasetId = 'dataset-b';
    await service.sync();

    expect(pullCursors.last, '0');
    expect(prefs.getInt(serverPullCursorKey), 0);
  });

  test('the wipe is noticed once, not on every sync after it', () async {
    await syncedAndUpToDate();
    datasetId = 'dataset-b';
    await service.sync();
    pushBodies = [];

    await service.sync();

    expect(pushed('styles'), isEmpty);
  });

  test('a server too old to name its data is left alone', () async {
    // The field arrives with a server deploy, and phones update on their own
    // schedule. A device talking to a server without it keeps the behaviour it
    // had: incremental sync, and the button for the rest.
    datasetId = null;
    await syncedAndUpToDate();

    await service.sync();

    expect(pushed('styles'), isEmpty);
  });

  test('a different server is a stranger, not a wipe', () async {
    // The id means something only to the server that issued it, so moving to
    // another address forgets it rather than comparing across the two.
    await syncedAndUpToDate();

    await setSetting('server_sync_url', 'http://localhost:58081');
    datasetId = 'dataset-elsewhere';
    await service.sync();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(serverDatasetIdKey), 'dataset-elsewhere');
  });
}
