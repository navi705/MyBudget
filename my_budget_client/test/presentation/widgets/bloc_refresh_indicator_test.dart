// Pull-to-refresh used to not exist: a list left stale by a failed load had no
// gesture behind it, and reloading meant leaving the screen and coming back.
//
// These tests pin what the shared indicator promises: the pull dispatches the
// reload once, the spinner stays up until the reload actually lands (success or
// failure alike), a reload that never lands still gives the spinner back, and a
// screen that owns the top-of-list drag for something else can keep it.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/presentation/widgets/generic/bloc_refresh_indicator.dart';

enum _Status { loading, success, failure }

/// Stands in for a screen's bloc: the reload is dispatched from outside and
/// lands only when the test says so, which is the timing the indicator is
/// supposed to follow.
class _ListCubit extends Cubit<_Status> {
  _ListCubit() : super(_Status.success);

  void startReload() => emit(_Status.loading);

  void land(_Status status) => emit(status);
}

/// Pumps the indicator over a short list.
///
/// The list is deliberately shorter than the viewport: that is the case the
/// default physics swallow, and the caller pairs it with
/// [AlwaysScrollableScrollPhysics] exactly as the screens do.
Future<int Function()> _pumpIndicator(
  WidgetTester tester,
  _ListCubit cubit, {
  bool Function(ScrollNotification notification)? notificationPredicate,
}) async {
  var refreshes = 0;
  await tester.pumpWidget(
    MaterialApp(
      home: BlocProvider<_ListCubit>.value(
        value: cubit,
        child: Scaffold(
          body: BlocRefreshIndicator<_ListCubit, _Status>(
            onRefresh: () {
              refreshes++;
              cubit.startReload();
            },
            isDone: (state) =>
                state == _Status.success || state == _Status.failure,
            notificationPredicate: notificationPredicate,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [SizedBox(height: 80, child: Text('row'))],
            ),
          ),
        ),
      ),
    ),
  );
  return () => refreshes;
}

/// Drags the list down far enough to arm the pull, then lets the indicator
/// settle into its spinning state.
Future<void> _pull(WidgetTester tester) async {
  await tester.drag(find.byType(ListView), const Offset(0, 300));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  late _ListCubit cubit;

  setUp(() => cubit = _ListCubit());
  tearDown(() => cubit.close());

  group('pull to refresh over a bloc', () {
    testWidgets('dispatches the reload once and waits for it', (tester) async {
      final refreshes = await _pumpIndicator(tester, cubit);

      await _pull(tester);

      expect(refreshes(), 1);
      // Still spinning: the reload has been asked for but has not landed, and
      // an indicator that dropped here would read as "nothing happened".
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);

      cubit.land(_Status.success);
      await tester.pumpAndSettle();

      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });

    testWidgets('a failed reload releases the spinner too', (tester) async {
      await _pumpIndicator(tester, cubit);
      await _pull(tester);

      cubit.land(_Status.failure);
      await tester.pumpAndSettle();

      // The list keeps whatever it had, but nothing is pinned under a spinner
      // that would never end.
      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });

    testWidgets('a reload that never lands times out', (tester) async {
      await _pumpIndicator(tester, cubit);
      await _pull(tester);

      expect(find.byType(RefreshProgressIndicator), findsOneWidget);

      // A hung load is a bug; a spinner hung with it is one the user cannot get
      // out of without killing the screen.
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();

      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });

    testWidgets('a rejected notification leaves the drag alone', (
      tester,
    ) async {
      // What the transactions list does while there are older entries left to
      // page in above: the top-of-list drag belongs to that, not to a reload.
      final refreshes = await _pumpIndicator(
        tester,
        cubit,
        notificationPredicate: (notification) => false,
      );

      await _pull(tester);

      expect(refreshes(), 0);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });
  });
}
