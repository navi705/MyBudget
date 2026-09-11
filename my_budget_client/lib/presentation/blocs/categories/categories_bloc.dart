import 'dart:async';
import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:collection/collection.dart';
import 'package:my_budget_client/core/utils/calendar_day.dart';
import 'package:my_budget_client/core/utils/performance_logger.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:rxdart/rxdart.dart';
import 'package:my_budget_client/domain/entities/transaction.dart';
// import 'package:my_budget_client/core/utils/device_utils.dart';
import 'package:my_budget_client/domain/entities/category.dart';
import 'package:my_budget_client/domain/entities/category_with_total.dart';
import 'package:my_budget_client/domain/entities/currency_designation.dart';
// import 'package:my_budget_client/domain/entities/settings.dart'; // unnecessary for basic save now, unless used elsewhere. Let's keep it if needed for reading but we are just saving text.
import 'package:my_budget_client/domain/entities/category_type.dart';
import 'package:my_budget_client/domain/repositories/category_repository.dart';
import 'package:my_budget_client/domain/repositories/currency_repository.dart';
import 'package:my_budget_client/domain/repositories/settings_repository.dart';
import 'package:my_budget_client/domain/repositories/transaction_repository.dart';

import 'package:my_budget_client/core/enums/filter_enums.dart';

import '../bloc_lifecycle.dart';

part 'categories_event.dart';
part 'categories_state.dart';

class CategoriesBloc extends Bloc<CategoriesEvent, CategoriesState>
    with BlocShutdownGuard<CategoriesEvent, CategoriesState> {
  final CategoryRepository _categoryRepository;
  final SettingsRepository _settingsRepository;
  final TransactionRepository _transactionRepository;
  final CurrencyRepository _currencyRepository;

  StreamSubscription<void>? _transactionsSubscription;
  // The categories table itself. The screen only loads from a cold state now
  // (the shell route remounts it on every tab switch), so a write from outside
  // this bloc — a sync, a restore — has to reach the list through here.
  StreamSubscription<List<Category>>? _categoriesSubscription;

  CategoriesBloc({
    required CategoryRepository categoryRepository,
    required SettingsRepository settingsRepository,
    required TransactionRepository transactionRepository,
    required CurrencyRepository currencyRepository,
  }) : _categoryRepository = categoryRepository,
       _settingsRepository = settingsRepository,
       _transactionRepository = transactionRepository,
       _currencyRepository = currencyRepository,
       super(CategoriesInitial()) {
    // Every date control on this screen emits its new date and then adds a
    // LoadCategories, and the load behind it is a per-category aggregate over
    // the whole transaction table. Under the default `concurrent` transformer
    // a held chevron started one of those per tap and let them all finish, so
    // the grid could settle on totals for a month the app bar had already
    // left - and paid for every month in between on the way.
    //
    // Only the read is restartable. Nothing that writes is: a cancelled write
    // is a lost write.
    on<LoadCategories>(_onLoadCategories, transformer: restartable());
    on<LoadMoreCategories>(_onLoadMoreCategories);
    on<AddCategory>(_onAddCategory);
    on<UpdateCategory>(_onUpdateCategory);
    on<DeleteCategory>(_onDeleteCategory);
    on<DeleteCategoryConfirmed>(_onDeleteCategoryConfirmed);
    on<FilterCategoriesByType>(_onFilterCategoriesByType);
    on<DatePeriodNavigated>(_onDatePeriodNavigated);
    on<DateStepChanged>(_onDateStepChanged);
    on<ActiveDateChanged>(_onActiveDateChanged);
    on<ActiveDateRangeChanged>(_onActiveDateRangeChanged);
    on<FilterModeChanged>(_onFilterModeChanged);
    on<SortChanged>(_onSortChanged);
    on<FiltersChanged>(_onFiltersChanged);

    on<ToggleSelectionMode>(_onToggleSelectionMode);
    on<ToggleCategorySelection>(_onToggleCategorySelection);
    on<SelectAllCategories>(_onSelectAllCategories);
    on<ClearSelection>(_onClearSelection);
    on<DeleteMultipleCategories>(_onDeleteMultipleCategories);
    on<UpdateCategoryTypeForMultipleCategories>(
      _onUpdateCategoryTypeForMultipleCategories,
    );
    on<ClearRecentlyDeletedCategory>(_onClearRecentlyDeletedCategory);
    on<UndoDeleteCategory>(_onUndoDeleteCategory);

    _transactionsSubscription = _transactionRepository
        .watchTransactionChanges()
        .debounceTime(const Duration(milliseconds: 500))
        .listen((_) => add(LoadCategories()));

    // skip(1): the stream opens with the current table, which the first
    // LoadCategories is already fetching.
    _categoriesSubscription = _categoryRepository
        .watchCategories()
        .skip(1)
        .debounceTime(const Duration(milliseconds: 500))
        .listen((_) => add(LoadCategories()));
  }

  @override
  Future<void> close() async {
    markClosing();
    // Awaited: the listener above calls add(), and adding after the event
    // controller is closed throws. Cancelling without awaiting leaves that
    // race open on every screen dismissal.
    await _transactionsSubscription?.cancel();
    await _categoriesSubscription?.cancel();
    return super.close();
  }

  void _onToggleSelectionMode(
    ToggleSelectionMode event,
    Emitter<CategoriesState> emit,
  ) {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      emit(
        currentState.copyWith(
          isSelectionModeActive: event.isSelectionModeActive,
          selectedCategoryIds: event.isSelectionModeActive
              ? currentState.selectedCategoryIds
              : {},
        ),
      );
    }
  }

  void _onToggleCategorySelection(
    ToggleCategorySelection event,
    Emitter<CategoriesState> emit,
  ) {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      final newSelectedIds = Set<String>.from(currentState.selectedCategoryIds);
      if (newSelectedIds.contains(event.categoryId)) {
        newSelectedIds.remove(event.categoryId);
      } else {
        newSelectedIds.add(event.categoryId);
      }
      emit(currentState.copyWith(selectedCategoryIds: newSelectedIds));
    }
  }

  void _onSelectAllCategories(
    SelectAllCategories event,
    Emitter<CategoriesState> emit,
  ) {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      final allIds = currentState.categoriesWithTotals
          .map((c) => c.category.id!)
          .toSet();
      emit(currentState.copyWith(selectedCategoryIds: allIds));
    }
  }

  void _onClearSelection(ClearSelection event, Emitter<CategoriesState> emit) {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      emit(currentState.copyWith(selectedCategoryIds: {}));
    }
  }

  Future<void> _onDeleteMultipleCategories(
    DeleteMultipleCategories event,
    Emitter<CategoriesState> emit,
  ) async {
    final currentState = state;
    if (currentState is! CategoriesLoadSuccess) return;

    // The loaded list is a snapshot: an id a sync pull already removed is
    // nothing left to delete rather than a crash out of the handler.
    final categoriesToDelete = event.categoryIds
        .map(
          (id) =>
              currentState.allCategories.firstWhereOrNull((c) => c.id == id),
        )
        .nonNulls
        .toList();
    if (categoriesToDelete.isEmpty) return;

    debugPrint(
      '[CategoriesDebug] Deleting multiple categories: ${event.categoryIds}',
    );

    // The same question the single delete asks. This handler used to skip it:
    // a selection went straight to `deleteCategory` for every id, so whatever
    // the categories held was silently orphaned, while deleting one category
    // was offered somewhere to move its transactions to.
    final transactions = await _transactionRepository
        .getTransactionsWithFilters(
          limit: 1,
          filters: TransactionFilters(
            categoryId: categoriesToDelete.map((c) => c.id!).toList(),
          ),
        );
    if (isShuttingDown) return;

    if (transactions.isNotEmpty) {
      emit(
        CategoryDeletionConfirmationNeeded(
          categoriesToDelete: categoriesToDelete,
          allCategories: currentState.allCategories,
          lastSuccessState: currentState,
        ),
      );
      return;
    }

    final removed = <Category>[];
    String? failure;
    try {
      for (final category in categoriesToDelete) {
        await _categoryRepository.deleteCategory(category.id!);
        removed.add(category);
      }
    } catch (e) {
      failure = e.toString();
    }
    if (isShuttingDown) return;
    emit(
      currentState.copyWith(
        selectedCategoryIds: {},
        isSelectionModeActive: false,
        recentlyDeletedCategories: removed.isEmpty ? null : removed,
        clearRecentlyDeletedCategories: removed.isEmpty,
        error: failure,
        clearError: failure == null,
      ),
    );
    // The loop is not atomic: a throw halfway leaves the earlier ids deleted,
    // so the reload has to run on the failure path too or the list keeps
    // showing rows that are already gone.
    add(LoadCategories());
  }

  Future<void> _onUpdateCategoryTypeForMultipleCategories(
    UpdateCategoryTypeForMultipleCategories event,
    Emitter<CategoriesState> emit,
  ) async {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      String? failure;
      try {
        final categoriesToUpdate = await _categoryRepository.getCategoriesByIds(
          event.categoryIds,
        );

        for (final category in categoriesToUpdate) {
          await _categoryRepository.updateCategory(
            category.copyWith(type: event.newType),
          );
        }
      } catch (e) {
        failure = e.toString();
      }
      if (isShuttingDown) return;
      emit(
        currentState.copyWith(
          selectedCategoryIds: {},
          isSelectionModeActive: false,
          error: failure,
          clearError: failure == null,
        ),
      );
      // Same partial-write exposure as the bulk delete above.
      add(LoadCategories());
    }
  }

  void _onDatePeriodNavigated(
    DatePeriodNavigated event,
    Emitter<CategoriesState> emit,
  ) {
    final currentState = state;
    if (currentState is! CategoriesLoadSuccess) return;

    DateTime newDate;
    switch (currentState.dateStep) {
      case DateStep.day:
        newDate = addDays(currentState.activeDate, event.direction);
        break;
      case DateStep.month:
        newDate = DateTime(
          currentState.activeDate.year,
          currentState.activeDate.month + event.direction,
          currentState.activeDate.day,
        );
        break;
      case DateStep.year:
        newDate = DateTime(
          currentState.activeDate.year + event.direction,
          currentState.activeDate.month,
          currentState.activeDate.day,
        );
        break;
    }
    emit(currentState.copyWith(activeDate: newDate));
    add(LoadCategories());
  }

  void _onDateStepChanged(
    DateStepChanged event,
    Emitter<CategoriesState> emit,
  ) {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      emit(currentState.copyWith(dateStep: event.dateStep));
      add(LoadCategories());
    }
  }

  void _onActiveDateChanged(
    ActiveDateChanged event,
    Emitter<CategoriesState> emit,
  ) {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      emit(currentState.copyWith(activeDate: event.date));
      add(LoadCategories());
    }
  }

  void _onActiveDateRangeChanged(
    ActiveDateRangeChanged event,
    Emitter<CategoriesState> emit,
  ) {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      emit(currentState.copyWith(activeDateRange: event.dateRange));
      add(LoadCategories());
    }
  }

  void _onFilterModeChanged(
    FilterModeChanged event,
    Emitter<CategoriesState> emit,
  ) {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      emit(currentState.copyWith(filterMode: event.filterMode));
      add(LoadCategories());
    }
  }

  void _onSortChanged(SortChanged event, Emitter<CategoriesState> emit) {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      add(FiltersChanged(currentState.filters.copyWith(sort: event.sort)));
    }
  }

  Future<void> _onFiltersChanged(
    FiltersChanged event,
    Emitter<CategoriesState> emit,
  ) async {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      await _settingsRepository.saveSetting(
        'category_filters',
        event.filters.toJsonString(),
      );
      if (isShuttingDown) return;
      emit(currentState.copyWith(filters: event.filters));
      add(LoadCategories());
    }
  }

  Future<void> _onLoadCategories(
    LoadCategories event,
    Emitter<CategoriesState> emit,
  ) async {
    PerformanceLogger().start('Categories Screen Load');
    final currentState = state;
    // One instant, read once: the window below and the state emitted at the
    // end of this handler have to agree about which day "now" is, or the first
    // load computes a window the app bar then contradicts.
    final firstLoadDate = DateTime.now();
    if (currentState is! CategoriesLoadSuccess) {
      emit(CategoriesLoadInProgress());
    }

    try {
      var filters = currentState is CategoriesLoadSuccess
          ? currentState.filters
          : const CategoryFilters();
      final savedFilters = await _settingsRepository.getSetting(
        'category_filters',
      );
      if (savedFilters != null) {
        filters = CategoryFilters.fromJsonString(savedFilters.value);
      }

      // The window has to come from the state this load is about to EMIT, not
      // only from the one it started in. The very first load runs against
      // CategoriesInitial, so both bounds stayed null and the totals covered
      // every transaction ever recorded - under an app bar already reading
      // the current month, because the state emitted below defaults to
      // DateStep.month around today. Every number then collapsed to the real
      // month the first time anything caused a reload, with nothing on screen
      // to say which of the two the user had been looking at.
      final activeDate = currentState is CategoriesLoadSuccess
          ? currentState.activeDate
          : firstLoadDate;
      final filterMode = currentState is CategoriesLoadSuccess
          ? currentState.filterMode
          : FilterMode.date;
      final dateStep = currentState is CategoriesLoadSuccess
          ? currentState.dateStep
          : DateStep.month;
      final activeDateRange = currentState is CategoriesLoadSuccess
          ? currentState.activeDateRange
          : null;

      DateTime? dateFrom;
      DateTime? dateTo;

      if (filterMode == FilterMode.date) {
        switch (dateStep) {
          case DateStep.day:
            dateFrom = startOfDay(activeDate);
            dateTo = endOfDay(activeDate);
            break;
          case DateStep.month:
            dateFrom = DateTime(activeDate.year, activeDate.month, 1);
            dateTo = endOfDay(
              DateTime(activeDate.year, activeDate.month + 1, 0),
            );
            break;
          case DateStep.year:
            dateFrom = DateTime(activeDate.year, 1, 1);
            dateTo = endOfDay(DateTime(activeDate.year, 12, 31));
            break;
        }
      } else {
        dateFrom = activeDateRange == null
            ? null
            : startOfDay(activeDateRange.start);
        dateTo = activeDateRange == null
            ? null
            : endOfDay(activeDateRange.end);
      }

      final mainCurrencyCode =
          (await _settingsRepository.getSetting('main_currency_code'))?.value ??
          'EUR';

      PerformanceLogger().start('Categories: Future.wait');
      final results = await Future.wait([
        _categoryRepository.getCategories(),
        _currencyRepository.getAllCurrencyDesignations(),
      ]);
      await PerformanceLogger().stop('Categories: Future.wait');

      final categories = results[0] as List<Category>;
      final currencyDesignations = results[1] as List<CurrencyDesignation>;

      // Legacy exchange rate logic removed - handled entirely by SQL aggregation now

      PerformanceLogger().start('Categories: compute totals');
      // OPTIMIZATION: Use SQL aggregation instead of Dart compute
      // This aggregates at DB level and only converts already-aggregated totals
      final categoryTotalsMap = await _transactionRepository
          .getCategoryTotalsInMainCurrency(
            dateFrom: dateFrom,
            dateTo: dateTo,
            mainCurrencyCode: mainCurrencyCode,
          );

      // Map categories to CategoryWithTotal
      final categoriesWithTotals = categories.map((category) {
        return CategoryWithTotal(
          category: category,
          total: categoryTotalsMap[category.id] ?? 0.0,
        );
      }).toList();
      await PerformanceLogger().stop('Categories: compute totals');

      await PerformanceLogger().stop('Categories Screen Load');

      final filteredItems = categoriesWithTotals.where((item) {
        if (filters.name != null &&
            !item.category.name.toLowerCase().contains(
              filters.name!.toLowerCase(),
            )) {
          return false;
        }
        if (filters.type != null && item.category.type != filters.type) {
          return false;
        }
        if (filters.amountFrom != null && item.total < filters.amountFrom!) {
          return false;
        }
        if (filters.amountTo != null && item.total > filters.amountTo!) {
          return false;
        }
        return true;
      }).toList();

      filteredItems.sort((a, b) {
        final comparison = a.total.compareTo(b.total);

        return filters.sort == Sort.ascending ? comparison : -comparison;
      });

      // Restartable cancels the handler at an await, and emitting after that
      // throws rather than being quietly ignored. Every emit below therefore
      // checks first - a superseded load has nothing left to say.
      if (emit.isDone) return;

      if (currentState is CategoriesLoadSuccess) {
        emit(
          currentState.copyWith(
            categoriesWithTotals: filteredItems,
            allCategories: categories,
            hasReachedMax: true,
            filters: filters,
            mainCurrencyCode: mainCurrencyCode,
            currencyDesignations: currencyDesignations,
            clearError: true,
          ),
        );
      } else {
        emit(
          CategoriesLoadSuccess(
            categoriesWithTotals: filteredItems,
            allCategories: categories,
            hasReachedMax: true,
            activeDate: firstLoadDate,
            filters: filters,
            mainCurrencyCode: mainCurrencyCode,
            currencyDesignations: currencyDesignations,
          ),
        );
      }
    } catch (e, s) {
      PerformanceLogger().stop('Categories Screen Load');
      debugPrint('Error loading categories: $e\n$s');
      if (emit.isDone) return;
      emit(CategoriesLoadFailure());
    }
  }

  Future<void> _onLoadMoreCategories(
    LoadMoreCategories event,
    Emitter<CategoriesState> emit,
  ) async {
    // No-op since we load all categories at once now.
  }

  Future<void> _onAddCategory(
    AddCategory event,
    Emitter<CategoriesState> emit,
  ) async {
    await _categoryRepository.addCategory(event.category);
    if (isShuttingDown) return;
    add(LoadCategories());
  }

  Future<void> _onUpdateCategory(
    UpdateCategory event,
    Emitter<CategoriesState> emit,
  ) async {
    await _categoryRepository.updateCategory(event.category);
    if (isShuttingDown) return;
    add(LoadCategories());
  }

  Future<void> _onDeleteCategory(
    DeleteCategory event,
    Emitter<CategoriesState> emit,
  ) async {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      // The loaded list is a snapshot: a sync pull can remove the row between
      // the screen offering it and this event arriving, so a miss is nothing
      // left to delete rather than a crash out of the handler.
      final categoryToDelete = currentState.allCategories.firstWhereOrNull(
        (c) => c.id == event.id,
      );
      if (categoryToDelete == null) {
        debugPrint(
          '[CategoriesDebug] Category ${event.id} is already gone; nothing to delete.',
        );
        return;
      }

      debugPrint(
        '[CategoriesDebug] Deleting category: ${categoryToDelete.name} (ID: ${event.id})',
      );

      // Check if category has transactions (ignoring date filters)
      final transactions = await _transactionRepository
          .getTransactionsWithFilters(
            limit: 1,
            filters: TransactionFilters(categoryId: [event.id]),
          );

      if (transactions.isNotEmpty) {
        debugPrint(
          '[CategoriesDebug] Transactions found for ${categoryToDelete.name}. Emitting ConfirmationNeeded.',
        );
        emit(
          CategoryDeletionConfirmationNeeded(
            categoriesToDelete: [categoryToDelete],
            allCategories: currentState.allCategories,
            lastSuccessState: currentState,
          ),
        );
      } else {
        String? failure;
        try {
          await _categoryRepository.deleteCategory(event.id);
        } catch (e) {
          failure = e.toString();
        }
        if (isShuttingDown) return;
        // Undo is only offered for a category that was really removed: the
        // payload used to be emitted before the await, so a failed delete
        // still raised the "Deleted - Undo" bar.
        emit(
          currentState.copyWith(
            recentlyDeletedCategories: failure == null
                ? [categoryToDelete]
                : null,
            error: failure,
            clearError: failure == null,
          ),
        );
        add(LoadCategories());
      }
    }
  }

  Future<void> _onDeleteCategoryConfirmed(
    DeleteCategoryConfirmed event,
    Emitter<CategoriesState> emit,
  ) async {
    debugPrint(
      '[CategoriesDebug] DeleteCategoryConfirmed: deleteTransactions=${event.deleteTransactions}, newCategoryId=${event.newCategoryId}',
    );
    // This path destroys or re-points every transaction in the category, so a
    // throw here is exactly the case the user needs told about; it used to be
    // unguarded, which turned a failed cascade into a silent no-op.
    final entryState = state;
    String? failure;
    try {
      for (final category in event.categoriesToDelete) {
        if (event.deleteTransactions) {
          await _categoryRepository.deleteCategoryWithTransactions(
            category.id!,
          );
        } else if (event.newCategoryId != null) {
          await _categoryRepository.deleteCategoryAndReassignTransactions(
            category.id!,
            event.newCategoryId!,
          );
        } else {
          await _categoryRepository.deleteCategory(category.id!);
        }
      }
    } catch (e) {
      failure = e.toString();
    }
    if (isShuttingDown) return;
    if (failure != null) {
      // The state here is the confirmation the dialog was opened from, which
      // carries the list it was opened over; the plain success state is only
      // current when the delete was reached some other way.
      final lastSuccess = entryState is CategoryDeletionConfirmationNeeded
          ? entryState.lastSuccessState
          : entryState;
      if (lastSuccess is CategoriesLoadSuccess) {
        emit(lastSuccess.copyWith(error: failure));
      }
    }
    add(LoadCategories());
  }

  Future<void> _onFilterCategoriesByType(
    FilterCategoriesByType event,
    Emitter<CategoriesState> emit,
  ) async {
    final currentState = state;
    if (currentState is CategoriesLoadSuccess) {
      emit(
        currentState.copyWith(getSelectedTypeFilter: () => event.categoryType),
      );
    }
  }

  void _onClearRecentlyDeletedCategory(
    ClearRecentlyDeletedCategory event,
    Emitter<CategoriesState> emit,
  ) {
    if (state is CategoriesLoadSuccess) {
      emit(
        (state as CategoriesLoadSuccess).copyWith(
          clearRecentlyDeletedCategories: true,
        ),
      );
    }
  }

  Future<void> _onUndoDeleteCategory(
    UndoDeleteCategory event,
    Emitter<CategoriesState> emit,
  ) async {
    final currentState = state;
    if (currentState is! CategoriesLoadSuccess) return;
    final deleted = currentState.recentlyDeletedCategories;
    if (deleted == null || deleted.isEmpty) return;

    // Clear flag immediately so UI hides snackbar
    emit(currentState.copyWith(clearRecentlyDeletedCategories: true));
    try {
      for (final category in deleted) {
        await _categoryRepository.addCategory(category);
      }
    } catch (e) {
      if (isShuttingDown) return;
      // A restore that threw used to reload and say nothing at all, so the
      // category simply never came back with no account of why.
      emit(
        currentState.copyWith(
          clearRecentlyDeletedCategories: true,
          error: e.toString(),
        ),
      );
    }
    if (isShuttingDown) return;
    add(LoadCategories());
  }
}
