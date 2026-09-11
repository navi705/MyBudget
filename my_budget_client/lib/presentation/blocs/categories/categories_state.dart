part of 'categories_bloc.dart';

abstract class CategoriesState extends Equatable {
  const CategoriesState();

  @override
  List<Object?> get props => [];
}

class CategoryDeletionConfirmationNeeded extends CategoriesState {
  /// The categories about to be removed: one row, or a whole selection.
  ///
  /// A selection used to skip this state entirely and delete every category in
  /// it outright, taking their transactions with them without ever asking.
  final List<Category> categoriesToDelete;
  final List<Category> allCategories;
  final CategoriesLoadSuccess lastSuccessState;

  const CategoryDeletionConfirmationNeeded({
    required this.categoriesToDelete,
    required this.allCategories,
    required this.lastSuccessState,
  });

  @override
  List<Object> get props => [
    categoriesToDelete,
    allCategories,
    lastSuccessState,
  ];
}

class CategoriesInitial extends CategoriesState {}

class CategoriesLoadInProgress extends CategoriesState {}

class CategoriesLoadSuccess extends CategoriesState {
  final List<CategoryWithTotal> categoriesWithTotals;
  final List<Category> allCategories;
  final bool hasReachedMax;
  final CategoryType? selectedTypeFilter;
  final CategoryFilters filters;
  final DateTime activeDate;
  final DateStep dateStep;
  final FilterMode filterMode;
  final DateTimeRange? activeDateRange;
  final String mainCurrencyCode;
  final List<CurrencyDesignation> currencyDesignations;
  final bool isSelectionModeActive;
  final Set<String> selectedCategoryIds;
  /// The categories the last delete removed, offered back through Undo.
  ///
  /// A list rather than one category because deleting a selection is the same
  /// action as deleting one row and gets the same Undo; the single field this
  /// replaced left bulk deletes with no way back.
  final List<Category>? recentlyDeletedCategories;

  /// Message for an operation that failed while the list itself is still
  /// usable, so the screen can report it without replacing the list.
  final String? error;

  const CategoriesLoadSuccess({
    this.categoriesWithTotals = const [],
    this.allCategories = const [],
    this.hasReachedMax = false,
    this.selectedTypeFilter,
    this.filters = const CategoryFilters(),
    required this.activeDate,
    this.dateStep = DateStep.month,
    this.filterMode = FilterMode.date,
    this.activeDateRange,
    this.mainCurrencyCode = 'EUR',
    this.currencyDesignations = const [],
    this.isSelectionModeActive = false,
    this.selectedCategoryIds = const {},
    this.recentlyDeletedCategories,
    this.error,
  });

  CategoriesLoadSuccess copyWith({
    List<CategoryWithTotal>? categoriesWithTotals,
    List<Category>? allCategories,
    bool? hasReachedMax,
    ValueGetter<CategoryType?>? getSelectedTypeFilter,
    CategoryFilters? filters,
    DateTime? activeDate,
    DateStep? dateStep,
    FilterMode? filterMode,
    DateTimeRange? activeDateRange,
    String? mainCurrencyCode,
    List<CurrencyDesignation>? currencyDesignations,
    bool? isSelectionModeActive,
    Set<String>? selectedCategoryIds,
    List<Category>? recentlyDeletedCategories,
    bool clearRecentlyDeletedCategories = false,
    String? error,
    bool clearError = false,
  }) {
    return CategoriesLoadSuccess(
      categoriesWithTotals: categoriesWithTotals ?? this.categoriesWithTotals,
      allCategories: allCategories ?? this.allCategories,
      hasReachedMax: hasReachedMax ?? this.hasReachedMax,
      selectedTypeFilter: getSelectedTypeFilter != null
          ? getSelectedTypeFilter()
          : selectedTypeFilter,
      filters: filters ?? this.filters,
      activeDate: activeDate ?? this.activeDate,
      dateStep: dateStep ?? this.dateStep,
      filterMode: filterMode ?? this.filterMode,
      activeDateRange: activeDateRange ?? this.activeDateRange,
      mainCurrencyCode: mainCurrencyCode ?? this.mainCurrencyCode,
      currencyDesignations: currencyDesignations ?? this.currencyDesignations,
      isSelectionModeActive:
          isSelectionModeActive ?? this.isSelectionModeActive,
      selectedCategoryIds: selectedCategoryIds ?? this.selectedCategoryIds,
      recentlyDeletedCategories: clearRecentlyDeletedCategories
          ? null
          : (recentlyDeletedCategories ?? this.recentlyDeletedCategories),
      // Without an explicit clear a message outlives the failure that set it,
      // and the next identical failure is indistinguishable from the stale one.
      error: clearError ? null : (error ?? this.error),
    );
  }

  @override
  List<Object?> get props => [
    categoriesWithTotals,
    allCategories,
    hasReachedMax,
    selectedTypeFilter,
    filters,
    activeDate,
    dateStep,
    filterMode,
    activeDateRange,
    mainCurrencyCode,
    currencyDesignations,
    isSelectionModeActive,
    selectedCategoryIds,
    recentlyDeletedCategories,
    error,
  ];
}

class CategoriesLoadFailure extends CategoriesState {}
