// Whether the history is showing everything or a slice of it.
//
// The advanced filter sheet is behind an icon, and the icon looked the same
// either way: a list narrowed to one account read as a list with rows missing.
// The icon now lights up from this getter, so what it claims is pinned here.
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/domain/entities/transaction_type_filter.dart';
import 'package:my_budget_client/domain/repositories/transaction_repository.dart';

void main() {
  group('TransactionFilters.isNarrowing', () {
    test('is false for filters that hide nothing', () {
      expect(const TransactionFilters().isNarrowing, isFalse);
      // Empty lists and an empty search box are what the sheet leaves behind
      // when a filter is cleared, and they exclude nothing.
      expect(
        const TransactionFilters(
          description: '',
          accountId: [],
          categoryId: [],
          currencyCode: [],
        ).isNarrowing,
        isFalse,
      );
    });

    test('is true for each filter the sheet offers', () {
      expect(
        const TransactionFilters(description: 'coffee').isNarrowing,
        isTrue,
      );
      expect(const TransactionFilters(amountFrom: 10).isNarrowing, isTrue);
      expect(const TransactionFilters(amountTo: 10).isNarrowing, isTrue);
      expect(
        TransactionFilters(dateFrom: DateTime(2024)).isNarrowing,
        isTrue,
      );
      expect(TransactionFilters(dateTo: DateTime(2024)).isNarrowing, isTrue);
      expect(
        const TransactionFilters(accountId: ['acc-1']).isNarrowing,
        isTrue,
      );
      expect(
        const TransactionFilters(categoryId: ['cat-1']).isNarrowing,
        isTrue,
      );
      expect(
        const TransactionFilters(currencyCode: ['EUR']).isNarrowing,
        isTrue,
      );
      expect(
        const TransactionFilters(
          transactionType: TransactionTypeFilter.income,
        ).isNarrowing,
        isTrue,
      );
    });

    // The review queue is its own screen with its own heading, and the two
    // exclusions are how a transfer hides its other leg - neither is a choice
    // the person made in the sheet, so neither lights the icon.
    test('ignores the filters the person did not set', () {
      expect(
        const TransactionFilters(needsReview: true).isNarrowing,
        isFalse,
      );
      expect(
        const TransactionFilters(excludeAccountId: ['acc-1']).isNarrowing,
        isFalse,
      );
      expect(
        const TransactionFilters(excludeCategoryId: ['cat-1']).isNarrowing,
        isFalse,
      );
    });
  });
}
