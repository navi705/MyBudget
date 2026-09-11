// Leaving a form used to be silent. The back arrow, the system gesture and the
// Escape key all popped the screen and took whatever was typed with them, and
// nothing in the app carried a `PopScope` at all - so a mistyped key on a half
// filled transaction was the end of it.
//
// These tests pin the three halves of the fix together: the guard asks before
// a pop it should ask about, stays out of the way of one it should not, and
// the Escape key reaches it rather than popping around it.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:my_budget_client/l10n/app_localizations.dart';
import 'package:my_budget_client/presentation/widgets/scaffold_with_escape_back.dart';
import 'package:my_budget_client/presentation/widgets/unsaved_changes_guard.dart';

import '../test_app.dart';

/// A form whose dirtiness the test drives directly.
///
/// [dirty] is read through the guard's callback, and the "type" button changes
/// it *without* a `setState`: a keystroke in a real form goes to a controller
/// or a bloc, not to a rebuild of the screen the guard wraps, so a guard that
/// read the flag at build time would still be holding the value it saw when
/// the form opened.
class _FormScreen extends StatefulWidget {
  const _FormScreen();

  @override
  State<_FormScreen> createState() => _FormScreenState();
}

class _FormScreenState extends State<_FormScreen> {
  bool _dirty = false;

  @override
  Widget build(BuildContext context) {
    return EscapeBackHandler(
      child: UnsavedChangesGuard(
        hasChanges: () => _dirty,
        child: Scaffold(
          appBar: AppBar(title: const Text('form')),
          body: Column(
            children: [
              TextButton(
                onPressed: () => _dirty = true,
                child: const Text('type'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

GoRouter _router() => GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/',
      builder: (context, state) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => context.push('/form'),
            child: const Text('open'),
          ),
        ),
      ),
      routes: [
        GoRoute(path: 'form', builder: (context, state) => const _FormScreen()),
      ],
    ),
  ],
);

/// Opens the form, optionally after making it dirty.
Future<AppLocalizations> _openForm(
  WidgetTester tester, {
  bool dirty = false,
}) async {
  await pumpRouterApp(tester, _router(), surfaceSize: const Size(900, 1200));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();

  if (dirty) {
    await tester.tap(find.text('type'));
    await tester.pumpAndSettle();
  }
  return loadL10n();
}

/// The app bar's back arrow - the same `maybePop` the system gesture uses.
Future<void> _tapBack(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
}

void main() {
  group('a form guarded against losing its edits', () {
    testWidgets('lets an untouched form go without asking', (tester) async {
      final l10n = await _openForm(tester);

      await _tapBack(tester);

      expect(find.text(l10n.unsavedChangesTitle), findsNothing);
      expect(find.text('form'), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('asks before a pop that would lose edits', (tester) async {
      final l10n = await _openForm(tester, dirty: true);

      await _tapBack(tester);

      expect(find.text(l10n.unsavedChangesTitle), findsOneWidget);
      expect(find.text(l10n.unsavedChangesMessage), findsOneWidget);
      // Still on the form: nothing is thrown away before the answer is in.
      expect(find.text('form'), findsOneWidget);
    });

    testWidgets('keep editing leaves the form exactly where it was', (
      tester,
    ) async {
      final l10n = await _openForm(tester, dirty: true);
      await _tapBack(tester);

      await tester.tap(find.text(l10n.keepEditingButton));
      await tester.pumpAndSettle();

      expect(find.text(l10n.unsavedChangesTitle), findsNothing);
      expect(find.text('form'), findsOneWidget);
    });

    testWidgets('discard pops the form', (tester) async {
      final l10n = await _openForm(tester, dirty: true);
      await _tapBack(tester);

      await tester.tap(find.text(l10n.discardChangesButton));
      await tester.pumpAndSettle();

      expect(find.text('form'), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('dismissing the question keeps the form too', (tester) async {
      final l10n = await _openForm(tester, dirty: true);
      await _tapBack(tester);

      // Tapping the barrier answers nothing, which is not permission to throw
      // the edits away.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(find.text(l10n.unsavedChangesTitle), findsNothing);
      expect(find.text('form'), findsOneWidget);
    });

    // The Escape key popped the route directly, which is the one way out a
    // `PopScope` never sees: the guard would have been dead code for the
    // keyboard.
    testWidgets('the escape key is asked about as well', (tester) async {
      final l10n = await _openForm(tester, dirty: true);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text(l10n.unsavedChangesTitle), findsOneWidget);
      expect(find.text('form'), findsOneWidget);
    });

    testWidgets('escape still leaves an untouched form at once', (
      tester,
    ) async {
      final l10n = await _openForm(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text(l10n.unsavedChangesTitle), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });
  });
}
