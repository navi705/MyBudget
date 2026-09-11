import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Pull-to-refresh for a list a bloc fills.
///
/// Nothing in the app could be refreshed by hand: a list that came back stale
/// or empty after a failed load had no gesture behind it, and the only way to
/// reload was to leave the screen and come back.
///
/// The spinner is held until the reload actually lands rather than dropped on
/// the next frame - [RefreshIndicator] takes the future as the promise that
/// something is happening, and a future that completes immediately makes the
/// gesture look like it did nothing.
class BlocRefreshIndicator<B extends StateStreamable<S>, S>
    extends StatelessWidget {
  const BlocRefreshIndicator({
    required this.onRefresh,
    required this.isDone,
    required this.child,
    this.notificationPredicate,
    this.displacement,
    super.key,
  });

  /// Dispatches the reload. Called once per pull.
  final VoidCallback onRefresh;

  /// Whether [state] is the reload having landed - success or failure alike,
  /// since a failure that never released the spinner would leave the list
  /// pinned under it.
  final bool Function(S state) isDone;

  /// Which scroll notifications the pull may start from, if not the default.
  ///
  /// A list that pages in both directions needs this: while there are older
  /// entries still to load above, a drag at the top means "show me those", and
  /// only once nothing is left above it can mean "reload".
  final bool Function(ScrollNotification notification)? notificationPredicate;

  /// Where the spinner settles, measured from the top of [child].
  ///
  /// A screen whose header sits inside the indicator needs this: at the
  /// default the spinner lands on top of that header and covers a control the
  /// user is looking at while they drag.
  final double? displacement;

  final Widget child;

  /// How long the spinner may wait for a state that never comes.
  ///
  /// A load that hangs is a bug, but a spinner that hangs with it is one the
  /// user cannot get out of without killing the screen.
  static const Duration _timeout = Duration(seconds: 15);

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      displacement: displacement ?? 40.0,
      notificationPredicate:
          notificationPredicate ?? defaultScrollNotificationPredicate,
      onRefresh: () async {
        final bloc = context.read<B>();
        onRefresh();
        try {
          await bloc.stream.firstWhere(isDone).timeout(_timeout);
        } on TimeoutException {
          // Nothing to report: the list keeps whatever it had, and the pull can
          // simply be repeated.
        } on StateError {
          // The bloc closed under the gesture - the screen is going away.
        }
      },
      child: child,
    );
  }
}
