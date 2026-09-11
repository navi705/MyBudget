// The monthly aggregate the Forecast tab fits its trend through.
//
// It is one grouped scan over the whole transaction table - years of it - and
// the tab reads a ten-year figure off its slope, so an error here does not
// look like an error: it looks like a confident number. These pin the parts
// that could quietly move it - which rows are counted, which month they land
// in, and what a foreign amount is worth.
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/core/database/app_database.dart'
    hide Transaction;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late String eurCode;

  setUpAll(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());

    final currencies = await db.select(db.currencies).get();
    eurCode = currencies.firstWhere((c) => c.code == 'EUR').code;
    final designationId = (await db.select(db.currencyDesignations).get())
        .first
        .id;
    final accountTypeId = (await db.select(db.accountTypes).get()).first.id;

    // A currency of its own, for the same reason category_totals_test.dart
    // invents one: the seed carries a real rate history for every real code,
    // and a test that asserts on a conversion has to own the rate it converts
    // through.
    final languageCode = (await db.select(db.languages).get())
        .first
        .languageCode;
    await db
        .into(db.currencies)
        .insert(
          CurrenciesCompanion.insert(
            name: 'Test Currency Unit',
            code: 'ZZT',
            languageCode: languageCode,
          ),
        );

    for (final id in ['acc1', 'acc2']) {
      await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              id: Value(id),
              name: id,
              balance: 0,
              currencyCode: eurCode,
              currencyDesignationId: designationId,
              accountTypeId: accountTypeId,
              creationDate: Value(DateTime(2024, 1, 1)),
            ),
          );
    }

    await db
        .into(db.categories)
        .insert(
          CategoriesCompanion.insert(
            id: const Value('test_cat'),
            name: 'Test',
          ),
        );

    // 1 EUR = 2 ZZT, dated before every transaction below, so the pivot is
    // visible in the arithmetic rather than cancelling out at 1:1.
    await db
        .into(db.exchangeRates)
        .insert(
          ExchangeRatesCompanion.insert(
            fromCurrencyCode: 'EUR',
            toCurrencyCode: 'ZZT',
            rate: 2.0,
            preset: 0,
            date: DateTime(2025, 1, 1),
          ),
        );

    Future<void> tx({
      required String id,
      required double amount,
      required DateTime date,
      String account = 'acc1',
      String? currency,
      bool isDeleted = false,
    }) {
      return db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              id: Value(id),
              description: id,
              amount: amount,
              date: date,
              accountId: account,
              categoryId: 'test_cat',
              currencyCode: currency ?? eurCode,
              isDeleted: Value(isDeleted),
            ),
          );
    }

    // February: a salary in, two payments out, and a soft-deleted row that
    // must not count towards any of it.
    await tx(id: 'f_in', amount: 2000, date: DateTime(2025, 2, 5, 12));
    await tx(id: 'f_out1', amount: -500, date: DateTime(2025, 2, 10, 12));
    await tx(id: 'f_out2', amount: -300, date: DateTime(2025, 2, 20, 12));
    await tx(
      id: 'f_deleted',
      amount: -9999,
      date: DateTime(2025, 2, 21, 12),
      isDeleted: true,
    );

    // March: the two legs of a transfer between two accounts, which is money
    // moving rather than money arriving, plus one real expense.
    await tx(id: 'm_transfer_out', amount: -400, date: DateTime(2025, 3, 4, 12));
    await tx(
      id: 'm_transfer_in',
      amount: 400,
      date: DateTime(2025, 3, 4, 12),
      account: 'acc2',
    );
    await tx(id: 'm_expense', amount: -150, date: DateTime(2025, 3, 18, 12));

    // April: 100 ZZT, which at 1 EUR = 2 ZZT is 50 EUR.
    await tx(
      id: 'a_foreign',
      amount: 100,
      date: DateTime(2025, 4, 9, 12),
      currency: 'ZZT',
    );
  });

  tearDownAll(() async {
    await db.close();
  });

  Future<Map<DateTime, double>> flows({
    DateTime? from,
    DateTime? to,
    String currency = 'EUR',
  }) => db.transactionsDao.getMonthlyNetFlowsInMainCurrency(
    mainCurrencyCode: currency,
    dateFrom: from,
    dateTo: to,
  );

  group('getMonthlyNetFlowsInMainCurrency', () {
    test('nets each month into one signed figure', () async {
      final result = await flows();

      // 2000 in, 800 out.
      expect(result[DateTime(2025, 2, 1)], closeTo(1200, 1e-9));
    });

    test('leaves soft-deleted rows out', () async {
      final result = await flows();

      // The deleted -9999 would drag February to -8799.
      expect(result[DateTime(2025, 2, 1)], closeTo(1200, 1e-9));
    });

    test('lets a transfer cancel itself', () async {
      final result = await flows();

      // Both legs are transactions with opposite signs, so a transfer is not
      // income and not an expense - March is the one real payment.
      expect(result[DateTime(2025, 3, 1)], closeTo(-150, 1e-9));
    });

    test('prices a foreign amount in the currency asked for', () async {
      final result = await flows();

      // 100 ZZT at 1 EUR = 2 ZZT.
      expect(result[DateTime(2025, 4, 1)], closeTo(50, 1e-9));
    });

    test('answers in another currency without changing the months', () async {
      final result = await flows(currency: 'ZZT');

      // The same February, doubled: 1200 EUR is 2400 ZZT.
      expect(result[DateTime(2025, 2, 1)], closeTo(2400, 1e-9));
      // And the April row was already ZZT, so it is carried across untouched.
      expect(result[DateTime(2025, 4, 1)], closeTo(100, 1e-9));
    });

    test('keeps the months apart', () async {
      final result = await flows();

      expect(
        result.keys.toList()..sort(),
        containsAll([
          DateTime(2025, 2, 1),
          DateTime(2025, 3, 1),
          DateTime(2025, 4, 1),
        ]),
      );
    });

    test('honours a date window on both ends', () async {
      final result = await flows(
        from: DateTime(2025, 3, 1),
        to: DateTime(2025, 3, 31, 23, 59),
      );

      expect(result.keys, [DateTime(2025, 3, 1)]);
      expect(result[DateTime(2025, 3, 1)], closeTo(-150, 1e-9));
    });

    test('returns nothing for a window with no transactions', () async {
      final result = await flows(
        from: DateTime(2030, 1, 1),
        to: DateTime(2030, 12, 31),
      );

      expect(result, isEmpty);
    });
  });
}
