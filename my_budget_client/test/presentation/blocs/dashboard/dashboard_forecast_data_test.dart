import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/domain/entities/account.dart';
import 'package:my_budget_client/domain/entities/asset_data.dart';
import 'package:my_budget_client/domain/entities/category.dart';
import 'package:my_budget_client/domain/entities/currency.dart';
import 'package:my_budget_client/domain/entities/currency_designation.dart';
import 'package:my_budget_client/domain/entities/exchange_rate.dart';
import 'package:my_budget_client/domain/entities/settings.dart';
import 'package:my_budget_client/domain/entities/style.dart';
import 'package:my_budget_client/domain/entities/transaction.dart';
import 'package:my_budget_client/domain/repositories/account_repository.dart';
import 'package:my_budget_client/domain/repositories/asset_repository.dart';
import 'package:my_budget_client/domain/repositories/category_repository.dart';
import 'package:my_budget_client/domain/repositories/currency_repository.dart';
import 'package:my_budget_client/domain/repositories/settings_repository.dart';
import 'package:my_budget_client/domain/repositories/style_repository.dart';
import 'package:my_budget_client/domain/repositories/transaction_repository.dart';
import 'package:my_budget_client/presentation/blocs/dashboard/dashboard_bloc.dart';

/// What the Forecast tab costs the rest of the dashboard.
///
/// Its history is a grouped scan of every transaction ever recorded, and three
/// of the four tabs have no use for it - so the interesting assertions here are
/// about the query that does NOT run. The fake repository counts calls, which
/// is the only way to tell "cached" from "recomputed and happened to match".

/// A stream that stays open until its subscriber cancels.
///
/// `Stream.value` closes immediately and lets the bloc's combineLatest finish,
/// which ends the pipeline before a test can push a second value through it.
class _LiveStream<T> {
  _LiveStream(this._value);

  T _value;
  final List<StreamController<T>> _controllers = [];

  T get value => _value;

  Stream<T> stream() {
    late final StreamController<T> controller;
    controller = StreamController<T>(
      onListen: () {
        _controllers.add(controller);
        controller.add(_value);
      },
      onCancel: () => _controllers.remove(controller),
    );
    return controller.stream;
  }

  void emit(T next) {
    _value = next;
    for (final controller in List.of(_controllers)) {
      controller.add(next);
    }
  }
}

class _FakeAccountRepository extends Fake implements AccountRepository {
  _FakeAccountRepository(this.accounts);

  final _LiveStream<List<Account>> accounts;

  @override
  Stream<List<Account>> watchAccounts() => accounts.stream();
}

class _FakeTransactionRepository extends Fake implements TransactionRepository {
  _FakeTransactionRepository(this.transactions, this.flows);

  final _LiveStream<List<Transaction>> transactions;
  final Map<DateTime, double> flows;

  /// Every call the forecast's history query received, by the currency it was
  /// asked for.
  final List<String> flowCalls = [];

  @override
  Stream<List<Transaction>> watchTransactions({DateTime? from}) =>
      transactions.stream();

  @override
  Future<List<GroupedTransactionTotal>> getTransactionTotalsGrouped({
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async => const [];

  @override
  Stream<void> watchTransactionChanges() => const Stream.empty();

  @override
  Future<Map<DateTime, double>> getMonthlyNetFlowsInMainCurrency({
    required String mainCurrencyCode,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    flowCalls.add(mainCurrencyCode);
    return flows;
  }
}

class _FakeCategoryRepository extends Fake implements CategoryRepository {
  @override
  Stream<List<Category>> watchCategories({bool includeSystem = false}) =>
      const Stream.empty();

  @override
  Future<List<Category>> getCategories({bool includeSystem = false}) async =>
      const [];
}

class _FakeStyleRepository extends Fake implements StyleRepository {
  @override
  Stream<List<Style>> watchAllStyles() => Stream.value(const []);
}

class _FakeCurrencyRepository extends Fake implements CurrencyRepository {
  @override
  Future<List<Currency>> getCurrencies() async => const [];

  @override
  Future<List<CurrencyDesignation>> getAllCurrencyDesignations() async =>
      const [];

  @override
  Future<List<ExchangeRateDomain>> getLatestExchangeRatesByList(
    List<DateTime> date, {
    Set<String>? currencyCodes,
  }) async => const [];

  @override
  Stream<List<CurrencyDesignation>> watchAllCurrencyDesignations() =>
      const Stream.empty();

  @override
  Stream<void> watchExchangeRateChanges() => const Stream.empty();
}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  Future<Map<String, String>> getAllSettings() async => const {
    'main_currency_code': 'EUR',
  };

  @override
  Stream<List<Settings>> watchAllSettings() => const Stream.empty();
}

class _FakeAssetRepository extends Fake implements AssetRepository {
  @override
  Stream<List<AssetDataDomain>> watchAssetData({
    int limit = 50,
    int offset = 0,
    String? assetId,
    String? accountId,
    DateTime? startDate,
    DateTime? endDate,
    String? name,
    List<String>? assetTypes,
    String? description,
    List<String>? currencyCodes,
    List<String>? sources,
    List<int>? presets,
    double? minValue,
    double? maxValue,
    bool sortAscending = false,
  }) => Stream.value(const []);
}

final _now = DateTime.now();

Account _account({required String id, required double balance}) => Account(
  id: id,
  name: id,
  balance: balance,
  currencyCode: 'EUR',
  currencyDesignationId: 'd1',
  accountTypeId: 'at1',
  creationDate: DateTime(_now.year - 3, 1, 1),
);

/// Long enough to clear the pipeline's 50ms debounce plus the awaits round it.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 250));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _LiveStream<List<Account>> accounts;
  late _LiveStream<List<Transaction>> transactions;
  late _FakeTransactionRepository transactionRepository;
  late List<DashboardState> emitted;

  final flows = {
    DateTime(_now.year, _now.month - 1, 1): 300.0,
    DateTime(_now.year, _now.month - 2, 1): 200.0,
  };

  setUp(() {
    accounts = _LiveStream<List<Account>>([
      _account(id: 'a1', balance: 1000),
      _account(id: 'a2', balance: 500),
    ]);
    transactions = _LiveStream<List<Transaction>>(const []);
    transactionRepository = _FakeTransactionRepository(transactions, flows);
    emitted = [];
  });

  DashboardBloc buildBloc() => DashboardBloc(
    accountRepository: _FakeAccountRepository(accounts),
    transactionRepository: transactionRepository,
    categoryRepository: _FakeCategoryRepository(),
    styleRepository: _FakeStyleRepository(),
    currencyRepository: _FakeCurrencyRepository(),
    settingsRepository: _FakeSettingsRepository(),
    assetRepository: _FakeAssetRepository(),
  );

  List<DashboardLoadSuccess> successes() =>
      emitted.whereType<DashboardLoadSuccess>().toList();

  group('DashboardBloc forecast data', () {
    blocTest<DashboardBloc, DashboardState>(
      'does not run the history query for the other tabs',
      build: buildBloc,
      act: (bloc) async {
        bloc.stream.listen(emitted.add);
        bloc.add(LoadDashboard());
        await _settle();
        bloc.add(const ChangeTab(1));
        await _settle();
        bloc.add(const ChangeTab(2));
        await _settle();
      },
      verify: (_) {
        expect(transactionRepository.flowCalls, isEmpty);
        expect(successes().last.monthlyNetFlows, isEmpty);
      },
    );

    blocTest<DashboardBloc, DashboardState>(
      'fetches the history once the forecast tab asks for it',
      build: buildBloc,
      act: (bloc) async {
        bloc.stream.listen(emitted.add);
        bloc.add(LoadDashboard());
        await _settle();
        bloc.add(const ChangeTab(dashboardForecastTabIndex));
        await _settle();
      },
      verify: (_) {
        expect(transactionRepository.flowCalls, ['EUR']);
        expect(successes().last.monthlyNetFlows, flows);
      },
    );

    blocTest<DashboardBloc, DashboardState>(
      'does not re-run it for a change it does not depend on',
      build: buildBloc,
      act: (bloc) async {
        bloc.stream.listen(emitted.add);
        bloc.add(LoadDashboard());
        await _settle();
        bloc.add(const ChangeTab(dashboardForecastTabIndex));
        await _settle();
        // Same data, same currency, same tab: nothing the answer depends on.
        bloc.add(const ToggleChartType(true));
        await _settle();
      },
      verify: (_) {
        expect(transactionRepository.flowCalls, hasLength(1));
        expect(successes().last.monthlyNetFlows, flows);
      },
    );

    blocTest<DashboardBloc, DashboardState>(
      're-runs it when a transaction is written',
      build: buildBloc,
      act: (bloc) async {
        bloc.stream.listen(emitted.add);
        bloc.add(LoadDashboard());
        await _settle();
        bloc.add(const ChangeTab(dashboardForecastTabIndex));
        await _settle();
        // Drift hands out a new list object on every write, which is the
        // signal the cache is keyed on.
        transactions.emit([
          Transaction(
            id: 'tx1',
            description: 'groceries',
            amount: -50.0,
            date: DateTime(_now.year, _now.month, _now.day, 12),
            accountId: 'a1',
            categoryId: 'c1',
            currencyCode: 'EUR',
          ),
        ]);
        await _settle();
      },
      verify: (_) {
        expect(transactionRepository.flowCalls, hasLength(2));
      },
    );

    blocTest<DashboardBloc, DashboardState>(
      'carries the last history forward onto another tab',
      build: buildBloc,
      act: (bloc) async {
        bloc.stream.listen(emitted.add);
        bloc.add(LoadDashboard());
        await _settle();
        bloc.add(const ChangeTab(dashboardForecastTabIndex));
        await _settle();
        bloc.add(const ChangeTab(0));
        await _settle();
      },
      verify: (_) {
        // Off the tab the query is not re-issued, and the figures it produced
        // stay on the state - coming back to the tab must not blank the chart
        // while a fresh scan runs.
        expect(transactionRepository.flowCalls, hasLength(1));
        expect(successes().last.monthlyNetFlows, flows);
      },
    );

    blocTest<DashboardBloc, DashboardState>(
      'prices the whole of what is held today',
      build: buildBloc,
      act: (bloc) async {
        bloc.stream.listen(emitted.add);
        bloc.add(LoadDashboard());
        await _settle();
      },
      verify: (_) {
        // Both accounts, not just the one the selected period covers: the
        // forecast starts from the balance the accounts screen shows.
        expect(successes().last.currentNetWorth, closeTo(1500, 1e-9));
      },
    );
  });
}
