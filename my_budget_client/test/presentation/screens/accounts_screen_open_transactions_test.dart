// The way from a balance to the rows it is made of.
//
// The accounts screen states a figure per account and, until now, offered no
// way to see behind it: tapping a row opened the account's own settings, and
// its transactions were reachable only by knowing that the history's filter
// dialog holds an account picker - and then that the period bar above the list
// hides everything outside the current month, which is where a figure carried
// in by years of imports is not.
//
// So a tap opens the history on that account over the whole of its life. Both
// halves are pinned here, because either one alone still leaves the rows out
// of sight.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:my_budget_client/domain/entities/account.dart';
import 'package:my_budget_client/domain/entities/currency.dart';
import 'package:my_budget_client/l10n/app_localizations.dart';
import 'package:my_budget_client/presentation/blocs/accounts/accounts_bloc.dart';
import 'package:my_budget_client/presentation/blocs/currency_converter/currency_converter_bloc.dart';
import 'package:my_budget_client/presentation/blocs/transactions/transactions_bloc.dart';
import 'package:my_budget_client/presentation/routes/app_routes.dart';
import 'package:my_budget_client/presentation/screens/accounts_screen.dart';
import 'package:my_budget_client/presentation/widgets/account_list_item.dart';

import '../test_app.dart';

/// Stands in for the history, which needs the DI container of its own.
const String _historyMarker = 'history screen';

/// A history bloc that keeps what was sent to it.
///
/// The project mocks with mockito, which cannot verify a `MockBloc` - that one
/// is built on mocktail - so the events are captured by overriding `add`, the
/// way the other screen tests here do it.
class _RecordingTransactionsBloc extends MockTransactionsBloc {
  final List<TransactionsEvent> events = [];

  @override
  void add(TransactionsEvent event) => events.add(event);
}

Currency _currency(String code) => Currency(
  name: code,
  code: code,
  languageCode: 'en',
  type: TypeCurrency.currency,
);

final _card = Account(
  id: 'acc-card',
  name: 'card',
  balance: 5753577.90,
  currencyCode: 'RSD',
  currencyDesignationId: 'd1',
  accountTypeId: 't1',
  creationDate: DateTime(2024, 1, 1),
);

final _accountsState = AccountsLoadSuccess(
  accounts: [_card],
  accountTypes: const [],
  hasReachedMax: true,
  totalCount: 1,
  exchangeRates: const [],
  activeDate: DateTime(2026, 9, 1),
);

CurrencyConverterState _converterState() => CurrencyConverterLoadSuccess(
  allCurrencies: [_currency('RSD')],
  exchangeRates: const [],
  selectedCurrencies: [_currency('RSD')],
  baseCurrencyCode: 'RSD',
);

Future<_RecordingTransactionsBloc> _pumpScreen(WidgetTester tester) async {
  setSurfaceSize(tester, const Size(1000, 1400));

  final accountsBloc = MockAccountsBloc();
  whenListen(
    accountsBloc,
    const Stream<AccountsState>.empty(),
    initialState: _accountsState,
  );

  final converterBloc = MockCurrencyConverterBloc();
  whenListen(
    converterBloc,
    const Stream<CurrencyConverterState>.empty(),
    initialState: _converterState(),
  );

  final transactionsBloc = _RecordingTransactionsBloc();
  whenListen(
    transactionsBloc,
    const Stream<TransactionsState>.empty(),
    initialState: TransactionsState(activeDate: DateTime(2026, 9, 1)),
  );

  final router = GoRouter(
    initialLocation: AppRoutes.accounts,
    routes: [
      GoRoute(path: AppRoutes.accounts, builder: (_, _) => const AccountsScreen()),
      GoRoute(
        path: AppRoutes.transactions,
        builder: (_, _) => const Scaffold(body: Text(_historyMarker)),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    wrapWithBlocs(
      MaterialApp.router(
        routerConfig: router,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
      settingsBloc: createSettingsBloc(),
      currencyBloc: createCurrencyBloc(),
      stylesBloc: createStylesBloc(),
      accountsBloc: accountsBloc,
      currencyConverterBloc: converterBloc,
      transactionsBloc: transactionsBloc,
    ),
  );
  await tester.pumpAndSettle();

  return transactionsBloc;
}

void main() {
  group('opening an account\'s transactions', () {
    testWidgets('a tap on a row goes to the history', (tester) async {
      await _pumpScreen(tester);

      await tester.tap(find.byType(AccountListItem));
      await tester.pumpAndSettle();

      expect(find.text(_historyMarker), findsOneWidget);
    });

    testWidgets('and narrows it to that account', (tester) async {
      final transactionsBloc = await _pumpScreen(tester);

      await tester.tap(find.byType(AccountListItem));
      await tester.pumpAndSettle();

      final filters = transactionsBloc.events
          .whereType<NonDateFiltersChanged>()
          .single
          .filters;
      expect(filters.accountId, [_card.id]);
    });

    // A month-wide window is the screen's normal state and it is exactly what
    // hides an inherited balance: the rows behind one are years old.
    testWidgets('over every date the app accepts', (tester) async {
      final transactionsBloc = await _pumpScreen(tester);

      await tester.tap(find.byType(AccountListItem));
      await tester.pumpAndSettle();

      final range = transactionsBloc.events
          .whereType<ActiveDateRangeChanged>()
          .single
          .dateRange;
      expect(range.start, DateTime(2000));
      expect(range.end, DateTime(2100));
    });

    // The row's own menu, for the same reason the tap exists: a tap is not
    // discoverable on its own, and the menu is where every other thing that can
    // be done to an account is listed.
    testWidgets('the row menu offers the same thing', (tester) async {
      final transactionsBloc = await _pumpScreen(tester);
      final l10n = await loadL10n();

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.contextMenuShowTransactions));
      await tester.pumpAndSettle();

      expect(find.text(_historyMarker), findsOneWidget);
      expect(
        transactionsBloc.events.whereType<NonDateFiltersChanged>().single.filters.accountId,
        [_card.id],
      );
    });
  });
}
