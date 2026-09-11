import '../../core/utils/country_codes.dart';
import '../widgets/country_picker_dialog.dart';
import 'package:collection/collection.dart';
import 'package:my_budget_client/core/utils/hex_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:my_budget_client/core/utils/icon_utils.dart';
import 'package:my_budget_client/core/utils/decimal_input.dart';
import 'package:my_budget_client/core/utils/money_formatter.dart';
import 'package:my_budget_client/domain/entities/account.dart';
import 'package:my_budget_client/core/extensions/context_extensions.dart';
import 'package:my_budget_client/presentation/blocs/styles/styles_bloc.dart';
import 'package:my_budget_client/presentation/blocs/settings/settings_bloc.dart';
import 'package:my_budget_client/presentation/blocs/accounts/accounts_bloc.dart';
import 'package:my_budget_client/presentation/blocs/currency/currency_bloc.dart';
import 'package:my_budget_client/domain/entities/currency.dart';
import 'package:my_budget_client/presentation/widgets/currency_picker_dialog.dart';
import 'package:my_budget_client/presentation/widgets/generic/app_state_view.dart';
import 'package:my_budget_client/presentation/widgets/single_select_dialog.dart';
import 'package:my_budget_client/presentation/widgets/icon_selection_dialog.dart';
import 'package:my_budget_client/presentation/widgets/delete_account_dialog.dart';

import 'package:my_budget_client/presentation/widgets/scaffold_with_escape_back.dart';
import 'package:my_budget_client/presentation/widgets/screen_shortcuts.dart';
import 'package:my_budget_client/domain/repositories/asset_repository.dart'; // Added
import 'package:my_budget_client/domain/entities/asset_data.dart'; // Added
import 'package:my_budget_client/domain/repositories/account_repository.dart';
import 'package:my_budget_client/core/di/injection_container.dart'; // Added for sl
import 'package:my_budget_client/presentation/widgets/fee_structure_editor.dart'; // Added
import 'package:my_budget_client/presentation/widgets/unsaved_changes_guard.dart';

/// The gap between the two buttons in the bottom bar.
const double _kButtonGap = 8.0;

/// What a `TextButton.icon` spends on everything that is not the word: the
/// icon, the gap after it, and the button's own horizontal padding.
const double _kIconAndPadding = 24.0 + 8.0 + 24.0;

/// What a `FilledButton` spends on its horizontal padding.
const double _kButtonPadding = 48.0;

class EditAccountScreen extends StatefulWidget {
  final Account account;

  const EditAccountScreen({super.key, required this.account});

  @override
  State<EditAccountScreen> createState() => _EditAccountScreenState();
}

class _EditAccountScreenState extends State<EditAccountScreen> {
  /// How wide [text] is on a button at the text setting now in force.
  double _wordWidth(BuildContext context, String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: Theme.of(context).textTheme.labelLarge),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _descriptionController; // ADDED
  late TextEditingController _balanceController;
  String? _selectedCurrencyCode;
  String? _selectedCurrencyDesignationId;

  String? _selectedStyleId;
  String? _selectedAccountTypeId;
  String? _selectedAssetId; // ADDED
  late TextEditingController _assetQuantityController; // ADDED
  double? _currentAssetPrice; // To display price
  String? _assetCurrency; // To display currency
  String? _feeStructureJson; // Added

  late Account _initialAccount;

  /// The account as the database holds it - the only thing Save may write back.
  ///
  /// `widget.account` comes from `AccountsBloc`, whose list carries a balance
  /// *computed for the active date*: the stored balance minus every transaction
  /// dated after it (`_onLoadAccounts`), or the whole reverse-calculation of a
  /// past period once the user steps back through the date filter. Seeding this
  /// form from that figure meant Save wrote a view back into the account -
  /// renaming an account while last month was on screen moved its balance to
  /// what it had been last month, and every balance computed afterwards used
  /// the new, wrong base.
  ///
  /// Null only until [_loadStoredAccount] resolves, which is also as long as
  /// the form stays behind a spinner.
  Account? _storedAccount;

  bool _isLoadingStored = true;

  bool _isSaving = false;

  // Created once in initState rather than inline in build(): the widget
  // rebuilds on every setState in this form (name/description/fee edits
  // etc.), and StreamBuilder resubscribes whenever it sees a new Stream
  // instance. Calling watchAssetData() from build() handed it a fresh
  // stream on every keystroke, tearing down and recreating the drift watch
  // query and flashing the asset picker/list back to their loading state.
  late final Stream<List<AssetDataDomain>> _bindableAssetDataStream;
  late final Stream<List<AssetDataDomain>> _accountAssetDataStream;

  @override
  void initState() {
    super.initState();

    _nameController = TextEditingController();
    _descriptionController = TextEditingController();
    _balanceController = TextEditingController();
    _assetQuantityController = TextEditingController();
    // Seeded from the routed copy so the fields are never null while the real
    // row is on its way; _loadStoredAccount replaces it before the form is
    // interactive.
    _applyAccount(widget.account);

    _bindableAssetDataStream = sl<AssetRepository>().watchAssetData(limit: 500);
    _accountAssetDataStream = sl<AssetRepository>().watchAssetData(
      accountId: widget.account.id,
    );

    _loadStoredAccount();
  }

  /// Points every field at [account].
  void _applyAccount(Account account) {
    _initialAccount = account;
    _nameController.text = account.name;
    _descriptionController.text = account.description ?? '';
    _balanceController.text = decimalFieldText(
      account.balance,
      currencyCode: account.currencyCode,
    );
    _selectedCurrencyCode = account.currencyCode;
    _selectedCurrencyDesignationId = account.currencyDesignationId;
    _selectedStyleId = account.styleId;
    _selectedAccountTypeId = account.accountTypeId;
    _selectedAssetId = account.assetId;
    _assetQuantityController.text = decimalFieldText(account.assetQuantity);
    _feeStructureJson = account.feeStructure;
  }

  /// Replaces the routed account with the row the database actually holds.
  ///
  /// See [_storedAccount] for why the routed one cannot be saved. The form is
  /// behind a spinner until this resolves, so nothing the user typed is at risk
  /// of being overwritten by a late answer.
  Future<void> _loadStoredAccount() async {
    final id = widget.account.id;
    Account? stored;
    if (id != null) {
      try {
        stored = await sl<AccountRepository>().getAccountById(id);
      } catch (e) {
        debugPrint('[EditAccountScreen] could not read the stored account: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      // A null row means the account was deleted from under this screen and a
      // thrown read means the database cannot answer at all. Neither leaves
      // anything better to edit than the copy the route carried, so the form
      // opens on that - best effort, and the balance it shows is the view's.
      if (stored != null) _applyAccount(stored);
      _storedAccount = stored ?? widget.account;
      _isLoadingStored = false;
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _balanceController.dispose();
    _assetQuantityController.dispose(); // ADDED
    super.dispose();
  }

  Color _getColorFromHex(String? hexColor) =>
      parseHexColor(hexColor ?? '#FF5733', fallback: Colors.orange);

  void _onSave() {
    if (_isSaving || _isLoadingStored) return;
    if (_formKey.currentState!.validate()) {
      // Guard against force-unwrap crash if currency/designation unresolved.
      //
      // The designation is looked up by currency code, so a currency with no
      // designation row leaves it null - and this used to return in silence,
      // making Save look like a dead button with nothing marked and nothing
      // said. Name the field that is stopping the save.
      if (_selectedCurrencyCode == null ||
          _selectedCurrencyDesignationId == null) {
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(context.l10n.formValidationPleaseSelectCurrency),
            ),
          );
        return;
      }
      _isSaving = true;
      final stored = _storedAccount ?? widget.account;
      final balance = double.parse(_balanceController.text);
      final updatedAccount = Account(
        id: _initialAccount.id,
        creationDate: _initialAccount.creationDate,
        name: _nameController.text,
        description: _descriptionController.text.isEmpty
            ? null
            : _descriptionController.text,
        balance: balance,
        // Exact minor units survive a save that did not touch the balance. A
        // balance the user did type gets them recomputed from the text by
        // `AccountCompanionMapper`, so null is right there - and leaving them
        // stale would pin the account to the old figure, since every fiat
        // balance is derived from the minor units rather than the double.
        balanceMinor: balance == stored.balance ? stored.balanceMinor : null,
        currencyCode: _selectedCurrencyCode!,
        currencyDesignationId: _selectedCurrencyDesignationId!,
        styleId: _selectedStyleId,
        accountTypeId: _selectedAccountTypeId!,
        country: _initialAccount.country,
        assetId: _selectedAssetId, // Correctly passes null if cleared
        assetQuantity: _selectedAssetId != null
            ? double.tryParse(_assetQuantityController.text) ?? 0.0
            : 0.0,
        feeStructure: _feeStructureJson,
      );

      // Only dispatch an update if the account has actually changed. Compared
      // against the stored row rather than the routed one: they differ by the
      // date-scoped balance on every open, so comparing against the route would
      // report a change - and write one - even when the user touched nothing.
      if (updatedAccount != stored) {
        context.read<AccountsBloc>().add(UpdateAccount(updatedAccount));
      }
      FocusScope.of(context).unfocus();
      context.pop();
    }
  }

  void _onDelete() {
    final state = context.read<AccountsBloc>().state;
    if (state is AccountsLoadSuccess) {
      showDialog(
        context: context,
        builder: (context) => DeleteAccountDialog(
          accountsToDelete: [_initialAccount],
          allAccounts: state.accounts,
        ),
      );
      // The BlocListener above pops this screen when the account is deleted.
    }
  }

  /// Whether [text] still says the number the field was seeded with.
  ///
  /// Compared as a number when it parses, so 100 and 100.0 are the same
  /// balance, and as text when it does not - an empty field against an account
  /// whose figure is zero is the seeded state, not an edit.
  bool _sameNumber(String text, double value, {String? currencyCode}) {
    final typed = double.tryParse(text);
    if (typed != null) return typed == value;
    return text == decimalFieldText(value, currencyCode: currencyCode);
  }

  /// Whether the form holds edits the account does not have yet.
  ///
  /// Measured against the stored row for the same reason Save writes against
  /// it: the routed copy carries a balance computed for the active date, so a
  /// form opened while a past period was on screen would report an edit the
  /// moment it loaded. See [_storedAccount].
  bool _hasUnsavedChanges() {
    if (_isLoadingStored || _isSaving) return false;
    final stored = _storedAccount ?? widget.account;
    final description = _descriptionController.text;
    return _nameController.text != stored.name ||
        (description.isEmpty ? null : description) != stored.description ||
        !_sameNumber(
          _balanceController.text,
          stored.balance,
          currencyCode: _selectedCurrencyCode ?? stored.currencyCode,
        ) ||
        _selectedCurrencyCode != stored.currencyCode ||
        _selectedCurrencyDesignationId != stored.currencyDesignationId ||
        _selectedStyleId != stored.styleId ||
        _selectedAccountTypeId != stored.accountTypeId ||
        _selectedAssetId != stored.assetId ||
        !_sameNumber(_assetQuantityController.text, stored.assetQuantity) ||
        _feeStructureJson != stored.feeStructure;
  }

  /// Whether the last delete took the account this form is editing.
  ///
  /// A delete reports every account it removed, because deleting a selection
  /// gets the same Undo as deleting one row - so the form has to look through
  /// the list rather than compare against a single id.
  bool _wasDeleted(AccountsState state) =>
      state.recentlyDeletedAccounts?.any((a) => a.id == widget.account.id) ??
      false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    return ScreenShortcuts(
      // The same id every other form binds, so the key the user set once in
      // the hotkey screen saves this one as well.
      actions: {'save_form': _onSave},
      child: EscapeBackHandler(
        child: UnsavedChangesGuard(
          hasChanges: _hasUnsavedChanges,
          child: BlocListener<AccountsBloc, AccountsState>(
            listenWhen: (previous, current) =>
                current is AccountsLoadSuccess &&
                previous is AccountsLoadSuccess &&
                !_wasDeleted(previous) &&
                _wasDeleted(current),
            listener: (context, state) {
              if (state is AccountsLoadSuccess && _wasDeleted(state)) {
                context.pop();
              }
            },
            child: Scaffold(
              // The form below is a plain SingleChildScrollView: unless the
              // viewport shrinks with the keyboard its max scroll extent still
              // assumes the full screen height, leaving the fee-rule / asset
              // quantity fields and the Save button permanently under the keyboard.
              resizeToAvoidBottomInset: true,
              appBar: AppBar(
                title: Text(l10n.editAccountTitle(_initialAccount.name)),
                actions: const [],
              ),
              // Nothing to save or delete while the stored row is still on its
              // way, and the form behind the spinner is not the one being shown.
              bottomNavigationBar: _isLoadingStored
                  ? null
                  : SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final deleteButton = TextButton.icon(
                              onPressed: _onDelete,
                              // The theme's destructive colour rather than a raw
                              // red, which fails contrast on several of the dark
                              // surfaces the seed picker generates.
                              icon: Icon(
                                Icons.delete_outline,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              label: Text(
                                l10n.deleteButton,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 48),
                              ),
                            );
                            final saveButton = FilledButton.tonal(
                              onPressed: _onSave,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 48),
                              ),
                              child: Text(l10n.saveButton),
                            );

                            // Delete is as wide as its own word and Save takes
                            // whatever is left, so the pair only fits while the
                            // word is short. It is not, in every language, at
                            // the larger text settings - and a row that does not
                            // fit paints the overflow stripe across the only two
                            // controls this screen offers. Measure the words at
                            // the setting actually in force and stack them when
                            // they do not fit side by side.
                            final needed =
                                _wordWidth(context, l10n.deleteButton) +
                                _kIconAndPadding +
                                _kButtonGap +
                                _wordWidth(context, l10n.saveButton) +
                                _kButtonPadding;
                            if (needed > constraints.maxWidth) {
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: double.infinity,
                                    child: saveButton,
                                  ),
                                  const SizedBox(height: 4),
                                  SizedBox(
                                    width: double.infinity,
                                    child: deleteButton,
                                  ),
                                ],
                              );
                            }
                            return Row(
                              children: [
                                deleteButton,
                                const SizedBox(width: _kButtonGap),
                                Expanded(child: saveButton),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
              body: _isLoadingStored
                  ? const Center(child: CircularProgressIndicator())
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 600),
                        child: Form(
                          key: _formKey,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(16.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TextFormField(
                                  controller: _nameController,
                                  textInputAction: TextInputAction.next,
                                  decoration: InputDecoration(
                                    labelText: l10n.accountNameHint,
                                    isDense: true,
                                  ),
                                  validator: (value) =>
                                      (value == null || value.isEmpty)
                                      ? l10n.formValidationPleaseEnterName
                                      : null,
                                ),
                                const SizedBox(height: 8),
                                TextFormField(
                                  controller: _balanceController,
                                  readOnly:
                                      _selectedAssetId !=
                                      null, // Make read-only if asset bound
                                  decoration: InputDecoration(
                                    labelText: l10n.initialBalanceHint,
                                    filled:
                                        _selectedAssetId != null, // Visual cue
                                    isDense: true,
                                  ),
                                  // `number` alone is a digits-only pad: no
                                  // decimal separator and no minus, so 1234.56 -
                                  // or a credit card's negative balance - could
                                  // not be typed on a phone at all.
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                        signed: true,
                                      ),
                                  inputFormatters: signedDecimalInputFormatters,
                                  textInputAction: TextInputAction.done,
                                  onFieldSubmitted: (_) => _onSave(),
                                  validator: (value) {
                                    if (value == null || value.isEmpty) {
                                      return l10n
                                          .formValidationPleaseEnterBalance;
                                    }
                                    if (double.tryParse(value) == null) {
                                      return l10n
                                          .formValidationPleaseEnterValidNumber;
                                    }
                                    return null;
                                  },
                                ),
                                if (_selectedAssetId != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4.0),
                                    child: Text(
                                      l10n.balanceCalculatedFromAsset,
                                      // The theme's own hint colour: a fixed grey
                                      // sits at almost no contrast against the
                                      // darker surfaces the seed picker can
                                      // generate.
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: Theme.of(context).hintColor,
                                          ),
                                    ),
                                  ),
                                const SizedBox(height: 8),
                                BlocBuilder<CurrencyBloc, CurrencyState>(
                                  builder: (context, state) {
                                    if (state is CurrencyLoadSuccess) {
                                      return GestureDetector(
                                        onTap: () async {
                                          final selectedCurrency =
                                              await showCurrencyPicker(
                                                context: context,
                                                currencies: state.currencies,
                                                selectedCurrencyCode:
                                                    _selectedCurrencyCode,
                                              );
                                          if (mounted &&
                                              selectedCurrency != null) {
                                            setState(() {
                                              _selectedCurrencyCode =
                                                  selectedCurrency.code;
                                              _selectedCurrencyDesignationId =
                                                  state.designations
                                                      .firstWhereOrNull(
                                                        (d) =>
                                                            d.currencyCode ==
                                                            _selectedCurrencyCode,
                                                      )
                                                      ?.id;
                                            });
                                          }
                                        },
                                        child: AbsorbPointer(
                                          child: TextFormField(
                                            key: Key(
                                              _selectedCurrencyCode ??
                                                  'no_currency',
                                            ),
                                            initialValue: state.currencies
                                                .firstWhereOrNull(
                                                  (c) =>
                                                      c.code ==
                                                      _selectedCurrencyCode,
                                                )
                                                ?.name,
                                            decoration: InputDecoration(
                                              labelText: l10n.currencyLabel,
                                              isDense: true,
                                            ),
                                            validator: (value) =>
                                                _selectedCurrencyCode == null
                                                ? l10n.formValidationPleaseSelectCurrency
                                                : null,
                                          ),
                                        ),
                                      );
                                    }
                                    if (state is CurrencyLoadFailure) {
                                      // A failed load otherwise took
                                      // the field off the form with no
                                      // sign it had been there.
                                      return AppStateView.inlineError(
                                        message: l10n.currencyLoadError,
                                        onRetry: () => context
                                            .read<CurrencyBloc>()
                                            .add(LoadCurrencies()),
                                      );
                                    }
                                    return const SizedBox.shrink();
                                  },
                                ),
                                const SizedBox(height: 8),
                                const SizedBox(height: 8),
                                BlocBuilder<SettingsBloc, SettingsState>(
                                  builder: (context, state) {
                                    final localizedCountryName =
                                        _initialAccount.country != null
                                        ? getLocalizedCountryName(
                                            _initialAccount.country!,
                                            state.settings['language_code'] ??
                                                'en',
                                          )
                                        : null;

                                    return GestureDetector(
                                      onTap: () async {
                                        final selectedCode =
                                            await showDialog<String>(
                                              context: context,
                                              builder: (context) =>
                                                  CountryPickerDialog(
                                                    allCountries:
                                                        state.countries,
                                                    selectedCountryCode:
                                                        _initialAccount.country,
                                                  ),
                                            );

                                        if (mounted && selectedCode != null) {
                                          setState(() {
                                            _initialAccount = _initialAccount
                                                .copyWith(
                                                  country: selectedCode,
                                                );
                                          });
                                        }
                                      },
                                      child: AbsorbPointer(
                                        child: TextFormField(
                                          key: Key(
                                            _initialAccount.country ??
                                                'no_country',
                                          ),
                                          initialValue:
                                              localizedCountryName ??
                                              _initialAccount.country,
                                          decoration: InputDecoration(
                                            labelText: l10n
                                                .defaultInflationCountryLabel,
                                            isDense: true,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(height: 8),
                                BlocBuilder<StylesBloc, StylesState>(
                                  builder: (context, state) {
                                    if (state is StylesLoadSuccess) {
                                      final selectedStyle = state.styles
                                          .firstWhereOrNull(
                                            (s) => s.id == _selectedStyleId,
                                          );

                                      return ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        leading: selectedStyle != null
                                            ? CircleAvatar(
                                                backgroundColor:
                                                    _getColorFromHex(
                                                      selectedStyle.colorHex,
                                                    ),
                                                child: IconUtils.getIconWidget(
                                                  selectedStyle,
                                                ),
                                              )
                                            : const CircleAvatar(
                                                child: Icon(
                                                  Icons.account_balance,
                                                ),
                                              ),
                                        title: Text(l10n.styleLabel),
                                        subtitle: Text(
                                          selectedStyle?.name ??
                                              l10n.selectIconSubtitle,
                                        ),
                                        onTap: () async {
                                          final newStyleId =
                                              await showIconSelectionDialog(
                                                context,
                                                _selectedStyleId ?? '',
                                              );
                                          if (newStyleId != null) {
                                            setState(() {
                                              _selectedStyleId = newStyleId;
                                            });
                                          }
                                        },
                                      );
                                    }
                                    return const SizedBox.shrink();
                                  },
                                ),
                                const SizedBox(height: 8),

                                // --- ASSET BINDING SECTION ---
                                StreamBuilder<List<AssetDataDomain>>(
                                  stream: _bindableAssetDataStream,
                                  builder: (context, snapshot) {
                                    final assetData = snapshot.data ?? [];
                                    // Get latest versions of unique assets by ID
                                    final uniqueAssets =
                                        <String, AssetDataDomain>{};
                                    for (var asset in assetData) {
                                      if (!uniqueAssets.containsKey(
                                            asset.assetId,
                                          ) ||
                                          asset.date.isAfter(
                                            uniqueAssets[asset.assetId]!.date,
                                          )) {
                                        uniqueAssets[asset.assetId] = asset;
                                      }
                                    }

                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Divider(),
                                        Text(
                                          l10n.bindToAssetLabel,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        TextFormField(
                                          // Update key to force rebuild when data loads and name becomes available
                                          key: Key(
                                            '${_selectedAssetId ?? "no_asset"}_${uniqueAssets[_selectedAssetId]?.name ?? ""}',
                                          ),
                                          initialValue: _selectedAssetId != null
                                              ? uniqueAssets[_selectedAssetId]
                                                    ?.name
                                              : null,
                                          readOnly: true,
                                          onTap: () async {
                                            final selectedId =
                                                await showSingleSelectDialog<
                                                  String
                                                >(
                                                  context: context,
                                                  items: uniqueAssets.keys
                                                      .toList(),
                                                  title: l10n.selectAssetTitle,
                                                  selectedItem:
                                                      _selectedAssetId,
                                                  itemBuilder: (id) {
                                                    final asset =
                                                        uniqueAssets[id]!;
                                                    return Text(
                                                      '${asset.name} (${asset.assetId})',
                                                    );
                                                  },
                                                  stringGetter: (id) =>
                                                      uniqueAssets[id]!.name,
                                                );

                                            if (mounted) {
                                              setState(() {
                                                if (selectedId != null) {
                                                  _selectedAssetId = selectedId;
                                                  final asset =
                                                      uniqueAssets[selectedId]!;
                                                  _currentAssetPrice =
                                                      asset.value;
                                                  _assetCurrency =
                                                      asset.currency;

                                                  // Recalculate Balance
                                                  final qty =
                                                      double.tryParse(
                                                        _assetQuantityController
                                                            .text,
                                                      ) ??
                                                      0.0;
                                                  _balanceController.text =
                                                      (qty * asset.value)
                                                          .toStringAsFixed(2);
                                                }
                                              });
                                            }
                                          },
                                          decoration: InputDecoration(
                                            labelText: l10n.selectedAssetLabel,
                                            helperText: _selectedAssetId != null
                                                ? l10n.balanceAutoCalculatedLabel
                                                : l10n.tapToBindAssetLabel,
                                            suffixIcon: _selectedAssetId != null
                                                ? IconButton(
                                                    icon: const Icon(
                                                      Icons.clear,
                                                    ),
                                                    onPressed: () {
                                                      setState(() {
                                                        _selectedAssetId = null;
                                                        _currentAssetPrice =
                                                            null;
                                                        _assetCurrency = null;
                                                      });
                                                    },
                                                  )
                                                : null,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),

                                if (_selectedAssetId != null) ...[
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    controller: _assetQuantityController,
                                    decoration: InputDecoration(
                                      labelText: l10n.assetQuantityLabel,
                                      isDense: true,
                                      helperText:
                                          _currentAssetPrice != null &&
                                              _assetCurrency != null
                                          // The price is dropped into a
                                          // translated sentence, so it is
                                          // bidi-isolated: without that an RTL
                                          // paragraph reorders its digit groups.
                                          ? l10n.currentPriceLabel(
                                              MoneyFormatter.formatIsolated(
                                                _currentAssetPrice!,
                                                _assetCurrency!,
                                              ),
                                              _assetCurrency!,
                                            )
                                          : null,
                                    ),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    inputFormatters: decimalInputFormatters,
                                    onChanged: (val) {
                                      final qty = double.tryParse(val) ?? 0.0;
                                      if (_currentAssetPrice != null) {
                                        setState(() {
                                          _balanceController.text =
                                              (qty * _currentAssetPrice!)
                                                  .toStringAsFixed(2);
                                        });
                                      }
                                    },
                                  ),
                                ],

                                const SizedBox(height: 8),

                                // --- END ASSET BINDING SECTION ---
                                const Divider(),
                                FeeStructureEditor(
                                  initialFeeStructureJson: _feeStructureJson,
                                  onChanged: (json) {
                                    setState(() {
                                      _feeStructureJson = json;
                                    });
                                  },
                                ),
                                const SizedBox(height: 16),
                                const Divider(),

                                // ASSET LIST Section
                                StreamBuilder<List<AssetDataDomain>>(
                                  stream: _accountAssetDataStream,
                                  builder: (context, snapshot) {
                                    if (snapshot.connectionState ==
                                        ConnectionState.waiting) {
                                      if (!snapshot.hasData) {
                                        return const Center(
                                          child: CircularProgressIndicator(),
                                        );
                                      }
                                    }
                                    final assets = snapshot.data ?? [];
                                    if (assets.isEmpty) {
                                      return const SizedBox.shrink();
                                    }
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          l10n.linkedAssetsTitle,
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        ...assets.map((asset) {
                                          return Card(
                                            margin: const EdgeInsets.only(
                                              bottom: 8,
                                            ),
                                            child: ListTile(
                                              leading: const Icon(
                                                Icons.show_chart,
                                              ),
                                              title: Text(asset.name),
                                              subtitle: Text(
                                                MoneyFormatter.isolate(
                                                  '${asset.quantity} @ '
                                                  '${asset.value} '
                                                  '${asset.currency}',
                                                ),
                                              ),
                                              trailing: Text(
                                                MoneyFormatter.formatWithSymbol(
                                                  asset.quantity * asset.value,
                                                  asset.currency,
                                                  asset.currency,
                                                ),
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          );
                                        }),
                                        const SizedBox(height: 16),
                                      ],
                                    );
                                  },
                                ),
                                // Save and Delete are the scaffold's footer, not
                                // the last rows of this column: the linked-assets
                                // list above grows with the account, and an
                                // account with a dozen of them put the button that
                                // ends the task several screens down.
                                const SizedBox(height: 8),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
            ), // Scaffold
          ), // BlocListener
        ), // UnsavedChangesGuard
      ), // EscapeBackHandler
    ); // ScreenShortcuts
  }
}
