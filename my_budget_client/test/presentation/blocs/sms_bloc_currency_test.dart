import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/domain/entities/account.dart';
import 'package:my_budget_client/domain/entities/category.dart';
import 'package:my_budget_client/domain/entities/currency.dart';
import 'package:my_budget_client/domain/entities/exchange_rate.dart';
import 'package:my_budget_client/domain/entities/settings.dart';
import 'package:my_budget_client/domain/entities/sms_preset.dart';
import 'package:my_budget_client/domain/entities/transaction.dart';
import 'package:my_budget_client/domain/repositories/account_repository.dart';
import 'package:my_budget_client/domain/repositories/category_repository.dart';
import 'package:my_budget_client/domain/repositories/currency_repository.dart';
import 'package:my_budget_client/domain/repositories/settings_repository.dart';
import 'package:my_budget_client/domain/repositories/sms_repository.dart';
import 'package:my_budget_client/domain/repositories/transaction_repository.dart';
import 'package:my_budget_client/domain/services/currency_converter_service.dart';
import 'package:my_budget_client/presentation/blocs/sms/sms_bloc.dart';

/// Guards the currency labelling of SMS-created transactions.
///
/// The regression this pins: [SmsBloc] used to stamp every SMS transaction with
/// the ACCOUNT's currency code while leaving the amount unconverted whenever no
/// exchange rate could be found, so a 100 USD notification on an RSD account was
/// persisted as "100 RSD". Nothing in the UI can catch that — the whole path is
/// driven by OS message delivery.
///
/// Hand-written [Fake]s rather than generated mocks: the bloc subscribes to
/// `listenForSms()` inside its CONSTRUCTOR, so the stream has to exist before
/// the bloc does, and a fake with an eagerly-created controller makes that
/// ordering impossible to get wrong.
class _FakeSmsRepository extends Fake implements SmsRepository {
  _FakeSmsRepository({this.presets = const [], this.messages = const []});

  final List<SmsPreset> presets;
  final List<SmsMessage> messages;
  final StreamController<SmsMessage> incoming =
      StreamController<SmsMessage>.broadcast();
  DateTime? lastSync;

  @override
  Stream<SmsMessage> listenForSms() => incoming.stream;

  @override
  Future<List<SmsPreset>> getAllPresets() async => presets;

  @override
  Future<List<SmsPreset>> getEnabledPresets() async =>
      presets.where((p) => p.isEnabled).toList();

  @override
  Future<List<SmsMessage>> getSmsMessages({
    DateTime? since,
    List<String>? senderFilters,
  }) async => messages;

  @override
  Future<DateTime?> getLastSyncTimestamp() async => lastSync;

  @override
  Future<void> setLastSyncTimestamp(DateTime timestamp) async {
    lastSync = timestamp;
  }

  @override
  Future<bool> hasSmsPermission() async => true;
}

class _FakeTransactionRepository extends Fake implements TransactionRepository {
  _FakeTransactionRepository({this.failWrites = false});

  final bool failWrites;
  final List<Transaction> added = [];

  @override
  Future<void> addTransaction(Transaction transaction) async {
    if (failWrites) {
      throw StateError('repository refused the write');
    }
    added.add(transaction);
  }

  /// Stands in for the primary key: the real table would refuse a second row
  /// under an id it already holds, and this is what the bloc asks first.
  @override
  Future<Transaction?> getTransactionById(String id) async =>
      added.firstWhereOrNull((t) => t.id == id);

  /// Mirrors the second duplicate guard's SQL: rows on the same account at the
  /// same instant that this import did not write itself.
  @override
  Future<Transaction?> findExistingImportedTransaction({
    required String accountId,
    required DateTime date,
    required double amount,
  }) async => added.firstWhereOrNull(
    (t) =>
        !(t.id ?? '').startsWith('sms') &&
        t.accountId == accountId &&
        t.date == date &&
        (t.amount - amount).abs() < 0.005,
  );

  @override
  Stream<void> watchTransactionChanges() => const Stream.empty();
}

class _FakeCurrencyRepository extends Fake implements CurrencyRepository {
  _FakeCurrencyRepository(this.currencies);

  final List<Currency> currencies;

  @override
  Future<List<Currency>> getCurrencies() async => currencies;
}

class _FakeAccountRepository extends Fake implements AccountRepository {
  _FakeAccountRepository(this.account);

  final Account account;

  @override
  Future<Account?> getAccountById(String id) async =>
      id == account.id ? account : null;

  @override
  Stream<List<Account>> watchAccounts() => const Stream.empty();
}

class _FakeCategoryRepository extends Fake implements CategoryRepository {
  _FakeCategoryRepository([this.categories = const []]);

  final List<Category> categories;

  @override
  Future<List<Category>> getCategories({bool includeSystem = false}) async =>
      categories;
}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  Future<Settings?> getSetting(String key) async => null;
}

/// [rate] of null reproduces "no rate on file for this pair/date", which is the
/// exact condition the corruption needed.
class _FakeCurrencyConverterService extends Fake
    implements CurrencyConverterService {
  _FakeCurrencyConverterService(this.rate);

  final double? rate;

  @override
  Future<ExchangeRateDomain?> getExchangeRate({
    required String fromCurrencyCode,
    required String toCurrencyCode,
    required DateTime date,
    required String mainCurrencyCode,
    int preset = 1,
  }) async {
    final value = rate;
    if (value == null) return null;
    return ExchangeRateDomain(
      fromCurrencyCode: fromCurrencyCode,
      toCurrencyCode: toCurrencyCode,
      rate: value,
      date: date,
      preset: preset,
    );
  }
}

void main() {
  final account = Account(
    id: 'acc-rsd',
    name: 'Dinar account',
    balance: 0,
    currencyCode: 'RSD',
    currencyDesignationId: 'des-1',
    accountTypeId: 'type-1',
    creationDate: DateTime(2020),
  );

  const currencies = [
    Currency(
      name: 'Serbian dinar',
      code: 'RSD',
      languageCode: 'sr',
      type: TypeCurrency.currency,
    ),
    Currency(
      name: 'US dollar',
      code: 'USD',
      languageCode: 'en',
      type: TypeCurrency.currency,
    ),
  ];

  // The preset's own default category, so the bloc's resolution finds it and
  // the currency assertions below are not fighting a fallback.
  final categories = [Category(id: 'cat-1', name: 'Test category')];

  const preset = SmsPreset(
    id: 'preset-1',
    name: 'Test bank',
    senderFilter: 'TestBank',
    defaultAccountId: 'acc-rsd',
    defaultCategoryId: 'cat-1',
    rules: [
      SmsParsingRule(
        id: 'rule-1',
        type: TransactionType.expense,
        matchPattern: r'Kupovina',
        amountPattern: r'Kupovina\s+([\d.,]+)',
        currencyPattern: r'\b(USD|EUR|RSD)\b',
      ),
    ],
  );

  // 100 USD spent, on an account denominated in RSD.
  final foreignSms = SmsMessage(
    sender: 'TestBank',
    body: 'Kupovina 100.00 USD na racunu 1234',
    date: DateTime(2024, 5, 17),
  );

  SmsBloc buildBloc({
    required _FakeSmsRepository smsRepository,
    required _FakeTransactionRepository transactionRepository,
    double? rate,
  }) {
    return SmsBloc(
      smsRepository: smsRepository,
      transactionRepository: transactionRepository,
      currencyRepository: _FakeCurrencyRepository(currencies),
      accountRepository: _FakeAccountRepository(account),
      categoryRepository: _FakeCategoryRepository(categories),
      currencyConverterService: _FakeCurrencyConverterService(rate),
      settingsRepository: _FakeSettingsRepository(),
    );
  }

  group('SmsBloc foreign-currency transactions', () {
    test(
      'converts and relabels to the account currency when a rate exists',
      () async {
        final smsRepository = _FakeSmsRepository(presets: const [preset]);
        final transactionRepository = _FakeTransactionRepository();
        final bloc = buildBloc(
          smsRepository: smsRepository,
          transactionRepository: transactionRepository,
          rate: 117.0,
        );

        smsRepository.incoming.add(foreignSms);
        await pumpEventQueue();

        expect(transactionRepository.added, hasLength(1));
        final tx = transactionRepository.added.single;
        expect(tx.currencyCode, 'RSD');
        expect(tx.amount, -11700.0);
        expect(tx.exchangeRate, 117.0);
        // Amount and label agree: dividing out the applied rate gives the 100 USD
        // the SMS actually reported.
        expect(tx.amount / tx.exchangeRate!, -100.0);

        await bloc.close();
        await smsRepository.incoming.close();
      },
    );

    test(
      'keeps the raw amount under the SMS currency when no rate exists',
      () async {
        final smsRepository = _FakeSmsRepository(presets: const [preset]);
        final transactionRepository = _FakeTransactionRepository();
        final bloc = buildBloc(
          smsRepository: smsRepository,
          transactionRepository: transactionRepository,
          rate: null,
        );

        smsRepository.incoming.add(foreignSms);
        await pumpEventQueue();

        expect(transactionRepository.added, hasLength(1));
        final tx = transactionRepository.added.single;
        // The core regression: 100 unconverted units must NOT be labelled RSD.
        expect(tx.currencyCode, 'USD');
        expect(tx.amount, -100.0);
        expect(tx.exchangeRate, isNull);
        expect(tx.exchangeRatePreset, isNull);

        await bloc.close();
        await smsRepository.incoming.close();
      },
    );

    test(
      'counts the transaction only once it reached the repository',
      () async {
        final smsRepository = _FakeSmsRepository(
          presets: const [preset],
          messages: [foreignSms],
        );
        final transactionRepository = _FakeTransactionRepository(
          failWrites: true,
        );
        final bloc = buildBloc(
          smsRepository: smsRepository,
          transactionRepository: transactionRepository,
          rate: 117.0,
        );

        bloc.add(const ImportSmsMessages());
        await pumpEventQueue();

        expect(transactionRepository.added, isEmpty);
        expect(bloc.state.createdTransactionsCount, 0);
        expect(bloc.state.failedTransactionsCount, 1);
        expect(bloc.state.importError, isNotNull);

        await bloc.close();
        await smsRepository.incoming.close();
      },
    );

    // A conversion is a guess twice over - that the money landed in this
    // account and not one held in the currency the message names, and that the
    // rate on file is the one the bank used - and it multiplies. Six incoming
    // transfers imported this way put ~6.2M RSD that was never there into one
    // balance, silently. The row is still written; it now asks to be looked at.
    //
    // Both tests below run against a preset whose rule names its own category,
    // so the parser is not already asking for review on that count: the
    // conversion is then the only thing that can raise the flag.
    const categorisedPreset = SmsPreset(
      id: 'preset-1',
      name: 'Test bank',
      senderFilter: 'TestBank',
      defaultAccountId: 'acc-rsd',
      defaultCategoryId: 'cat-1',
      rules: [
        SmsParsingRule(
          id: 'rule-1',
          type: TransactionType.expense,
          matchPattern: r'Kupovina',
          amountPattern: r'Kupovina\s+([\d.,]+)',
          currencyPattern: r'\b(USD|EUR|RSD)\b',
          categoryId: 'cat-1',
        ),
      ],
    );

    test('queues a converted transaction for review', () async {
      final smsRepository = _FakeSmsRepository(presets: const [
        categorisedPreset,
      ]);
      final transactionRepository = _FakeTransactionRepository();
      final bloc = buildBloc(
        smsRepository: smsRepository,
        transactionRepository: transactionRepository,
        rate: 117.0,
      );

      smsRepository.incoming.add(foreignSms);
      await pumpEventQueue();

      final tx = transactionRepository.added.single;
      expect(tx.exchangeRate, 117.0);
      expect(tx.needsReview, isTrue);

      await bloc.close();
      await smsRepository.incoming.close();
    });

    test('leaves a message in the account currency out of the queue', () async {
      final smsRepository = _FakeSmsRepository(presets: const [
        categorisedPreset,
      ]);
      final transactionRepository = _FakeTransactionRepository();
      final bloc = buildBloc(
        smsRepository: smsRepository,
        transactionRepository: transactionRepository,
        rate: 117.0,
      );

      // Same currency as the account: nothing is multiplied, so there is
      // nothing here for a person to check that the rule did not already know.
      smsRepository.incoming.add(
        SmsMessage(
          sender: 'TestBank',
          body: 'Kupovina 100.00 RSD na racunu 1234',
          date: DateTime(2024, 5, 17),
        ),
      );
      await pumpEventQueue();

      final tx = transactionRepository.added.single;
      expect(tx.exchangeRate, isNull);
      expect(tx.needsReview, isFalse);

      await bloc.close();
      await smsRepository.incoming.close();
    });

    test(
      'does not emit for an SMS that lands while the bloc is closing',
      () async {
        final smsRepository = _FakeSmsRepository(presets: const [preset]);
        final transactionRepository = _FakeTransactionRepository();
        final bloc = buildBloc(
          smsRepository: smsRepository,
          transactionRepository: transactionRepository,
          rate: 117.0,
        );

        // close() awaits the cancel, so an SMS delivered afterwards can never
        // reach add() on a closed bloc (which throws).
        await bloc.close();
        smsRepository.incoming.add(foreignSms);
        await pumpEventQueue();

        expect(transactionRepository.added, isEmpty);

        await smsRepository.incoming.close();
      },
    );
  });
}
