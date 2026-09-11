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

/// What a pulled page has to tell drift about itself.
///
/// The apply path writes through `customInsert`, and a custom statement says
/// nothing about which tables it touched unless it is told to. Drift keeps its
/// stream queries alive by table, so a pull that says nothing leaves every one
/// of them serving the rows it read before the pull: the dashboard, the
/// transaction list and the balances all went on showing the old answer, and
/// the data only appeared when something else made the screen re-query - a
/// tab change, a remount, or paging the calendar to another month and back.
///
/// These tests hold a stream open across a sync and check that it emits,
/// which is the only part of the chain the screens depend on and the part
/// nothing else covers: every other sync test reads the tables back with a
/// fresh query, which succeeds whether or not anything was notified.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LocalSettingsRepository settingsRepository;
  late ServerSyncService service;

  /// The pages the mock server hands back, in order; an empty one repeats
  /// after the list runs out, which is what ends the pull loop.
  late List<Map<String, dynamic>> pages;

  Map<String, dynamic> page(
    Map<String, List<Map<String, dynamic>>> changes, {
    int serverTimestamp = 7,
  }) => {
    'changes': changes,
    'server_timestamp': serverTimestamp,
    'has_more': false,
  };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    // Force the open and the seed before any stream is attached, so the
    // emissions counted below are the pull's and not onCreate's.
    await db.select(db.styles).get();

    settingsRepository = LocalSettingsRepository(db);
    await settingsRepository.setSetting(
      const domain.Settings(
        key: 'server_sync_enabled',
        value: 'true',
        device: 'test-device',
      ),
    );

    pages = [];
    service = ServerSyncService(
      database: db,
      settingsRepository: settingsRepository,
      httpClient: MockClient((request) async {
        if (request.method == 'POST') {
          return http.Response('{"status":"ok"}', 200);
        }
        final body = pages.isEmpty
            ? page(const {}, serverTimestamp: 0)
            : pages.removeAt(0);
        if (pages.isEmpty) pages.add(page(const {}, serverTimestamp: 0));
        return http.Response(jsonEncode(body), 200);
      }),
    );
  });

  tearDown(() async {
    await db.close();
  });

  /// One transaction as the server sends it.
  Map<String, dynamic> remoteTransaction({
    String id = 'tx-from-the-phone',
    double amount = 42,
  }) => {
    'id': id,
    'description': 'coffee',
    'amount': amount,
    'amountMinor': (amount * 100).round(),
    'date': DateTime.utc(2025, 9, 10).toIso8601String(),
    'accountId': 'acc-card',
    'categoryId': 'cat-food',
    'currencyCode': 'EUR',
    'modifiedAt': 9000,
    'deviceId': 'phone',
    'isDeleted': false,
  };

  test('a pulled transaction reaches a stream that is already open', () async {
    final seen = <List<Transaction>>[];
    final subscription = db.transactionsDao
        .watchTransactionsFrom(DateTime.utc(2025, 9, 1))
        .listen(seen.add);
    addTearDown(subscription.cancel);

    // The first emission is the query's own answer on subscribe: no rows.
    await pumpEventQueue();
    expect(seen, hasLength(1));
    expect(seen.single, isEmpty);

    pages = [
      page({
        'transactions': [remoteTransaction()],
      }),
    ];
    await service.sync();
    await pumpEventQueue();

    expect(
      seen.length,
      greaterThan(1),
      reason: 'the pull wrote a row the open stream never heard about',
    );
    expect(seen.last.map((t) => t.id), contains('tx-from-the-phone'));
  });

  test('a pulled account reaches a stream that is already open', () async {
    final seen = <List<DbAccount>>[];
    final subscription = db.accountsDao.watchAllAccounts().listen(seen.add);
    addTearDown(subscription.cancel);

    await pumpEventQueue();
    final before = seen.length;

    pages = [
      page({
        'accounts': [
          {
            'id': 'acc-card',
            'name': 'Card',
            'balance': 213000.0,
            'balanceMinor': 21300000,
            'currencyCode': 'RSD',
            'accountTypeId': 'account_type_checking',
            'creationDate': DateTime.utc(2024, 1, 1).toIso8601String(),
            'modifiedAt': 9000,
            'deviceId': 'phone',
            'isDeleted': false,
          },
        ],
      }),
    ];
    await service.sync();
    await pumpEventQueue();

    expect(seen.length, greaterThan(before));
    expect(seen.last.map((a) => a.id), contains('acc-card'));
  });

  // The rates arrive by the same path and feed the same screens - every
  // amount on the dashboard is priced through them - so a rate written
  // without a word to drift is the same bug wearing another table's name.
  test('a pulled exchange rate fires the rate change signal', () async {
    final fired = <void>[];
    final subscription = db.exchangeRatesDao.watchExchangeRateChanges().listen(fired.add);
    addTearDown(subscription.cancel);

    await pumpEventQueue();
    expect(fired, isEmpty);

    pages = [
      page({
        'exchange_rates': [
          {
            'fromCurrencyCode': 'EUR',
            'toCurrencyCode': 'RSD',
            'rate': 117.2,
            'preset': 1,
            'date': DateTime.utc(2025, 9, 10).toIso8601String(),
            'modifiedAt': 9000,
            'deviceId': 'phone',
          },
        ],
      }),
    ];
    await service.sync();
    await pumpEventQueue();

    expect(fired, isNotEmpty);
  });
}
