// A transaction saved with no note is not a transaction whose note is a dash.
//
// The description column takes at least one character, so the form writes `-`
// when the field was left empty. That is storage. Printed under the category
// name it reads as a value that failed to load, and every SMS-imported row in
// the history carried one.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/domain/entities/account.dart';
import 'package:my_budget_client/domain/entities/category.dart';
import 'package:my_budget_client/domain/entities/icon_type.dart';
import 'package:my_budget_client/domain/entities/style.dart';
import 'package:my_budget_client/domain/entities/transaction.dart';
import 'package:my_budget_client/domain/entities/transaction_category.dart';
import 'package:my_budget_client/presentation/blocs/accounts/accounts_bloc.dart';
import 'package:my_budget_client/presentation/blocs/transactions/transactions_bloc.dart';
import 'package:my_budget_client/presentation/widgets/transaction_list.dart';

import '../test_app.dart';

final _account = Account(
  id: 'a1',
  name: 'Checking',
  balance: 100,
  currencyCode: 'EUR',
  currencyDesignationId: 'd1',
  accountTypeId: 't1',
  creationDate: DateTime(2024, 1, 1),
);

final _groceries = Category(id: 'c1', name: 'Groceries');

TransactionCategory _entry(String description) => TransactionCategory(
  transaction: Transaction(
    id: 't1',
    description: description,
    amount: -12,
    date: DateTime(2024, 1, 1),
    accountId: 'a1',
    categoryId: 'c1',
    currencyCode: 'EUR',
  ),
  style: Style(
    id: 's1',
    name: 'Default',
    iconName: 'help_outline',
    colorHex: '#808080',
    iconType: IconType.material,
  ),
  category: _groceries,
);

AccountsBloc _accountsBloc() {
  final bloc = MockAccountsBloc();
  whenListen(
    bloc,
    const Stream<AccountsState>.empty(),
    initialState: AccountsLoadSuccess(
      accounts: [_account],
      accountTypes: const [],
      hasReachedMax: true,
      totalCount: 1,
      exchangeRates: const [],
      activeDate: DateTime(2024, 1, 1),
    ),
  );
  return bloc;
}

TransactionsBloc _transactionsBloc(String description) {
  final bloc = MockTransactionsBloc();
  whenListen(
    bloc,
    const Stream<TransactionsState>.empty(),
    initialState: TransactionsState(
      status: TransactionStatus.success,
      transactions: [_entry(description)],
      hasMoreDown: false,
      totalCount: 1,
      activeDate: DateTime(2024, 1, 1),
    ),
  );
  return bloc;
}

Future<void> _pumpList(WidgetTester tester, String description) async {
  await pumpAppWidget(
    tester,
    const Scaffold(body: TransactionList()),
    surfaceSize: const Size(900, 900),
    aboveApp: (app) => wrapWithBlocs(
      app,
      settingsBloc: createSettingsBloc(),
      currencyBloc: createCurrencyBloc(),
      stylesBloc: createStylesBloc(),
      accountsBloc: _accountsBloc(),
      transactionsBloc: _transactionsBloc(description),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Transaction.hasDescription', () {
    test('is false for the placeholder the form writes', () {
      expect(_entry('-').transaction.hasDescription, isFalse);
      expect(_entry(' - ').transaction.hasDescription, isFalse);
      expect(_entry('').transaction.hasDescription, isFalse);
    });

    test('is true for anything a person typed', () {
      expect(_entry('Bread').transaction.hasDescription, isTrue);
      // A description that merely starts with a dash is text, not a
      // placeholder.
      expect(_entry('-12 refund').transaction.hasDescription, isTrue);
    });
  });

  group('TransactionList row', () {
    testWidgets('does not print the empty-note placeholder', (tester) async {
      await _pumpList(tester, '-');

      expect(find.text(_groceries.name), findsOneWidget);
      expect(find.text('-'), findsNothing);
    });

    testWidgets('still shows a real description', (tester) async {
      await _pumpList(tester, 'Bread');

      expect(find.text('Bread'), findsOneWidget);
    });
  });
}
