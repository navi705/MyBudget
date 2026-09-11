import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/core/database/app_database.dart'
    hide Transaction;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

/// The v27 -> v28 step: six SMS-imported transfers written at the figure the
/// bank's message named times the EUR-RSD rate of that day are removed, and the
/// account gives back what they added to it.
///
/// [AppDatabase.removeMistypedForeignSalaries] is the code under test - its doc
/// comment carries how these six were told apart from the genuine salaries of
/// the same shape, and why they are named by id instead of found by a rule.
/// Driven through a real `onUpgrade`, like the dedupe tests next door, because
/// a bug in the `from < 28` guard would skip the step entirely and no test of
/// the function alone would notice.
///
/// The removal is addressed by id AND amount, which is what makes it safe to
/// ship to every install: the cases below pin both halves of that - the rows it
/// takes, and the rows carrying the same ids that it must not touch.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late File file;

  /// The six rows as the migration names them: id, and the amount the row has
  /// to be carrying for it to be one of them.
  const mistyped = <(String, double)>[
    ('9c24ce20-7aab-4d08-b155-730c944610a0', 632216.547954),
    ('db6750ae-a482-4183-867b-bae25c2643f3', 269254.394515),
    ('1fb877b3-7456-4a4b-ac33-a153da4c4575', 2443569.6339416294),
    ('ade74661-bbb4-4ab5-9d8f-5a459b85e3f2', 1157678.566605),
    ('7689abbd-09f9-4f2b-96c5-5a73f125226f', 1159310.180655),
    ('f78108b4-4eaa-4da8-b67c-edb59a5149f2', 573870.1292099999),
  ];

  /// What the six add up to, and what the account has to give back: 6 235 899.45
  /// RSD, about 53 000 EUR.
  const mistypedTotal = 6235899.452880629;

  /// The same total in minor units, rounded per row the way the balance
  /// statement rounds it, not rounded once at the end.
  const mistypedTotalMinor = 623589945;

  /// Builds a device at the current schema, then winds `user_version` back to
  /// 27 so the next open runs only the step under test.
  Future<void> buildFixture(void Function(sqlite3.Database raw) seed) async {
    final db = AppDatabase.forTesting(NativeDatabase(file));
    await db.customSelect('SELECT 1').get();
    await db.close();

    final raw = sqlite3.sqlite3.open(file.path);
    seed(raw);
    raw.execute('PRAGMA user_version = 27;');
    raw.dispose();
  }

  Future<AppDatabase> openUpgraded() async {
    final db = AppDatabase.forTesting(NativeDatabase(file));
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data['user_version'], db.schemaVersion);
    return db;
  }

  Future<Map<String, dynamic>> accountRow(AppDatabase db, String id) => db
      .customSelect("SELECT * FROM accounts WHERE id = '$id'")
      .getSingle()
      .then((row) => row.data);

  Future<List<String>> liveTransactionIds(AppDatabase db) async {
    final rows = await db
        .customSelect('SELECT id FROM transactions WHERE is_deleted = 0')
        .get();
    return rows.map((r) => r.data['id'] as String).toList()..sort();
  }

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('mybudget_mistyped_test');
    file = File('${tempDir.path}/v27.sqlite');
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

  void seedAccount(
    sqlite3.Database raw, {
    required String id,
    String name = 'Alta_Bank',
    String currencyCode = 'RSD',
    required double balance,
    int? balanceMinor,
  }) {
    raw.execute(
      '''
      INSERT INTO accounts (id, name, balance, balance_minor, currency_code,
                             currency_designation_id, account_type_id,
                             creation_date)
        SELECT ?, ?, ?, ?, ?, (SELECT id FROM currency_designations LIMIT 1),
               (SELECT id FROM account_types LIMIT 1), 0
      ''',
      [id, name, balance, balanceMinor, currencyCode],
    );
  }

  void seedTransaction(
    sqlite3.Database raw, {
    required String id,
    required String accountId,
    String? description,
    String currencyCode = 'RSD',
    required double amount,
    int? amountMinor,
    int date = 1718928000000,
    int modifiedAt = 1000,
  }) {
    raw.execute(
      '''
      INSERT INTO transactions (id, description, amount, amount_minor, date,
                                 account_id, category_id, currency_code,
                                 needs_review, modified_at, is_deleted)
        SELECT ?, ?, ?, ?, ?, ?, (SELECT id FROM categories LIMIT 1), ?, 0, ?, 0
      ''',
      [
        id,
        description ?? id,
        amount,
        amountMinor ?? (amount * 100).round(),
        date,
        accountId,
        currencyCode,
        modifiedAt,
      ],
    );
  }

  /// The account the six were filed against, holding 100 000 RSD once they are
  /// gone.
  void seedAllSix(sqlite3.Database raw) {
    seedAccount(
      raw,
      id: 'acc-card',
      balance: mistypedTotal + 100000,
      balanceMinor: mistypedTotalMinor + 10000000,
    );
    for (final entry in mistyped) {
      seedTransaction(
        raw,
        id: entry.$1,
        accountId: 'acc-card',
        description: 'Alta_Bank priliv',
        amount: entry.$2,
      );
    }
  }

  test('removes all six and hands the account back exactly what they '
      'added', () async {
    await buildFixture((raw) {
      seedAllSix(raw);
      // A genuine salary on the same account, of the same shape: an income the
      // importer read correctly. Nothing about it is different except that its
      // id is not one of the six.
      seedTransaction(
        raw,
        id: 'tx-real-salary',
        accountId: 'acc-card',
        description: 'Alta_Bank priliv',
        amount: 180000.0,
      );
    });

    final db = await openUpgraded();
    addTearDown(db.close);

    expect(await liveTransactionIds(db), ['tx-real-salary']);

    final account = await accountRow(db, 'acc-card');
    expect(account['balance'] as double, closeTo(100000, 1e-6));
    expect(account['balance_minor'], 10000000);
  });

  test('leaves the row alone when the amount is not the one recorded', () async {
    // The same id, corrected by hand to the figure the message actually named.
    // A blind delete by id would throw away the user's own correction.
    await buildFixture((raw) {
      seedAccount(raw, id: 'acc-card', balance: 5400.0, balanceMinor: 540000);
      seedTransaction(
        raw,
        id: mistyped.first.$1,
        accountId: 'acc-card',
        amount: 5400.0,
      );
    });

    final db = await openUpgraded();
    addTearDown(db.close);

    expect(await liveTransactionIds(db), [mistyped.first.$1]);

    final account = await accountRow(db, 'acc-card');
    expect(account['balance'] as double, closeTo(5400, 1e-6));
    expect(account['balance_minor'], 540000);
  });

  test('touches nothing on a database that never had them', () async {
    await buildFixture((raw) {
      seedAccount(raw, id: 'acc-card', balance: 42000.0, balanceMinor: 4200000);
      seedTransaction(
        raw,
        id: 'tx-unrelated',
        accountId: 'acc-card',
        amount: 42000.0,
      );
    });

    final db = await openUpgraded();
    addTearDown(db.close);

    expect(await liveTransactionIds(db), ['tx-unrelated']);

    final account = await accountRow(db, 'acc-card');
    expect(account['balance'] as double, closeTo(42000, 1e-6));
    expect(account['balance_minor'], 4200000);
  });

  test('takes only the ones it finds, whichever survived', () async {
    // Two of the six already deleted by hand before the migration ran. Their
    // amounts are out of the balance already, so taking them again would put
    // the account 900 000 RSD in the wrong direction.
    await buildFixture((raw) {
      final kept = mistyped.skip(2).toList();
      final keptTotal = kept.fold<double>(0, (sum, e) => sum + e.$2);
      final keptMinor = kept.fold<int>(
        0,
        (sum, e) => sum + (e.$2 * 100).round(),
      );

      seedAccount(
        raw,
        id: 'acc-card',
        balance: keptTotal + 100000,
        balanceMinor: keptMinor + 10000000,
      );
      for (final entry in kept) {
        seedTransaction(
          raw,
          id: entry.$1,
          accountId: 'acc-card',
          amount: entry.$2,
        );
      }
    });

    final db = await openUpgraded();
    addTearDown(db.close);

    expect(await liveTransactionIds(db), isEmpty);

    final account = await accountRow(db, 'acc-card');
    expect(account['balance'] as double, closeTo(100000, 1e-6));
    expect(account['balance_minor'], 10000000);
  });

  test('removes nothing the second time it is run', () async {
    await buildFixture(seedAllSix);

    final db = await openUpgraded();
    addTearDown(db.close);

    // The upgrade has already run once. A second pass is what a device gets if
    // the step is ever re-entered, and it must be a no-op rather than a second
    // subtraction from the balance.
    expect(await db.removeMistypedForeignSalaries(), 0);

    final account = await accountRow(db, 'acc-card');
    expect(account['balance'] as double, closeTo(100000, 1e-6));
    expect(account['balance_minor'], 10000000);
  });

  test('logs a delete for every removed row so the other devices lose them '
      'too', () async {
    await buildFixture(seedAllSix);

    final db = await openUpgraded();
    addTearDown(db.close);

    final logged = await db
        .customSelect(
          'SELECT changed_table_name, record_id, action FROM sync_log',
        )
        .get();

    for (final entry in mistyped) {
      expect(
        logged.any(
          (row) =>
              row.data['changed_table_name'] == 'transactions' &&
              row.data['record_id'] == entry.$1 &&
              row.data['action'] == 'delete',
        ),
        isTrue,
        reason: 'no delete logged for ${entry.$1}',
      );
    }

    // Without this the balance correction stays on this device and the next
    // pull writes the old figure back over it.
    expect(
      logged.any(
        (row) =>
            row.data['changed_table_name'] == 'accounts' &&
            row.data['record_id'] == 'acc-card' &&
            row.data['action'] == 'upsert',
      ),
      isTrue,
    );
  });
}
