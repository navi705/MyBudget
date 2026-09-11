part of 'dashboard_bloc.dart';

abstract class DashboardState extends Equatable {
  const DashboardState();

  @override
  List<Object?> get props => [];
}

class DashboardInitial extends DashboardState {}

class DashboardLoadInProgress extends DashboardState {}

class DashboardLoadSuccess extends DashboardState {
  final List<Account> accounts;
  final List<Transaction> transactions;
  final List<Category> categories;
  final List<Style> styles;
  final List<Currency> availableCurrencies;

  // Dashboard parameters
  final int activeTabIndex;
  final DateTime selectedDay;
  final DateTime dateRangeStart;
  final DateTime dateRangeEnd;
  final DateStep dateStep;
  final String selectedCurrency;
  final bool isIncomeView;

  // Aggregated data
  final Map<String, double> dayBalances; // accountId -> balance for selectedDay
  final List<GroupedTransactionTotal> categoryTotals;
  final Map<String, double> categoryConvertedTotals;
  final Map<String, double>
  currencyBreakdown; // Added: Currency Code -> Value in Main Currency
  final Map<String, double>
  accountBreakdown; // Added: Account ID -> Value in Main Currency
  final Map<DateTime, double> dailyIncomes;
  final Map<DateTime, double> dailyExpenses;
  final Map<DateTime, double> dailyNetWorth;
  final Map<DateTime, Map<String, double>>
  dailyAccountBalances; // Added for per-account history

  final Map<String, CurrencyDesignation> currencyDesignations; // Added

  /// Currency codes that could not be converted to [selectedCurrency] with the
  /// exchange rates on hand. Their amounts are EXCLUDED from every aggregate
  /// above — net worth, breakdowns, income/expense — so while this is
  /// non-empty the figures shown are understated and the UI must say so.
  final Set<String> unconvertibleCurrencies;

  /// What the transactions of each month add up to, in [selectedCurrency],
  /// keyed on the first day of the month.
  ///
  /// The whole history, not the selected period: it is the series the Forecast
  /// tab fits its trend through, and a trend over one month is not a trend.
  /// Fetched only while that tab is open - it is a grouped scan of every
  /// transaction ever recorded - and the last answer is carried forward while
  /// the user is on another tab, so switching back shows figures rather than
  /// an empty chart.
  final Map<DateTime, double> monthlyNetFlows;

  /// Everything held today, priced in [selectedCurrency].
  ///
  /// Deliberately today's figure and not the selected period's: the forecast
  /// walks backwards from what the accounts screen says is there now, so that
  /// the two agree about the present before anyone argues about the future.
  final double currentNetWorth;

  DashboardLoadSuccess({
    this.accounts = const [],
    this.transactions = const [],
    this.categories = const [],
    this.styles = const [],
    this.activeTabIndex = 0,
    DateTime? selectedDay,
    DateTime? dateRangeStart,
    DateTime? dateRangeEnd,
    this.dateStep = DateStep.month,
    this.selectedCurrency = 'USD',
    this.isIncomeView = false,
    this.dayBalances = const {},
    this.categoryTotals = const [],
    this.categoryConvertedTotals = const {},
    this.currencyBreakdown = const {}, // Added
    this.accountBreakdown = const {}, // Added
    this.dailyIncomes = const {},
    this.dailyExpenses = const {},
    this.dailyNetWorth = const {},
    this.dailyAccountBalances = const {}, // Added
    this.availableCurrencies = const [],
    this.currencyDesignations = const {}, // Added
    this.unconvertibleCurrencies = const {},
    this.monthlyNetFlows = const {},
    this.currentNetWorth = 0,
  }) : selectedDay = selectedDay ?? DateTime.now(),
       dateRangeStart =
           dateRangeStart ?? DateTime.now().subtract(const Duration(days: 30)),
       dateRangeEnd = dateRangeEnd ?? DateTime.now();

  DashboardLoadSuccess copyWith({
    List<Account>? accounts,
    List<Transaction>? transactions,
    List<Category>? categories,
    List<Style>? styles,
    int? activeTabIndex,
    DateTime? selectedDay,
    DateTime? dateRangeStart,
    DateTime? dateRangeEnd,
    DateStep? dateStep,
    String? selectedCurrency,
    bool? isIncomeView,
    Map<String, double>? dayBalances,
    List<GroupedTransactionTotal>? categoryTotals,
    Map<String, double>? categoryConvertedTotals,
    Map<String, double>? currencyBreakdown, // Added
    Map<String, double>? accountBreakdown, // Added
    Map<DateTime, double>? dailyIncomes,
    Map<DateTime, double>? dailyExpenses,
    Map<DateTime, double>? dailyNetWorth,
    Map<DateTime, Map<String, double>>? dailyAccountBalances, // Added
    List<Currency>? availableCurrencies,
    Map<String, CurrencyDesignation>? currencyDesignations, // Added
    Set<String>? unconvertibleCurrencies,
    Map<DateTime, double>? monthlyNetFlows,
    double? currentNetWorth,
  }) {
    return DashboardLoadSuccess(
      accounts: accounts ?? this.accounts,
      transactions: transactions ?? this.transactions,
      categories: categories ?? this.categories,
      styles: styles ?? this.styles,
      activeTabIndex: activeTabIndex ?? this.activeTabIndex,
      selectedDay: selectedDay ?? this.selectedDay,
      dateRangeStart: dateRangeStart ?? this.dateRangeStart,
      dateRangeEnd: dateRangeEnd ?? this.dateRangeEnd,
      dateStep: dateStep ?? this.dateStep,
      selectedCurrency: selectedCurrency ?? this.selectedCurrency,
      isIncomeView: isIncomeView ?? this.isIncomeView,
      dayBalances: dayBalances ?? this.dayBalances,
      categoryTotals: categoryTotals ?? this.categoryTotals,
      categoryConvertedTotals:
          categoryConvertedTotals ?? this.categoryConvertedTotals,
      currencyBreakdown: currencyBreakdown ?? this.currencyBreakdown, // Added
      accountBreakdown: accountBreakdown ?? this.accountBreakdown, // Added
      dailyIncomes: dailyIncomes ?? this.dailyIncomes,
      dailyExpenses: dailyExpenses ?? this.dailyExpenses,
      dailyNetWorth: dailyNetWorth ?? this.dailyNetWorth,
      dailyAccountBalances:
          dailyAccountBalances ?? this.dailyAccountBalances, // Added
      availableCurrencies: availableCurrencies ?? this.availableCurrencies,
      currencyDesignations:
          currencyDesignations ?? this.currencyDesignations, // Added
      unconvertibleCurrencies:
          unconvertibleCurrencies ?? this.unconvertibleCurrencies,
      monthlyNetFlows: monthlyNetFlows ?? this.monthlyNetFlows,
      currentNetWorth: currentNetWorth ?? this.currentNetWorth,
    );
  }

  @override
  List<Object?> get props => [
    accounts,
    transactions,
    categories,
    styles,
    activeTabIndex,
    selectedDay,
    dateRangeStart,
    dateRangeEnd,
    dateStep,
    selectedCurrency,
    isIncomeView,
    dayBalances,
    categoryTotals,
    categoryConvertedTotals,
    currencyBreakdown, // Added
    accountBreakdown, // Added
    dailyIncomes,
    dailyExpenses,
    dailyNetWorth,
    dailyAccountBalances, // Added
    availableCurrencies,
    currencyDesignations, // Added
    unconvertibleCurrencies,
    monthlyNetFlows,
    currentNetWorth,
  ];
}

class DashboardLoadFailure extends DashboardState {}
