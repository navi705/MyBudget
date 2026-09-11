// The Forecast tab, checked against series whose answer is arithmetic.
//
// The service behind this widget is already pinned in
// test/domain/services/balance_forecast_test.dart; what is left to get wrong is
// everything between the numbers and the screen - which figure goes on which
// card, whether the caveat is shown when the fit does not support the figures,
// and whether the compound model is offered for a balance it cannot describe.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/core/utils/money_formatter.dart';
import 'package:my_budget_client/presentation/widgets/dashboard/balance_forecast_widget.dart';

import '../test_app.dart';

final _now = DateTime(2025, 6, 15);

/// The rendered amount exactly as the cards write it.
///
/// Built through [MoneyFormatter] rather than typed out: the group separator is
/// a no-break space, so a literal would pin the formatter's spelling instead of
/// the forecast.
String _amount(double value) => '${MoneyFormatter.format(value, 'EUR')} EUR';

/// [count] months back from May 2025, each adding [step].
Map<DateTime, double> _steadyFlows({double step = 500, int count = 12}) => {
  for (var i = 0; i < count; i++) DateTime(2025, 6 - i, 1): step,
};

Future<void> _pump(
  WidgetTester tester, {
  double currentNetWorth = 10000,
  Map<DateTime, double>? flows,
  Size surfaceSize = const Size(1000, 2000),
}) async {
  await pumpAppWidget(
    tester,
    BalanceForecastWidget(
      currentNetWorth: currentNetWorth,
      monthlyNetFlows: flows ?? _steadyFlows(),
      currencyCode: 'EUR',
      now: _now,
    ),
    surfaceSize: surfaceSize,
  );
  await tester.pumpAndSettle();
}

/// The years the chart's bottom axis actually writes out, in order.
///
/// Read off the rendered text rather than off the chart's configuration: what
/// matters is how many four-digit numbers end up side by side in a 300-pixel
/// strip, and that is a question about the widgets, not about the interval
/// they were computed from.
List<int> _axisYears(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((text) => text.data)
    .whereType<String>()
    .where((data) => RegExp(r'^\d{4}$').hasMatch(data))
    .map(int.parse)
    .toList();

void main() {
  group('BalanceForecastWidget', () {
    // 10 000 today off twelve months of +500, so the line is 500 a month with
    // nothing left over: a year on is 16 000, five years 40 000, ten 70 000.
    testWidgets('reads the three horizons off a straight line', (tester) async {
      await _pump(tester);
      final l10n = await loadL10n();

      expect(find.text(l10n.forecastHorizon1Year), findsOneWidget);
      expect(find.text(l10n.forecastHorizon5Years), findsOneWidget);
      expect(find.text(l10n.forecastHorizon10Years), findsOneWidget);

      expect(find.text(_amount(16000)), findsOneWidget);
      expect(find.text(_amount(40000)), findsOneWidget);
      expect(find.text(_amount(70000)), findsOneWidget);
    });

    testWidgets('prints the monthly step behind those figures', (tester) async {
      await _pump(tester);
      final l10n = await loadL10n();

      expect(find.text(l10n.forecastPerMonthLabel), findsOneWidget);
      expect(find.text('+${_amount(500)}'), findsOneWidget);
      // Thirteen points: twelve months that moved, plus the level the first of
      // them started from.
      expect(find.text(l10n.forecastHistoryMonths(13)), findsOneWidget);
    });

    testWidgets('says how much of the movement the trend explains', (
      tester,
    ) async {
      await _pump(tester);
      final l10n = await loadL10n();

      expect(find.text(l10n.forecastFitLabel), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      // A line with nothing left to explain has no caveat to give.
      expect(find.text(l10n.forecastWeakFit), findsNothing);
    });

    testWidgets('warns when the balance is too irregular to extrapolate', (
      tester,
    ) async {
      // Alternating months of +4000 and -3900: the balance ends up near where
      // it started, and no straight line describes the path.
      await _pump(
        tester,
        flows: {
          for (var i = 0; i < 12; i++)
            DateTime(2025, 6 - i, 1): i.isEven ? 4000.0 : -3900.0,
        },
      );
      final l10n = await loadL10n();

      expect(find.text(l10n.forecastWeakFit), findsOneWidget);
    });

    testWidgets('will not offer compound growth on a balance that went '
        'through zero', (tester) async {
      // Walking back from 500 through +2000 a month puts the earlier months
      // deep in the red, and the logarithm of a debt is not a number.
      await _pump(
        tester,
        currentNetWorth: 500,
        flows: _steadyFlows(step: 2000),
      );
      final l10n = await loadL10n();

      final compound = find.ancestor(
        of: find.text(l10n.forecastModelCompound),
        matching: find.byType(TextButton),
      );
      expect(compound, findsOneWidget);
      expect(tester.widget<TextButton>(compound).enabled, isFalse);
      // The linear forecast is still drawn - the model is unavailable, not the
      // tab.
      expect(find.text(l10n.forecastHorizon1Year), findsOneWidget);
    });

    // A percentage fitted to a balance that grows by being paid into says how
    // small the account used to be, not what it earns: +4.21% a month off a
    // real 29-month history compounded to 1.8 million in ten years, from a
    // habit of saving 385 a month.
    testWidgets('will not offer compound growth on a balance that grows by '
        'saving', (tester) async {
      // The default fixture is a salary: the same 500 every month.
      await _pump(tester);
      final l10n = await loadL10n();

      final compound = find.ancestor(
        of: find.text(l10n.forecastModelCompound),
        matching: find.byType(TextButton),
      );
      expect(tester.widget<TextButton>(compound).enabled, isFalse);
      // The linear forecast - the honest one for this balance - is untouched.
      expect(find.text(_amount(16000)), findsOneWidget);
    });

    testWidgets('tells a user already on the compound model why it went '
        'away', (tester) async {
      // Doubling every month: a balance that really does compound, so the
      // model is offered and can be selected.
      await _pump(
        tester,
        flows: {
          for (var i = 0; i < 8; i++)
            DateTime(2025, 6 - i, 1): 10000 / (1 << (i + 1)),
        },
      );
      final l10n = await loadL10n();
      await tester.tap(find.text(l10n.forecastModelCompound));
      await tester.pumpAndSettle();

      // The same widget, now given a salary's history - what a new transaction
      // does to this screen. The selection survives; the model does not.
      await _pump(tester);

      expect(find.text(l10n.forecastCompoundContributions), findsOneWidget);
      // And not the other reason, which is about a balance that hit zero.
      expect(find.text(l10n.forecastCompoundUnavailable), findsNothing);
    });

    testWidgets('answers in percent per month under the compound model', (
      tester,
    ) async {
      // Doubling every month, exactly: 10 000 now, half that last month, and
      // so on back. The monthly rate reads as +100%.
      await _pump(
        tester,
        flows: {
          for (var i = 0; i < 8; i++)
            DateTime(2025, 6 - i, 1): 10000 / (1 << (i + 1)),
        },
      );
      final l10n = await loadL10n();

      await tester.tap(find.text(l10n.forecastModelCompound));
      await tester.pumpAndSettle();

      expect(find.text('+100.00%'), findsOneWidget);
    });

    testWidgets('offers nothing to forecast from an untouched balance', (
      tester,
    ) async {
      await _pump(tester, flows: const {});
      final l10n = await loadL10n();

      expect(find.text(l10n.forecastNotEnoughHistory), findsOneWidget);
      expect(find.text(l10n.forecastHorizon1Year), findsNothing);
    });

    // A ten-year forecast drawn over a year of history spans twelve years.
    // Labelled one a year - which is what the axis did - that is twelve
    // four-digit numbers along a phone's 300-odd usable pixels, and they ran
    // together into a band of digits. The desktop chart has room for all of
    // them and still gets all of them.
    testWidgets('thins the year labels down to what a phone can read', (
      tester,
    ) async {
      await _pump(tester, surfaceSize: const Size(400, 2000));

      final years = _axisYears(tester);
      expect(years, isNotEmpty);
      for (var i = 1; i < years.length; i++) {
        expect(
          years[i] - years[i - 1],
          greaterThan(1),
          reason: 'two labels a year apart do not fit at this width',
        );
      }
      // The axis still says which decade it is covering.
      expect(years.length, greaterThanOrEqualTo(3));
    });

    testWidgets('names every year when the chart is wide enough', (
      tester,
    ) async {
      await _pump(tester, surfaceSize: const Size(1000, 2000));

      final years = _axisYears(tester);
      for (var i = 1; i < years.length; i++) {
        expect(years[i] - years[i - 1], 1);
      }
      expect(years.length, greaterThan(8));
    });

    // Three cards of money do not fit a phone side by side; squeezed into a
    // row every figure becomes an ellipsis.
    testWidgets('stacks the horizon cards on a phone-width screen', (
      tester,
    ) async {
      await _pump(tester, surfaceSize: const Size(400, 2000));

      expect(find.text(_amount(16000)), findsOneWidget);
      expect(find.text(_amount(70000)), findsOneWidget);
    });
  });
}
