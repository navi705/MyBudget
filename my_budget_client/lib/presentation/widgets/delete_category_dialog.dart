import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:my_budget_client/core/extensions/context_extensions.dart';
import 'package:my_budget_client/domain/entities/category.dart';
import 'package:my_budget_client/presentation/blocs/categories/categories_bloc.dart';

enum DeleteCategoryOption { reassign, delete }

class DeleteCategoryDialog extends StatefulWidget {
  /// The categories about to be removed: one row, or a whole selection.
  ///
  /// Deleting a selection never reached this dialog at all - it went straight
  /// to the repository - so the transactions of every category in it were
  /// orphaned without the user being asked. It is the same question either
  /// way, so it is now the same dialog.
  final List<Category> categoriesToDelete;
  final List<Category> allCategories;

  const DeleteCategoryDialog({
    super.key,
    required this.categoriesToDelete,
    required this.allCategories,
  });

  @override
  State<DeleteCategoryDialog> createState() => _DeleteCategoryDialogState();
}

class _DeleteCategoryDialogState extends State<DeleteCategoryDialog> {
  DeleteCategoryOption _selectedOption = DeleteCategoryOption.reassign;
  String? _newCategoryId;

  /// Everything the transactions could be moved to: a category being deleted
  /// in the same breath is not a home for them.
  List<Category> get _availableCategories {
    final doomed = widget.categoriesToDelete.map((c) => c.id).toSet();
    return widget.allCategories.where((c) => !doomed.contains(c.id)).toList();
  }

  @override
  void initState() {
    super.initState();
    // Default to first available category if any
    final available = _availableCategories;
    if (available.isNotEmpty) {
      _newCategoryId = available.first.id;
    } else {
      // If no other categories, force delete option
      _selectedOption = DeleteCategoryOption.delete;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final availableCategories = _availableCategories;
    final isSingle = widget.categoriesToDelete.length == 1;

    return AlertDialog(
      title: Text(
        isSingle
            ? l10n.deleteCategoryConfirmTitle(
                widget.categoriesToDelete.single.name,
              )
            : l10n.deleteCategoriesConfirmationTitle(
                widget.categoriesToDelete.length,
              ),
      ),
      content: RadioGroup<DeleteCategoryOption>(
        groupValue: _selectedOption,
        onChanged: (value) {
          setState(() {
            _selectedOption = value!;
          });
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isSingle
                  ? l10n.deleteCategoryMessage
                  : l10n.deleteCategoriesMessage,
            ),
            if (availableCategories.isNotEmpty) ...[
              ListTile(
                title: Text(l10n.deleteCategoryReassign),
                leading: Radio<DeleteCategoryOption>(
                  value: DeleteCategoryOption.reassign,
                ),
                onTap: () {
                  setState(() {
                    _selectedOption = DeleteCategoryOption.reassign;
                  });
                },
              ),
              if (_selectedOption == DeleteCategoryOption.reassign)
                DropdownButtonFormField<String>(
                  initialValue: _newCategoryId,
                  items: availableCategories
                      .map(
                        (c) =>
                            DropdownMenuItem(value: c.id, child: Text(c.name)),
                      )
                      .toList(),
                  onChanged: (value) {
                    setState(() {
                      _newCategoryId = value;
                    });
                  },
                  decoration: InputDecoration(
                    labelText: l10n.deleteCategoryNewCategory,
                  ),
                ),
            ],
            ListTile(
              title: Text(l10n.deleteCategoryDeleteAll),
              leading: Radio<DeleteCategoryOption>(
                value: DeleteCategoryOption.delete,
              ),
              onTap: () {
                setState(() {
                  _selectedOption = DeleteCategoryOption.delete;
                });
              },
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
          onPressed: () {
            if (_selectedOption == DeleteCategoryOption.reassign &&
                _newCategoryId == null) {
              return;
            }

            context.read<CategoriesBloc>().add(
              DeleteCategoryConfirmed(
                categoriesToDelete: widget.categoriesToDelete,
                deleteTransactions:
                    _selectedOption == DeleteCategoryOption.delete,
                newCategoryId: _newCategoryId,
              ),
            );
            Navigator.of(context).pop();
          },
          child: Text(l10n.confirmButton),
        ),
      ],
    );
  }
}
