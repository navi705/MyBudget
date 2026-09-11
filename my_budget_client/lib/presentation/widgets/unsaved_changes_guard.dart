import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:my_budget_client/core/extensions/context_extensions.dart';

/// Asks before leaving a form that still holds edits nothing has saved.
///
/// Every route out of a form used to be silent: the back arrow, the system
/// gesture and the Escape key all popped the screen and threw away whatever
/// was typed, with no way to get it back.
class UnsavedChangesGuard extends StatelessWidget {
  const UnsavedChangesGuard({
    required this.hasChanges,
    required this.child,
    super.key,
  });

  /// Whether the form is holding something a save has not taken yet.
  ///
  /// A callback rather than a bool because it is read at the moment the pop is
  /// attempted: a form goes dirty on a keystroke, which does not rebuild this
  /// widget, and a value captured at build time would still call it clean.
  final ValueGetter<bool> hasChanges;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Never pops on its own, so every way out arrives below and the route is
      // popped there once the answer is in. `canPop: hasChanges()` would be
      // read at build time, which is exactly the moment that knows least.
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (hasChanges() && !await confirmDiscard(context)) return;
        if (!context.mounted) return;
        context.pop();
      },
      child: child,
    );
  }

  /// Whether the user chose to throw the edits away.
  static Future<bool> confirmDiscard(BuildContext context) async {
    final l10n = context.l10n;
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.unsavedChangesTitle),
        content: Text(l10n.unsavedChangesMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.keepEditingButton),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              // The colour scheme is the user's, so the destructive action
              // takes its error colour rather than a hardcoded red.
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            child: Text(l10n.discardChangesButton),
          ),
        ],
      ),
    );
    // Dismissed by tapping outside: nothing was chosen, so nothing is lost.
    return discard ?? false;
  }
}
