import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:my_budget_client/domain/entities/account.dart';
import 'package:my_budget_client/domain/entities/account_type.dart';
import 'package:my_budget_client/presentation/blocs/accounts/accounts_bloc.dart';
import 'package:my_budget_client/core/extensions/context_extensions.dart';
// Both bloc libraries export ToggleSelectionMode, ClearSelection,
// ActiveDateChanged and DatePeriodNavigated, and every use of those names on
// this screen belongs to the accounts bloc.
import 'package:my_budget_client/presentation/blocs/categories/categories_bloc.dart'
    show CategoriesBloc, CategoriesLoadSuccess, CategoriesState;
import 'package:my_budget_client/presentation/blocs/currency/currency_bloc.dart';
import 'package:my_budget_client/presentation/blocs/currency_converter/currency_converter_bloc.dart';
import 'package:my_budget_client/presentation/blocs/styles/styles_bloc.dart';
// Only the two events this screen sends to the history: the rest of that
// library repeats names the accounts bloc also exports.
import 'package:my_budget_client/presentation/blocs/transactions/transactions_bloc.dart'
    show ActiveDateRangeChanged, NonDateFiltersChanged, TransactionsBloc;
import 'package:my_budget_client/domain/repositories/transaction_repository.dart'
    show TransactionFilters;
import 'package:my_budget_client/presentation/routes/app_routes.dart';
import 'package:my_budget_client/presentation/screens/categories_screen.dart'
    show AddEditCategoryDialog;
import 'package:my_budget_client/presentation/widgets/account_filter_dialog.dart';
import 'package:my_budget_client/presentation/widgets/account_list_item.dart';
import 'package:my_budget_client/presentation/widgets/add_account_dialog.dart';
import 'package:my_budget_client/presentation/widgets/delete_account_dialog.dart';
import 'package:my_budget_client/presentation/widgets/calendar_step_picker.dart';
import 'package:my_budget_client/presentation/widgets/generic/generic_filter_app_bar.dart';
import 'package:my_budget_client/core/enums/filter_enums.dart';
import 'package:my_budget_client/presentation/widgets/total_balance_summary_widget.dart';
import 'package:my_budget_client/presentation/widgets/multi_level_tooltip.dart';
import 'package:my_budget_client/presentation/widgets/screen_shortcuts.dart';
import 'package:my_budget_client/presentation/widgets/generic/app_state_view.dart';
import 'package:my_budget_client/presentation/widgets/generic/bloc_refresh_indicator.dart';
import 'package:my_budget_client/core/theme/pane_layout.dart';
import 'package:my_budget_client/core/utils/dialog_utils.dart';

/// Height of the dead strip the accounts list keeps below its content.
///
/// It is not padding: it is the hit target that carries the screen's
/// "add account" right-click / long-press menu, so it has to be a real box a
/// pointer can land on. It has been 200dp since before this workstream, and it
/// is named here because `list_screens_layout_test.dart` has to state the
/// scroll extent an *empty* accounts list is expected to have — otherwise the
/// only honest assertion is a bare `200`, which drifts the moment this changes.
const double kAccountsEmptyAreaTargetHeight = 200.0;

// ---------------------------------------------------------------------------
// `buildWhen` predicates.
//
// This screen had four unguarded `BlocBuilder<AccountsBloc, AccountsState>`,
// so all four re-ran for every state the bloc emitted — and one tap on a date
// chevron emits about three times (the date moves, then the balances land,
// then the previous-period figures do). Twelve builder runs, each redoing
// linear scans and currency arithmetic, for one gesture.
//
// A `buildWhen` that misses a field its builder displays is a stale-UI bug, so
// each predicate below is derived from what that builder actually reads —
// including the fields it captures into a callback, because a captured state
// is as stale as the build that captured it. Everything is compared with `==`,
// which for the collection fields is reference identity: `AccountsLoadSuccess.
// copyWith` carries the same instance through when a field is not replaced, so
// identity is exactly "this emit did not touch it".
// ---------------------------------------------------------------------------

/// True when anything either app bar draws has changed.
///
/// Deliberately blind to every balance, income and expense map: the bars show
/// none of them, and those are the fields a date change actually rewrites.
bool _appBarInputsChanged(AccountsState previous, AccountsState current) {
  if (previous is! AccountsLoadSuccess || current is! AccountsLoadSuccess) {
    // Every state but the loaded one draws the same bare title bar.
    return previous.runtimeType != current.runtimeType;
  }
  return
  // Which of the two bars is on screen, and what the selection one says.
  previous.isSelectionModeActive != current.isSelectionModeActive ||
      previous.selectedAccountIds != current.selectedAccountIds ||
      // _isAllSelected weighs the selection against the row count, and
      // _changeTypeOfSelection is handed the account types off the state the
      // bar captured.
      previous.accounts.length != current.accounts.length ||
      previous.accountTypes != current.accountTypes ||
      // The date bar: its label, the calendar sheet it opens, its sort glyph,
      // the filters it hands the filter dialog, and its counter.
      previous.activeDate != current.activeDate ||
      previous.dateStep != current.dateStep ||
      previous.sortAscending != current.sortAscending ||
      previous.filters != current.filters ||
      previous.totalCount != current.totalCount;
}

/// True when anything [TotalBalanceSummaryWidget] adds up has changed.
///
/// Not `historicalBalances`: the summary's nominal figures come from
/// `account.balance` on the accounts themselves, and its other three come from
/// the override maps named below. Not `accountRealExpenses` either — the
/// expense column deliberately hides its real figure.
bool _summaryInputsChanged(AccountsState previous, AccountsState current) {
  if (previous is! AccountsLoadSuccess || current is! AccountsLoadSuccess) {
    return previous.runtimeType != current.runtimeType;
  }
  return previous.accounts != current.accounts ||
      // Every total is priced as of this date.
      previous.activeDate != current.activeDate ||
      previous.realBalances != current.realBalances ||
      previous.previousPeriodBalances != current.previousPeriodBalances ||
      previous.previousPeriodRealBalances !=
          current.previousPeriodRealBalances ||
      previous.accountIncomes != current.accountIncomes ||
      previous.accountRealIncomes != current.accountRealIncomes ||
      previous.previousAccountIncomes != current.previousAccountIncomes ||
      previous.previousAccountRealIncomes !=
          current.previousAccountRealIncomes ||
      previous.accountExpenses != current.accountExpenses ||
      previous.previousAccountExpenses != current.previousAccountExpenses;
}

/// True when anything an account row shows — or its context menu reads — has
/// changed.
///
/// This is the widest of the three, because a row displays nearly every
/// per-account map on the state. What it leaves out is the whole point:
/// `filters`, `sortAscending`, `totalCount`, `dateStep` and `activeDate` are
/// the date bar's business, and `error`/`recentlyDeletedAccount` are already
/// handled by the two `BlocListener`s above the list.
bool _accountRowsInputsChanged(AccountsState previous, AccountsState current) {
  if (previous is! AccountsLoadSuccess || current is! AccountsLoadSuccess) {
    // The spinner, the empty state, the error view and the loaded list are
    // four different subtrees, so any change of state class rebuilds.
    return previous.runtimeType != current.runtimeType;
  }
  return previous.accounts != current.accounts ||
      previous.hasReachedMax != current.hasReachedMax ||
      previous.isHistorical != current.isHistorical ||
      previous.historicalBalances != current.historicalBalances ||
      previous.isSelectionModeActive != current.isSelectionModeActive ||
      previous.selectedAccountIds != current.selectedAccountIds ||
      previous.assetStats != current.assetStats ||
      previous.realBalances != current.realBalances ||
      previous.inflationLosses != current.inflationLosses ||
      previous.accountIncomes != current.accountIncomes ||
      previous.accountExpenses != current.accountExpenses ||
      previous.accountRealIncomes != current.accountRealIncomes ||
      previous.accountRealExpenses != current.accountRealExpenses ||
      previous.previousPeriodBalances != current.previousPeriodBalances ||
      previous.previousPeriodRealBalances !=
          current.previousPeriodRealBalances ||
      previous.previousAccountIncomes != current.previousAccountIncomes ||
      previous.previousAccountExpenses != current.previousAccountExpenses ||
      previous.previousAccountRealIncomes !=
          current.previousAccountRealIncomes ||
      previous.previousAccountRealExpenses !=
          current.previousAccountRealExpenses ||
      // Not drawn, but captured: _showContextMenu is handed this state and
      // reads the account types for its change-type dialog and the unfiltered
      // transferable count for its transfer guard.
      previous.accountTypes != current.accountTypes ||
      previous.unfilteredTransferableAccountCount !=
          current.unfilteredTransferableAccountCount;
}

class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    // Only from a cold state: the shell route remounts this screen on every
    // tab switch, and the bloc watches both the accounts and the transactions
    // tables, so a list it already holds is current.
    final bloc = context.read<AccountsBloc>();
    if (bloc.state is AccountsInitial || bloc.state is AccountsLoadFailure) {
      bloc.add(LoadAccounts());
    }
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_isBottom) {
      context.read<AccountsBloc>().add(LoadMoreAccounts());
    }
  }

  bool get _isBottom {
    if (!_scrollController.hasClients) return false;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.offset;
    // Load more when we are at 90% of the screen
    return currentScroll >= (maxScroll * 0.9);
  }

  void _showDeleteConfirmationDialog(
    BuildContext context,
    AccountsBloc bloc,
    List<String> accountIds,
  ) {
    final state = bloc.state;
    if (state is! AccountsLoadSuccess) return;

    // The selection is a set of ids and the list is a snapshot of the rows: a
    // pull that removes an account leaves the selection pointing at it, and
    // there is then nothing to confirm the deletion of.
    final accounts = accountIds
        .map((id) => state.accounts.firstWhereOrNull((a) => a.id == id))
        .nonNulls
        .toList();
    if (accounts.isEmpty) return;

    // One account or twenty, the same dialog: a selection used to get a bare
    // "everything goes" confirmation, with the offer to move the transactions
    // somewhere reserved for deleting a single account.
    DialogUtils.showAppDialog(
      context: context,
      resizeToAvoidBottomInset: false,
      child: DeleteAccountDialog(
        accountsToDelete: accounts,
        allAccounts: state.accounts,
      ),
    );
  }

  void _showChangeAccountTypeDialog(
    BuildContext context,
    AccountsBloc bloc,
    List<String> accountIds,
    List<AccountType> accountTypes,
  ) {
    final l10n = context.l10n;

    // Nothing to change the accounts to, and reading the first of an empty
    // list crashed the menu item rather than the dropdown coming up bare.
    final firstTypeId = accountTypes.firstOrNull?.id;
    if (firstTypeId == null) return;

    String? selectedTypeId = firstTypeId;
    DialogUtils.showAppDialog(
      context: context,
      resizeToAvoidBottomInset: false,
      child: StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: Text(l10n.changeAccountTypeTitle),
            content: DropdownButton<String>(
              value: selectedTypeId,
              // Without isExpanded the selected item is an inflexible row child
              // laid out unbounded, so any type name wider than the dialog's
              // content box overflows instead of ellipsizing.
              isExpanded: true,
              onChanged: (newValue) {
                setState(() {
                  selectedTypeId = newValue;
                });
              },
              items: accountTypes
                  .map(
                    (type) => DropdownMenuItem(
                      value: type.id,
                      child: Text(type.name, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
            ),
            actions: [
              TextButton(
                child: Text(l10n.cancelButton),
                onPressed: () => Navigator.of(context).pop(),
              ),
              TextButton(
                child: Text(l10n.changeButton),
                onPressed: () {
                  if (selectedTypeId != null) {
                    bloc.add(
                      UpdateAccountTypeForMultipleAccounts(
                        accountIds,
                        selectedTypeId!,
                      ),
                    );
                  }
                  Navigator.of(context).pop();
                },
              ),
            ],
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // The selection bar's four actions.
  //
  // One body each, shared by the buttons on [_SelectionAppBar] and by the four
  // hot keys the settings screen has always advertised for them
  // (`accounts_selection_close`, `_all`, `_delete`, `_change_type`). Those ids
  // appeared in no `actions` map at all until now, so a key bound to any of
  // them did nothing; a hotkey that re-implemented its button instead of
  // calling it would simply be free to drift away from it later.
  // ---------------------------------------------------------------------------

  void _closeSelection(AccountsBloc bloc) =>
      bloc.add(const ToggleSelectionMode(false));

  void _toggleSelectAll(AccountsBloc bloc, AccountsLoadSuccess state) =>
      bloc.add(_isAllSelected(state) ? ClearSelection() : SelectAllAccounts());

  void _deleteSelection(
    BuildContext context,
    AccountsBloc bloc,
    AccountsLoadSuccess state,
  ) => _showDeleteConfirmationDialog(
    context,
    bloc,
    state.selectedAccountIds.toList(),
  );

  void _changeTypeOfSelection(
    BuildContext context,
    AccountsBloc bloc,
    AccountsLoadSuccess state,
  ) => _showChangeAccountTypeDialog(
    context,
    bloc,
    state.selectedAccountIds.toList(),
    state.accountTypes,
  );

  /// Runs one of the four actions above on behalf of a hot key - or does
  /// nothing at all.
  ///
  /// The hot keys screen offers these ids unconditionally and a bound key stays
  /// live for as long as this screen is, while the buttons they copy only exist
  /// on the selection app bar - and delete and change-type only once something
  /// is actually selected. `AccountsBloc` empties the selection whenever
  /// selection mode goes off, so delete and change-type would find nothing to
  /// act on anyway; select-all is the one that needs this, because off the
  /// selection bar it would otherwise fill a selection with no bar to show it.
  /// The guards here are exactly the buttons' own visibility conditions, no
  /// more and no less: the key should do what the mouse can do.
  ///
  /// The state is read here rather than captured: the `actions` map is built
  /// once, above the builder that follows the selection, so a closed-over state
  /// would be whatever happened to be selected when the screen was last built.
  void _runSelectionAction(
    void Function(AccountsBloc bloc, AccountsLoadSuccess state) action, {
    bool requiresSelection = false,
  }) {
    final bloc = context.read<AccountsBloc>();
    final state = bloc.state;
    if (state is! AccountsLoadSuccess || !state.isSelectionModeActive) return;
    if (requiresSelection && state.selectedAccountIds.isEmpty) return;
    action(bloc, state);
  }

  /// Runs one of the date app bar's three view controls on behalf of a hot key.
  ///
  /// Unlike [_runSelectionAction] there is nothing to guard beyond the state
  /// being loaded at all: the date, sort and filter buttons are on screen
  /// whenever the accounts are, so the key should be too.
  void _runViewAction(
    void Function(AccountsBloc bloc, AccountsLoadSuccess state) action,
  ) {
    final bloc = context.read<AccountsBloc>();
    final state = bloc.state;
    if (state is! AccountsLoadSuccess) return;
    action(bloc, state);
  }

  /// Opens the history on one account's rows, over the whole of its life.
  ///
  /// A balance is a claim about a list of transactions, and until now this
  /// screen made the claim without offering the list: tapping a row opened the
  /// account's settings, and reaching its rows meant knowing that the history's
  /// filter dialog has an account picker in it - and then that the period bar
  /// above it hides everything outside the current month, which is where a
  /// figure inherited from years of imports is not.
  ///
  /// So both are set: the account, and a range wide enough to hold every date
  /// this app will accept in the first place (the transaction form's own date
  /// picker runs 2000 to 2100). What the balance is made of is then simply the
  /// list on screen.
  void _openAccountTransactions(BuildContext context, Account account) {
    final id = account.id;
    if (id == null) return;

    context.read<TransactionsBloc>()
      ..add(NonDateFiltersChanged(TransactionFilters(accountId: [id])))
      ..add(
        ActiveDateRangeChanged(
          DateTimeRange(start: DateTime(2000), end: DateTime(2100)),
        ),
      );
    context.go(AppRoutes.transactions);
  }

  /// Account creation, reached from the button, the hotkey, the empty-area menu
  /// and from any entry point refused for want of an account.
  ///
  /// The dialog goes onto the root navigator, so it is a sibling of this screen
  /// rather than a descendant: it has to be handed the blocs itself.
  void _showAddAccountDialog(BuildContext context) {
    DialogUtils.showAppDialog(
      context: context,
      resizeToAvoidBottomInset: false,
      child: MultiBlocProvider(
        providers: [
          BlocProvider.value(value: context.read<AccountsBloc>()),
          BlocProvider.value(value: context.read<CurrencyBloc>()),
          BlocProvider.value(value: context.read<StylesBloc>()),
        ],
        child: const AddAccountDialog(),
      ),
    );
  }

  /// The accounts a transfer can actually use.
  ///
  /// Both account fields on the transfer form drop asset accounts, so a wallet
  /// plus a gold holding is still only one usable account and the form's second
  /// picker would have nothing in it.
  ///
  /// Counted over every account, not over `state.accounts`: that list is the
  /// grid's page *after* the type/currency/name filter, while the form's
  /// pickers are fed from the whole table. Reading the filtered list refused a
  /// transfer between two perfectly good accounts as soon as a filter hid one
  /// of them.
  static int _transferableAccountCount(AccountsLoadSuccess state) =>
      state.unfilteredTransferableAccountCount;

  /// True once the categories have actually loaded and there are none.
  ///
  /// Read from the categories bloc rather than from the account state's own
  /// snapshot so that a category created from the refusal below is visible
  /// immediately; every state other than [CategoriesLoadSuccess] reports an
  /// empty list while still loading, and refusing on those would refuse a tap
  /// the app simply has no answer for yet.
  static bool _hasNoCategories(CategoriesState state) =>
      state is CategoriesLoadSuccess && state.allCategories.isEmpty;

  /// Says a transfer needs another account, and offers to create it.
  void _refuseWithoutSecondAccount(BuildContext context) {
    final l10n = context.l10n;

    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.addAccountBeforeTransactionDescription),
          action: SnackBarAction(
            label: l10n.accountsAddTooltip,
            // The SnackBar outlives the row whose menu was used, so the screen's
            // own context is what opens the dialog.
            onPressed: () {
              if (!mounted) return;
              _showAddAccountDialog(this.context);
            },
          ),
        ),
      );
  }

  /// Says an income or expense needs a category, and offers to create one.
  ///
  /// Category is required on the non-transfer form and its picker reads the
  /// same empty list, so the form would open and never save.
  void _refuseWithoutCategory(BuildContext context) {
    final l10n = context.l10n;

    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.noCategoriesCreated),
          action: SnackBarAction(
            label: l10n.addCategoryTooltip,
            onPressed: () {
              // The SnackBar outlives the row whose menu was used, so the
              // screen's own context is what opens the dialog.
              if (!mounted) return;
              DialogUtils.showAppDialog(
                context: this.context,
                resizeToAvoidBottomInset: false,
                child: MultiBlocProvider(
                  providers: [
                    BlocProvider.value(
                      value: this.context.read<CategoriesBloc>(),
                    ),
                    BlocProvider.value(value: this.context.read<StylesBloc>()),
                  ],
                  // Nothing to parent onto: this only runs when the list of
                  // categories is empty.
                  child: const AddEditCategoryDialog(allCategories: []),
                ),
              );
            },
          ),
        ),
      );
  }

  void _showContextMenu(
    BuildContext context,
    Offset position,
    Account account,
    AccountsLoadSuccess state,
  ) async {
    final bloc = context.read<AccountsBloc>();
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    final l10n = context.l10n;
    final isSelected = state.selectedAccountIds.contains(account.id);

    final value = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTRB(position.dx, position.dy, position.dx, position.dy),
        Offset.zero & overlay.size,
      ),
      items: <PopupMenuEntry<String>>[
        PopupMenuItem(
          value: 'select',
          child: Text(
            isSelected ? l10n.contextMenuDeselect : l10n.contextMenuSelect,
          ),
        ),
        PopupMenuItem(
          value: 'select_all',
          child: Text(l10n.contextMenuSelectAll),
        ),
        if (state.selectedAccountIds.isNotEmpty)
          PopupMenuItem(
            value: 'deselect_all',
            child: Text(l10n.contextMenuDeselectAll),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'show_transactions',
          child: Text(l10n.contextMenuShowTransactions),
        ),
        PopupMenuItem(
          value: 'add_transaction',
          child: Text(l10n.contextMenuAddTransaction),
        ),
        // Transfers move cash between cash accounts. Asset accounts hold a
        // quantity of something, not a balance to move, and the form knows it:
        // asked to transfer from one it drops transfer mode and opens the
        // Buy/Sell form instead - a different screen than the menu named.
        if (account.assetId == null)
          PopupMenuItem(
            value: 'transfer',
            child: Text(l10n.contextMenuTransfer),
          ),
        PopupMenuItem(value: 'edit', child: Text(l10n.contextMenuEdit)),
        PopupMenuItem(
          value: 'change_type',
          child: Text(l10n.contextMenuChangeType),
        ),
        PopupMenuItem(value: 'delete', child: Text(l10n.contextMenuDelete)),
      ],
    );

    if (!context.mounted || value == null) return;
    final selectedIds = state.selectedAccountIds.toList();

    if (value == 'select') {
      if (!bloc.state.isSelectionModeActive) {
        bloc.add(const ToggleSelectionMode(true));
      }
      bloc.add(ToggleAccountSelection(account.id!));
    } else if (value == 'select_all') {
      if (!bloc.state.isSelectionModeActive) {
        bloc.add(const ToggleSelectionMode(true));
      }
      bloc.add(SelectAllAccounts());
    } else if (value == 'deselect_all') {
      bloc.add(ClearSelection());
    } else if (value == 'show_transactions') {
      _openAccountTransactions(context, account);
    } else if (value == 'add_transaction') {
      // The account comes from the row that was right-clicked, but an income or
      // an expense also needs a category to be saved.
      if (_hasNoCategories(context.read<CategoriesBloc>().state)) {
        _refuseWithoutCategory(context);
        return;
      }
      context.push(
        AppRoutes.addEditTransaction,
        extra: {'accountId': account.id},
      );
    } else if (value == 'transfer') {
      // A transfer moves money between two accounts. With only this one the
      // form's second picker is empty and the required field can never be
      // filled, so the form opens and Back is the only way out.
      if (_transferableAccountCount(state) < 2) {
        _refuseWithoutSecondAccount(context);
        return;
      }
      context.push(
        AppRoutes.addEditTransaction,
        extra: {'accountId': account.id, 'isTransfer': true},
      );
    } else if (value == 'edit') {
      context.push(AppRoutes.editAccount, extra: account);
    } else if (value == 'delete') {
      _showDeleteConfirmationDialog(
        context,
        bloc,
        isSelected ? selectedIds : [account.id!],
      );
    } else if (value == 'change_type') {
      _showChangeAccountTypeDialog(
        context,
        bloc,
        isSelected ? selectedIds : [account.id!],
        state.accountTypes,
      );
    }
  }

  void _showEmptyAreaContextMenu(BuildContext context, Offset position) async {
    final l10n = context.l10n;
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;

    final value = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTRB(position.dx, position.dy, position.dx, position.dy),
        Offset.zero & overlay.size,
      ),
      items: <PopupMenuEntry<String>>[
        PopupMenuItem(
          value: 'add_account',
          child: Row(
            children: [
              const Icon(Icons.add),
              const SizedBox(width: 8),
              Flexible(child: Text(l10n.addAccountDescription)),
            ],
          ),
        ),
      ],
    );

    if (!context.mounted || value == null) return;

    if (value == 'add_account') {
      _showAddAccountDialog(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    final bloc = context.read<AccountsBloc>();

    return ScreenShortcuts(
      actions: {
        'add_action': () => _showAddAccountDialog(context),
        'prev_period': () =>
            context.read<AccountsBloc>().add(const DatePeriodNavigated(-1)),
        'next_period': () =>
            context.read<AccountsBloc>().add(const DatePeriodNavigated(1)),

        // The same four bodies the selection app bar's buttons run, guarded on
        // the bar being on screen at all - see [_runSelectionAction].
        'accounts_selection_close': () =>
            _runSelectionAction((bloc, _) => _closeSelection(bloc)),
        'accounts_selection_all': () => _runSelectionAction(_toggleSelectAll),
        // Delete and change-type additionally need something selected: their
        // buttons are absent at zero, so a key that opened their dialogs on an
        // empty selection would offer an action the app bar never does.
        'accounts_selection_delete': () => _runSelectionAction(
          (bloc, state) => _deleteSelection(context, bloc, state),
          requiresSelection: true,
        ),
        'accounts_selection_change_type': () => _runSelectionAction(
          (bloc, state) => _changeTypeOfSelection(context, bloc, state),
          requiresSelection: true,
        ),

        // The date app bar's own three controls. Their ids are screen-agnostic,
        // like prev_period and add_action above: every list screen carries the
        // same three buttons, and only the focused screen's ScreenShortcuts
        // sees the key event.
        'pick_date': () =>
            _runViewAction((_, state) => _showAccountsCalendar(context, state)),
        'sort_order': () => _runViewAction(_toggleAccountsSort),
        'filter_action': () => _runViewAction(
          (_, state) => showAccountFilterDialog(context, state.filters),
        ),
      },
      child: Scaffold(
        appBar: PreferredSize(
          // The pane, not the window. The rail and its divider take ~73dp off
          // the left, so a 660dp window hands this screen a ~590dp pane: read
          // from MediaQuery it built the two-line mobile bar's height for a
          // desktop bar, and vice versa across the whole 600-742dp band.
          preferredSize: Size.fromHeight(
            context.isCompactPane ? kToolbarHeight * 1.8 : kToolbarHeight,
          ),
          child: BlocBuilder<AccountsBloc, AccountsState>(
            // Watches: which bar is on screen, the selection, the row count and
            // account types it captures, and the date bar's date/step/sort/
            // filters/total. See [_appBarInputsChanged].
            buildWhen: _appBarInputsChanged,
            builder: (context, state) {
              if (state is! AccountsLoadSuccess) {
                return AppBar(title: Text(l10n.accountsAppBarTitle));
              }

              if (state.isSelectionModeActive) {
                return _SelectionAppBar(
                  state: state,
                  onClose: () => _closeSelection(bloc),
                  onSelectAll: () => _toggleSelectAll(bloc, state),
                  onDelete: () => _deleteSelection(context, bloc, state),
                  onChangeType: () =>
                      _changeTypeOfSelection(context, bloc, state),
                );
              }

              return _AccountsDateAppBar(state: state);
            },
          ),
        ),

        body: BlocListener<AccountsBloc, AccountsState>(
          listenWhen: (previous, current) {
            // A failed add, edit, delete or undo used to be a `debugPrint` and
            // nothing else: the dialog closed, the list came back unchanged,
            // and the screen looked exactly like a success.
            if (current.error != null && current.error != previous.error) {
              return true;
            }
            final changed =
                previous.recentlyDeletedAccounts !=
                current.recentlyDeletedAccounts;
            final isNowNotEmpty =
                current.recentlyDeletedAccounts?.isNotEmpty ?? false;
            return changed && isNowNotEmpty;
          },
          listener: (context, state) {
            final error = state.error;
            if (error != null) {
              ScaffoldMessenger.of(context)
                ..removeCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(content: Text(l10n.importErrorLabel(error))),
                );
              return;
            }
            final recentlyDeleted = state.recentlyDeletedAccounts;
            if (recentlyDeleted != null && recentlyDeleted.isNotEmpty) {
              final scaffoldMessenger = ScaffoldMessenger.of(context);
              scaffoldMessenger.removeCurrentSnackBar();

              scaffoldMessenger
                  .showSnackBar(
                    SnackBar(
                      showCloseIcon: true,
                      duration: const Duration(seconds: 4),
                      content: Text(
                        l10n.itemDeletedMessage(
                          recentlyDeleted.length == 1
                              ? recentlyDeleted.single.name
                              : l10n.selectedCountLabel(
                                  recentlyDeleted.length.toString(),
                                ),
                        ),
                      ),
                      action: SnackBarAction(
                        label: l10n.undoButton,
                        onPressed: () {
                          context.read<AccountsBloc>().add(UndoDeleteAccount());
                        },
                      ),
                    ),
                  )
                  .closed
                  .then((reason) {
                    // Clear state on ANY reason except action (action clears it in Bloc itself)
                    if (context.mounted &&
                        reason != SnackBarClosedReason.action) {
                      context.read<AccountsBloc>().add(
                        const ClearRecentlyDeletedAccount(),
                      );
                    }
                  });
            }
          },

          child: BlocListener<AccountsBloc, AccountsState>(
            listenWhen: (previous, current) {
              return previous is AccountsLoadSuccess &&
                  current is AccountsLoadSuccess &&
                  previous.activeDate != current.activeDate;
            },
            listener: (context, state) {
              if (state is AccountsLoadSuccess) {
                context.read<CurrencyConverterBloc>().add(
                  DateChanged(state.activeDate),
                );
              }
            },
            // Nothing capped this column, so a 1440px window stretched every
            // account card to 1408px around ~300px of content and left the
            // row's own menu button ~1300px from the account name it acts on.
            // Same measure and same Center/ConstrainedBox pattern as
            // settings_screen.dart.
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kContentMaxWidth),
                child: BlocRefreshIndicator<AccountsBloc, AccountsState>(
                  onRefresh: () =>
                      context.read<AccountsBloc>().add(LoadAccounts()),
                  isDone: (state) =>
                      state is AccountsLoadSuccess ||
                      state is AccountsLoadFailure,
                  child: CustomScrollView(
                    controller: _scrollController,
                    // Always scrollable, so a list of two accounts can still be
                    // pulled: with the default physics a list shorter than the
                    // viewport swallows the drag and the gesture does nothing.
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: BlocBuilder<AccountsBloc, AccountsState>(
                          // Watches: the accounts, the active date the totals are
                          // priced at, and the six per-account maps the summary's
                          // balance, income and expense columns sum. See
                          // [_summaryInputsChanged].
                          buildWhen: _summaryInputsChanged,
                          builder: (context, accountsState) {
                            return BlocBuilder<
                              CurrencyConverterBloc,
                              CurrencyConverterState
                            >(
                              // Watches: the loaded converter. Every other state
                              // draws the same empty box, so a reload's
                              // Initial -> InProgress -> Initial churn is not
                              // worth rebuilding the summary for.
                              buildWhen: (previous, current) =>
                                  previous is CurrencyConverterLoadSuccess ||
                                  current is CurrencyConverterLoadSuccess,
                              builder: (context, converterState) {
                                if (accountsState is AccountsLoadSuccess &&
                                    converterState
                                        is CurrencyConverterLoadSuccess) {
                                  return TotalBalanceSummaryWidget(
                                    accountsState: accountsState,
                                    converterState: converterState,
                                  );
                                }
                                return const SizedBox.shrink();
                              },
                            );
                          },
                        ),
                      ),
                      BlocBuilder<AccountsBloc, AccountsState>(
                        // Watches: everything a row draws (the accounts, the
                        // balance/income/expense maps, the asset stats, the
                        // selection) plus the account types and transferable
                        // count its context menu reads off the captured state.
                        // See [_accountRowsInputsChanged].
                        buildWhen: _accountRowsInputsChanged,
                        builder: (context, state) {
                          if (state is AccountsLoadInProgress) {
                            return const SliverFillRemaining(
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }

                          if (state is AccountsLoadSuccess) {
                            final filteredAccounts = state.accounts;

                            if (filteredAccounts.isEmpty) {
                              // The other list screens answer an empty list with
                              // an icon above the message; a bare line of text on
                              // an otherwise black phone screen reads as a screen
                              // that failed to load rather than one with nothing
                              // in it yet.
                              return SliverFillRemaining(
                                child: AppStateView.empty(
                                  message: l10n.accountsEmptyState,
                                  icon: Icons.account_balance_wallet_outlined,
                                ),
                              );
                            }

                            // Room for the FAB floating over the last row. This
                            // was the one list screen that never reserved it:
                            // transactions, categories and manage-styles all pad
                            // their scroll view by `kFabScrollBottomInset`, so
                            // scrolled to the end the last account card sat
                            // underneath the add button and its `⋮` menu could
                            // not be reached. `SliverPadding` is the sliver-side
                            // equivalent of the `ListView.padding` the others
                            // use — it goes on the list, not on the whole
                            // CustomScrollView, so the empty, loading and error
                            // states keep filling the viewport exactly.
                            // Row position by account id, built the first time
                            // Flutter asks — which is only when it is trying to
                            // re-locate a keyed child it already has, so a list
                            // that is merely rebuilt in place never pays for it.
                            Map<String, int>? rowIndexById;

                            return SliverPadding(
                              padding: const EdgeInsets.only(
                                bottom: kFabScrollBottomInset,
                              ),
                              sliver: SliverList(
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    if (index >= filteredAccounts.length) {
                                      return const Center(
                                        key: ValueKey('accounts-loading-tail'),
                                        child: Padding(
                                          padding: EdgeInsets.all(16.0),
                                          child: CircularProgressIndicator(),
                                        ),
                                      );
                                    }

                                    final account = filteredAccounts[index];

                                    final balance = state.isHistorical
                                        ? (state.historicalBalances[account
                                                  .id] ??
                                              account.balance)
                                        : account.balance;

                                    final isSelected = state.selectedAccountIds
                                        .contains(account.id);

                                    final bloc = context.read<AccountsBloc>();

                                    return AccountListItem(
                                      key: ValueKey(account.id ?? 'row-$index'),
                                      // The copy exists only to carry a
                                      // historical balance. It used to be made
                                      // unconditionally, so every visible row
                                      // allocated a fresh Account on every
                                      // rebuild to hold the balance it already
                                      // had — which is every rebuild outside a
                                      // historical date.
                                      account: balance == account.balance
                                          ? account
                                          : account.copyWith(balance: balance),
                                      assetStats: state.assetStats[account.id],
                                      isSelected: isSelected,
                                      realBalance:
                                          state.realBalances[account.id],
                                      inflationLoss:
                                          state.inflationLosses[account.id],
                                      income: state.accountIncomes[account.id],
                                      expense:
                                          state.accountExpenses[account.id],
                                      realIncome:
                                          state.accountRealIncomes[account.id],
                                      realExpense:
                                          state.accountRealExpenses[account.id],
                                      prevBalance: state
                                          .previousPeriodBalances[account.id],
                                      prevIncome: state
                                          .previousAccountIncomes[account.id],
                                      prevExpense: state
                                          .previousAccountExpenses[account.id],
                                      prevRealBalance:
                                          state
                                              .previousPeriodRealBalances[account
                                              .id],
                                      prevRealIncome:
                                          state
                                              .previousAccountRealIncomes[account
                                              .id],
                                      prevRealExpense:
                                          state
                                              .previousAccountRealExpenses[account
                                              .id],
                                      onTap: () {
                                        if (state.isSelectionModeActive) {
                                          bloc.add(
                                            ToggleAccountSelection(account.id!),
                                          );
                                        } else {
                                          // The rows the balance is made of.
                                          // Editing the account itself is what
                                          // the menu's Edit is for.
                                          _openAccountTransactions(
                                            context,
                                            account,
                                          );
                                        }
                                      },
                                      onLongPress: () {
                                        if (!state.isSelectionModeActive) {
                                          bloc.add(
                                            const ToggleSelectionMode(true),
                                          );
                                        }
                                        bloc.add(
                                          ToggleAccountSelection(account.id!),
                                        );
                                      },
                                      onSecondaryTapUp: (details) {
                                        _showContextMenu(
                                          context,
                                          details.globalPosition,
                                          account,
                                          state,
                                        );
                                      },
                                      onMenuPressed: (details) {
                                        _showContextMenu(
                                          context,
                                          details.globalPosition,
                                          account,
                                          state,
                                        );
                                      },
                                    );
                                  },
                                  // Without keys Flutter matches children by
                                  // index alone, so deleting or re-sorting a row
                                  // handed every element below it a different
                                  // account and rebuilt the lot. The id is the
                                  // one stable thing about a row; the index
                                  // fallback only covers unsaved accounts, which
                                  // have no id yet.
                                  findChildIndexCallback: (key) {
                                    if (key is! ValueKey<String>) return null;
                                    rowIndexById ??= {
                                      for (
                                        var i = 0;
                                        i < filteredAccounts.length;
                                        i++
                                      )
                                        if (filteredAccounts[i].id != null)
                                          filteredAccounts[i].id!: i,
                                    };
                                    return rowIndexById![key.value];
                                  },
                                  childCount: state.hasReachedMax
                                      ? filteredAccounts.length
                                      : filteredAccounts.length + 1,
                                ),
                              ),
                            );
                          }

                          if (state is AccountsLoadFailure) {
                            return SliverFillRemaining(
                              child: AppStateView.error(
                                message: l10n.failedToLoadData,
                                onRetry: () => context.read<AccountsBloc>().add(
                                  LoadAccounts(),
                                ),
                              ),
                            );
                          }

                          return const SliverToBoxAdapter(
                            child: SizedBox.shrink(),
                          );
                        },
                      ),
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onSecondaryTapUp: (details) =>
                              _showEmptyAreaContextMenu(
                                context,
                                details.globalPosition,
                              ),
                          onLongPressStart: (details) =>
                              _showEmptyAreaContextMenu(
                                context,
                                details.globalPosition,
                              ),
                          child: const SizedBox(
                            height: kAccountsEmptyAreaTargetHeight,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),

        floatingActionButton: MultiLevelTooltip(
          message: l10n.accountsAddTooltip,
          actionId: 'add_action',
          description: l10n.addAccountDescription,
          child: FloatingActionButton(
            onPressed: () => _showAddAccountDialog(context),
            child: const Icon(Icons.add),
          ),
        ),
      ),
    );
  }
}

/// True once every account on the list is selected.
///
/// Chooses the select-all control's icon, its label and what it dispatches, so
/// the picture the user sees and the event the button - or its hot key - sends
/// cannot disagree.
bool _isAllSelected(AccountsLoadSuccess state) =>
    state.accounts.isNotEmpty &&
    state.selectedAccountIds.length == state.accounts.length;

class _SelectionAppBar extends StatelessWidget {
  final AccountsLoadSuccess state;

  final VoidCallback onClose;

  final VoidCallback onSelectAll;

  final VoidCallback onDelete;

  final VoidCallback onChangeType;

  const _SelectionAppBar({
    required this.state,

    required this.onClose,

    required this.onSelectAll,

    required this.onDelete,

    required this.onChangeType,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    final selectedCount = state.selectedAccountIds.length;

    final isAllSelected = _isAllSelected(state);

    return AppBar(
      leading: MultiLevelTooltip(
        message: l10n.closeSelectionTooltip,
        actionId: 'accounts_selection_close',
        description: l10n.exitSelectionDescription,
        child: IconButton(icon: const Icon(Icons.close), onPressed: onClose),
      ),
      title: Text(l10n.selectedCountLabel(selectedCount)),
      actions: [
        MultiLevelTooltip(
          message: isAllSelected
              ? l10n.contextMenuDeselectAll
              : l10n.contextMenuSelectAll,
          actionId: 'accounts_selection_all',
          description: isAllSelected
              ? l10n.contextMenuDeselectAll
              : l10n.contextMenuSelectAll,
          child: IconButton(
            icon: Icon(
              isAllSelected
                  ? Icons.deselect_outlined
                  : Icons.select_all_outlined,
            ),
            onPressed: onSelectAll,
          ),
        ),
        if (selectedCount > 0) ...[
          MultiLevelTooltip(
            message: l10n.contextMenuDelete,
            actionId: 'accounts_selection_delete',
            description: l10n.deleteTransactionsDescription,
            child: IconButton(
              icon: const Icon(Icons.delete),
              onPressed: onDelete,
            ),
          ),
          MultiLevelTooltip(
            message: l10n.contextMenuChangeType,
            actionId: 'accounts_selection_change_type',
            description: l10n.contextMenuChangeType,
            child: IconButton(
              icon: const Icon(Icons.drive_file_rename_outline),
              onPressed: onChangeType,
            ),
          ),
        ],
      ],
    );
  }
}

// The date picker and the sort toggle are drawn by the date app bar, but the
// Hot Keys screen offers both as bindable actions and the ScreenShortcuts that
// has to run them lives in _AccountsScreenState, several widgets above. Top
// level functions let the button and the hotkey call one implementation
// instead of two that can drift apart.
void _showAccountsCalendar(BuildContext context, AccountsLoadSuccess state) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true, // Allows the modal to be taller
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) {
      return BlocProvider.value(
        value: context.read<AccountsBloc>(),
        child: CalendarStepPicker(
          initialDate: state.activeDate,
          initialRange: null,
          initialStep: state.dateStep,
          initialFilterMode: FilterMode.date,
          rangeOptionVisibility: PickerVisibility.hidden,
          onApply: (date, range, step, mode) {
            final bloc = context.read<AccountsBloc>();

            // Adjust date to end of period if switching to Month or Year
            DateTime adjustedDate = date;
            if (step == DateStep.month) {
              adjustedDate = DateTime(date.year, date.month + 1, 0, 23, 59, 59);
            } else if (step == DateStep.year) {
              adjustedDate = DateTime(date.year, 12, 31, 23, 59, 59);
            }

            // Single atomic event - updates both date and step
            if (state.dateStep != step) {
              bloc.add(ActiveDateChanged(adjustedDate, dateStep: step));
            } else {
              bloc.add(ActiveDateChanged(adjustedDate));
            }
          },
        ),
      );
    },
  );
}

void _toggleAccountsSort(AccountsBloc bloc, AccountsLoadSuccess state) {
  bloc.add(SortAccounts(!state.sortAscending));
}

class _AccountsDateAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  final AccountsLoadSuccess state;

  const _AccountsDateAppBar({required this.state});

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  String _formatDate(BuildContext context, AccountsLoadSuccess state) {
    switch (state.dateStep) {
      case DateStep.day:
        return MaterialLocalizations.of(
          context,
        ).formatShortDate(state.activeDate);
      case DateStep.month:
        return MaterialLocalizations.of(
          context,
        ).formatMonthYear(state.activeDate);
      case DateStep.year:
        return state.activeDate.year.toString();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final bloc = context.read<AccountsBloc>();
    final onSurface = Theme.of(context).colorScheme.onSurface;
    // The pane the bar is drawn into, not the whole window: this Row is
    // unbounded in its desktop branch and overflows the moment the two
    // disagree.
    final isMobile = context.isCompactPane;
    // Chevrons are direction, not decoration: "previous" points at the start
    // edge, which is the right-hand one under RTL. Same glyph-swap the rail's
    // collapse button uses (adaptive_scaffold.dart).
    final isRtl = Directionality.of(context) == TextDirection.rtl;

    final centerWidget = Row(
      mainAxisAlignment: isMobile
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.center,
      mainAxisSize: isMobile ? MainAxisSize.max : MainAxisSize.min,
      children: [
        MultiLevelTooltip(
          message: l10n.previousPeriodTooltip,
          actionId: 'prev_period',
          description: l10n.accountsPreviousPeriodDescription,
          child: IconButton(
            icon: Icon(
              isRtl ? Icons.chevron_right : Icons.chevron_left,
              color: onSurface,
            ),
            onPressed: () => bloc.add(const DatePeriodNavigated(-1)),
          ),
        ),
        // The same button either way: the two branches this used to have were
        // character-for-character identical.
        MultiLevelTooltip(
          message: l10n.filterTooltip,
          actionId: 'filter_action',
          description: l10n.accountsFilterDescription,
          child: IconButton(
            icon: Icon(Icons.tune, color: onSurface),
            onPressed: () {
              showAccountFilterDialog(context, state.filters);
            },
          ),
        ),
        if (!isMobile) const SizedBox(width: 8),
        Expanded(
          flex: isMobile ? 1 : 0,
          child: MultiLevelTooltip(
            message: l10n.selectDateTooltip,
            actionId: 'pick_date',
            description: l10n.accountsSelectDateDescription,
            child: InkWell(
              onTap: () => _showAccountsCalendar(context, state),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12.0),
                alignment: Alignment.center,
                child: Text(
                  _formatDate(context, state),
                  style: TextStyle(
                    color: onSurface,
                    fontSize: isMobile ? 16 : 18,
                    fontWeight: isMobile ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ),
            ),
          ),
        ),
        // Likewise: one button, with the desktop bar keeping the spacing it
        // had. The mobile branch and the desktop branch drew the same control,
        // and the desktop side reached it through two `if (!isMobile)` blocks
        // in a row - the first contributing nothing but an 8dp gap.
        if (!isMobile) const SizedBox(width: 8),
        MultiLevelTooltip(
          message: l10n.sortOrderTooltip,
          actionId: 'sort_order',
          description: l10n.accountsSortDescription,
          child: RotatedBox(
            quarterTurns: state.sortAscending ? 2 : 0,
            child: IconButton(
              icon: Icon(Icons.sort, color: onSurface),
              onPressed: () =>
                  _toggleAccountsSort(context.read<AccountsBloc>(), state),
            ),
          ),
        ),
        if (!isMobile) const SizedBox(width: 8),
        MultiLevelTooltip(
          message: l10n.nextPeriodTooltip,
          actionId: 'next_period',
          description: l10n.accountsNextPeriodDescription,
          child: IconButton(
            icon: Icon(
              isRtl ? Icons.chevron_left : Icons.chevron_right,
              color: onSurface,
            ),
            onPressed: () => bloc.add(const DatePeriodNavigated(1)),
          ),
        ),
      ],
    );

    return GenericFilterAppBar(
      centerWidget: centerWidget,
      totalCountText: l10n.totalCountLabel(state.totalCount),
    );
  }
}
