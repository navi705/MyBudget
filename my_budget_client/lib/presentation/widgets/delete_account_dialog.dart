import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:my_budget_client/core/extensions/context_extensions.dart';
import 'package:my_budget_client/domain/entities/account.dart';
import 'package:my_budget_client/presentation/blocs/accounts/accounts_bloc.dart';

enum DeleteAccountOption { reassign, delete }

class DeleteAccountDialog extends StatefulWidget {
  /// The accounts about to be removed: one row, or a whole selection.
  ///
  /// Deleting a selection used to get a bare "all associated transactions will
  /// be deleted" confirmation with no way to keep them, while deleting one
  /// account was offered somewhere to move them to. It is the same question
  /// either way, so it is now the same dialog.
  final List<Account> accountsToDelete;
  final List<Account> allAccounts;

  const DeleteAccountDialog({
    super.key,
    required this.accountsToDelete,
    required this.allAccounts,
  });

  @override
  State<DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<DeleteAccountDialog> {
  DeleteAccountOption _selectedOption = DeleteAccountOption.reassign;
  String? _newAccountId;

  /// Everything the transactions could be moved to: an account being deleted
  /// in the same breath is not a home for them.
  List<Account> get _availableAccounts {
    final doomed = widget.accountsToDelete.map((a) => a.id).toSet();
    return widget.allAccounts.where((a) => !doomed.contains(a.id)).toList();
  }

  @override
  void initState() {
    super.initState();
    // Default to first available account if any
    final available = _availableAccounts;
    if (available.isNotEmpty) {
      _newAccountId = available.first.id;
    } else {
      // If no other accounts, force delete option
      _selectedOption = DeleteAccountOption.delete;
    }
  }

  void _confirm() {
    if (_selectedOption == DeleteAccountOption.reassign &&
        _newAccountId == null) {
      return;
    }
    final bloc = context.read<AccountsBloc>();
    final reassign = _selectedOption == DeleteAccountOption.reassign;

    // One account keeps the single-account events: they are what carries the
    // account itself into the Undo payload the snack bar reads.
    if (widget.accountsToDelete.length == 1) {
      final id = widget.accountsToDelete.single.id!;
      bloc.add(
        reassign
            ? DeleteAccountAndReassign(id, _newAccountId!)
            : DeleteAccountWithTransactions(id),
      );
    } else {
      bloc.add(
        DeleteMultipleAccounts(
          widget.accountsToDelete.map((a) => a.id!).toList(),
          newAccountId: reassign ? _newAccountId : null,
        ),
      );
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final availableAccounts = _availableAccounts;
    final isSingle = widget.accountsToDelete.length == 1;

    return AlertDialog(
      title: Text(
        isSingle
            ? l10n.deleteAccountConfirmTitle(
                widget.accountsToDelete.single.name,
              )
            : l10n.deleteAccountsConfirmTitle(widget.accountsToDelete.length),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isSingle ? l10n.deleteAccountMessage : l10n.deleteAccountsMessage,
            ),
            const SizedBox(height: 16),
            RadioGroup<DeleteAccountOption>(
              groupValue: _selectedOption,
              onChanged: (value) {
                setState(() {
                  _selectedOption = value!;
                });
              },
              child: Column(
                children: [
                  if (availableAccounts.isNotEmpty) ...[
                    RadioListTile<DeleteAccountOption>(
                      title: Text(l10n.deleteAccountReassign),
                      value: DeleteAccountOption.reassign,
                    ),
                    if (_selectedOption == DeleteAccountOption.reassign)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: DropdownButtonFormField<String>(
                          initialValue: _newAccountId,
                          items: availableAccounts
                              .map(
                                (a) => DropdownMenuItem(
                                  value: a.id,
                                  child: Text(a.name),
                                ),
                              )
                              .toList(),
                          onChanged: (value) {
                            setState(() {
                              _newAccountId = value;
                            });
                          },
                          decoration: InputDecoration(
                            labelText: l10n.deleteAccountNewAccount,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                  ],
                  RadioListTile<DeleteAccountOption>(
                    title: Text(l10n.deleteAccountDeleteAll),
                    value: DeleteAccountOption.delete,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancelButton),
        ),
        FilledButton.tonal(
          onPressed: _confirm,
          child: Text(
            l10n.deleteButton,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
  }
}
