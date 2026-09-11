// Material asks for 48dp on anything a finger presses: a touch lands over a
// ~9mm pad whose centre the system only estimates, so a smaller control is hit
// by luck rather than by aim. On a mouse this is invisible - the cursor is
// exact - which is how these four shrank without anyone noticing.
//
// The four sit in pairs, which is what made them worth fixing rather than
// worth noting: the day/month/year steps are three buttons in a row, and the
// month/year switch is two segments touching, so a miss did not do nothing, it
// did the neighbour's job.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/core/enums/filter_enums.dart';
import 'package:my_budget_client/presentation/widgets/calendar_step_picker.dart';
import 'package:my_budget_client/presentation/widgets/dashboard/dashboard_currency_selector.dart';
import 'package:my_budget_client/presentation/widgets/dashboard/dashboard_header.dart';

import '../test_app.dart';

/// The smallest a touch target may be, in logical pixels.
const double _minTapTarget = 48;

/// Every hit of [finder], so a row of buttons is checked button by button
/// rather than as the box that happens to contain them.
void _expectTappable(WidgetTester tester, Finder finder, String what) {
  final elements = finder.evaluate();
  expect(elements, isNotEmpty, reason: '$what: nothing found to measure');
  for (var i = 0; i < elements.length; i++) {
    expect(
      tester.getSize(finder.at(i)).height,
      greaterThanOrEqualTo(_minTapTarget),
      reason: '$what #$i is under $_minTapTarget dp tall',
    );
  }
}

void main() {
  testWidgets('the date picker keeps its mode and step buttons tappable', (
    tester,
  ) async {
    final l10n = await loadL10n();
    await pumpAppWidget(
      tester,
      CalendarStepPicker(
        initialDate: DateTime(2026, 9, 8),
        initialStep: DateStep.day,
        initialFilterMode: FilterMode.date,
        onApply: (date, range, step, mode) {},
      ),
      surfaceSize: const Size(411, 900),
    );

    for (final label in [
      l10n.pickerSingleDate,
      l10n.pickerRange,
      l10n.dateStepDay,
      l10n.dateStepMonth,
      l10n.dateStepYear,
    ]) {
      _expectTappable(
        tester,
        find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
        label,
      );
    }
  });

  testWidgets('the dashboard header keeps its three controls tappable', (
    tester,
  ) async {
    await pumpAppWidget(
      tester,
      wrapWithBlocs(
        DashboardHeader(
          selectedDay: DateTime(2026, 9, 8),
          dateStep: DateStep.month,
          currencyCode: 'USD',
          availableCurrencies: const ['USD', 'EUR'],
          onPrevious: () {},
          onNext: () {},
          onTitleTap: () {},
          onCurrencySelected: (_) {},
          onDateStepChanged: (_) {},
        ),
        // `MultiLevelTooltip` wraps all three controls and reads this.
        settingsBloc: createSettingsBloc(),
      ),
      surfaceSize: const Size(411, 900),
    );

    _expectTappable(
      tester,
      find.byType(SegmentedButton<DateStep>),
      'month/year switch',
    );
    _expectTappable(
      tester,
      find.byType(DashboardCurrencySelector),
      'currency selector',
    );
    // The period title and the currency code are the two animated boxes in the
    // header, and both are pressed rather than merely read.
    _expectTappable(
      tester,
      find.byType(AnimatedContainer),
      'header animated targets',
    );
  });
}
