// The arithmetic behind the Forecast tab, checked against sums done by hand.
//
// Everything on that tab is one number extrapolated a long way, so the failure
// mode is not a crash: it is a plausible figure that is wrong, on a screen
// whose whole purpose is to be believed. These cases are therefore written
// against series whose answer is known exactly - a line with no noise, a
// balance that doubles on a schedule - rather than against whatever the code
// currently returns.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:my_budget_client/domain/services/balance_forecast.dart';

/// [count] monthly points starting at [start], each [step] above the last.
List<ForecastPoint> _line({
  required double start,
  required double step,
  int count = 12,
  DateTime? from,
}) {
  final origin = from ?? DateTime(2024, 1, 1);
  return [
    for (var i = 0; i < count; i++)
      ForecastPoint(
        month: DateTime(origin.year, origin.month + i, 1),
        value: start + step * i,
      ),
  ];
}

void main() {
  group('fitForecast, linear', () {
    test('reads a straight line back exactly', () {
      final forecast = fitForecast(_line(start: 1000, step: 250));

      expect(forecast, isNotNull);
      expect(forecast!.perMonth, closeTo(250, 1e-9));
      expect(forecast.rSquared, closeTo(1, 1e-9));
    });

    test('carries the line forward by whole years', () {
      // Twelve months of 1000, 1250, ... 3750; another twelve months of 250 a
      // month puts the line at 6750, and ten years at 33 750.
      final forecast = fitForecast(_line(start: 1000, step: 250))!;

      final byHorizon = {
        for (final projection in forecast.projections)
          projection.monthsAhead: projection.value,
      };
      expect(byHorizon[12], closeTo(6750, 1e-6));
      expect(byHorizon[60], closeTo(18750, 1e-6));
      expect(byHorizon[120], closeTo(33750, 1e-6));
    });

    test('dates each projection to the month it describes', () {
      final forecast = fitForecast(
        _line(start: 1000, step: 250, from: DateTime(2024, 1, 1)),
      )!;

      // The history ends in December 2024, so a year out is December 2025.
      final oneYear = forecast.projections.firstWhere(
        (projection) => projection.monthsAhead == 12,
      );
      expect(oneYear.date, DateTime(2025, 12, 1));
    });

    test('measures the run in months, not in points', () {
      // A gap in the history is a real gap. Read as three consecutive steps,
      // this series would report a slope of 500 a month instead of 100.
      final forecast = fitForecast([
        ForecastPoint(month: DateTime(2024, 1, 1), value: 1000),
        ForecastPoint(month: DateTime(2024, 2, 1), value: 1100),
        ForecastPoint(month: DateTime(2024, 11, 1), value: 2000),
      ])!;

      expect(forecast.perMonth, closeTo(100, 1e-9));
      expect(forecast.rSquared, closeTo(1, 1e-9));
    });

    test('reports a weak fit for a balance that jumps around', () {
      // Same start and end as a clean line, nothing in between agreeing.
      final forecast = fitForecast([
        ForecastPoint(month: _jan, value: 1000),
        ForecastPoint(month: _feb, value: 4000),
        ForecastPoint(month: _mar, value: 1200),
        ForecastPoint(month: _apr, value: 3800),
        ForecastPoint(month: _may, value: 1400),
      ])!;

      expect(forecast.rSquared, lessThan(0.2));
    });

    test('widens the band with the distance forecast', () {
      final forecast = fitForecast([
        ForecastPoint(month: _jan, value: 1000),
        ForecastPoint(month: _feb, value: 1400),
        ForecastPoint(month: _mar, value: 1150),
        ForecastPoint(month: _apr, value: 1600),
        ForecastPoint(month: _may, value: 1500),
      ])!;

      double width(int months) {
        final projection = forecast.projections.firstWhere(
          (p) => p.monthsAhead == months,
        );
        expect(projection.low, lessThan(projection.value));
        expect(projection.high, greaterThan(projection.value));
        return projection.high - projection.low;
      }

      expect(width(120), greaterThan(width(60)));
      expect(width(60), greaterThan(width(12)));
    });

    test('leaves no band around a line with nothing to explain', () {
      final forecast = fitForecast(_line(start: 1000, step: 250))!;
      final oneYear = forecast.projections.first;

      expect(oneYear.high - oneYear.low, closeTo(0, 1e-6));
    });

    test('draws the fitted line through every month of the history', () {
      final forecast = fitForecast(_line(start: 1000, step: 250))!;

      expect(forecast.fitted, hasLength(forecast.history.length));
      for (var i = 0; i < forecast.fitted.length; i++) {
        expect(forecast.fitted[i].month, forecast.history[i].month);
        expect(forecast.fitted[i].value, closeTo(1000 + 250 * i, 1e-6));
      }
    });

    test('handles a falling balance', () {
      final forecast = fitForecast(_line(start: 5000, step: -100))!;

      expect(forecast.perMonth, closeTo(-100, 1e-9));
      expect(forecast.projections.first.value, closeTo(2700, 1e-6));
    });
  });

  group('fitForecast, refusals', () {
    test('will not fit two points', () {
      expect(
        fitForecast(_line(start: 1000, step: 100, count: 2)),
        isNull,
      );
    });

    test('will not fit a history that all lands on one month', () {
      expect(
        fitForecast([
          ForecastPoint(month: _jan, value: 1000),
          ForecastPoint(month: _jan, value: 1100),
          ForecastPoint(month: _jan, value: 1200),
        ]),
        isNull,
      );
    });

    test('will not compound a balance that touched zero', () {
      // The logarithm of a debt is not a number, and dropping the months that
      // were negative would fit a trend to a history that never happened.
      expect(
        fitForecast(
          [
            ForecastPoint(month: _jan, value: 1000),
            ForecastPoint(month: _feb, value: 0),
            ForecastPoint(month: _mar, value: 1200),
          ],
          model: ForecastModel.exponential,
        ),
        isNull,
      );
    });
  });

  group('fitForecast, exponential', () {
    /// A balance growing by exactly 10% a month.
    List<ForecastPoint> compounding({int count = 12}) => [
      for (var i = 0; i < count; i++)
        ForecastPoint(
          month: DateTime(2024, 1 + i, 1),
          value: 1000 * math.pow(1.1, i).toDouble(),
        ),
    ];

    test('reads the monthly rate back as a rate', () {
      final forecast = fitForecast(
        compounding(),
        model: ForecastModel.exponential,
      )!;

      expect(forecast.perMonth, closeTo(0.1, 1e-9));
      expect(forecast.rSquared, closeTo(1, 1e-9));
    });

    test('compounds forward instead of adding', () {
      final forecast = fitForecast(
        compounding(),
        model: ForecastModel.exponential,
      )!;

      // The history ends at 1000 * 1.1^11; a year on is eleven more months of
      // the same 10%.
      final expected = 1000 * math.pow(1.1, 23).toDouble();
      expect(forecast.projections.first.value, closeTo(expected, 1e-6));
    });

    test('keeps the band positive on a positive balance', () {
      // Fitted through the logarithm, so the band comes back through exp() and
      // cannot cross zero - a forecast of "you might owe 40 000" out of a
      // history that never went below zero would be an artefact of the model.
      final noisy = [
        for (var i = 0; i < 8; i++)
          ForecastPoint(
            month: DateTime(2024, 1 + i, 1),
            value: 1000 * math.pow(1.1, i).toDouble() * (i.isEven ? 1.2 : 0.8),
          ),
      ];

      final forecast = fitForecast(noisy, model: ForecastModel.exponential)!;
      for (final projection in forecast.projections) {
        expect(projection.low, greaterThan(0));
      }
    });
  });

  // A compounding rate is only a fact about a balance that earns. Fitted to a
  // balance that grows because money is paid into it, it reads the months when
  // the account was nearly empty as explosive growth and settles on a rate that
  // says how small the account used to be - which, carried ten years forward,
  // turned a 385-a-month saving habit into 1.8 million.
  group('growthIsContributionDriven', () {
    test('a steady amount paid in every month is contributions', () {
      // The shape of a salary: the same 500 whatever the balance is.
      expect(
        growthIsContributionDriven(_line(start: 1000, step: 500)),
        isTrue,
      );
    });

    test('a steady share earned every month is not', () {
      // The shape of an invested balance: 5% a month, so the money added grows
      // with what is held.
      final compounding = [
        for (var i = 0; i < 12; i++)
          ForecastPoint(
            month: DateTime(2024, 1 + i, 1),
            value: 1000 * math.pow(1.05, i).toDouble(),
          ),
      ];

      expect(growthIsContributionDriven(compounding), isFalse);
    });

    test('a salary that varies still reads as contributions', () {
      // Real pay is not identical every month, and the test would be worthless
      // if it only recognised the noiseless case. 500 give or take a fifth,
      // against a balance that triples over the year: the amounts still vary
      // far less than their share of the balance does.
      final wobble = [0.9, 1.15, 0.8, 1.2, 1.0, 0.85, 1.1, 0.95, 1.2, 0.9, 1.05];
      var running = 1000.0;
      final points = <ForecastPoint>[
        ForecastPoint(month: DateTime(2024, 1, 1), value: running),
      ];
      for (var i = 0; i < wobble.length; i++) {
        running += 500 * wobble[i];
        points.add(
          ForecastPoint(month: DateTime(2024, 2 + i, 1), value: running),
        );
      }

      expect(growthIsContributionDriven(points), isTrue);
    });

    test('says contributions when there is nothing to tell it from', () {
      // Two points leave one step, and one step has no spread to compare.
      expect(
        growthIsContributionDriven(_line(start: 1000, step: 500, count: 2)),
        isTrue,
      );
    });

    test('says contributions for a balance that never rose above zero', () {
      // Every step is measured against the balance it grew from, and a share
      // of a debt has the sign upside down. None of these steps can be used,
      // and inventing an answer from none of them is the one thing not to do.
      expect(
        growthIsContributionDriven(_line(start: -5000, step: 300)),
        isTrue,
      );
    });

    test('says contributions for a balance that did not move', () {
      expect(growthIsContributionDriven(_line(start: 1000, step: 0)), isTrue);
    });

    test('says contributions when a year of saving nets out to zero', () {
      // Paid in and spent again in equal measure: the average step is zero, so
      // there is no level to measure a spread against and no growth of any
      // kind to describe.
      final sawtooth = [
        // Odd count, so the ups and the downs are equal in number and the
        // average step is exactly zero.
        for (var i = 0; i < 13; i++)
          ForecastPoint(
            month: DateTime(2024, 1 + i, 1),
            value: i.isEven ? 1000.0 : 1500.0,
          ),
      ];

      expect(growthIsContributionDriven(sawtooth), isTrue);
    });
  });

  group('netWorthHistory', () {
    test('walks back from what is held today', () {
      // 10 000 now; this month added 500, last month added 300.
      final history = netWorthHistory(
        currentNetWorth: 10000,
        monthlyFlows: {
          DateTime(2025, 3, 1): 500,
          DateTime(2025, 2, 1): 300,
        },
        now: DateTime(2025, 3, 17),
      );

      expect(history.map((point) => point.value).toList(), [
        9200, // end of January: before either month's flows
        9500, // end of February
        10000, // now
      ]);
      expect(history.first.month, DateTime(2025, 1, 1));
      expect(history.last.month, DateTime(2025, 3, 1));
    });

    test('starts one month before the first transaction', () {
      // Everything before that is the same figure repeated: a flat run long
      // enough to pull the slope towards zero on its own. The one month kept
      // is the level the first move started from.
      final history = netWorthHistory(
        currentNetWorth: 10000,
        monthlyFlows: {DateTime(2025, 3, 1): 500},
        now: DateTime(2025, 3, 17),
        months: 36,
      );

      expect(history, hasLength(2));
      expect(history.first.month, DateTime(2025, 2, 1));
      expect(history.first.value, 9500);
    });

    test('stops at the number of months asked for', () {
      final flows = {
        for (var i = 0; i < 40; i++) DateTime(2022, 1 + i, 1): 100.0,
      };

      final history = netWorthHistory(
        currentNetWorth: 10000,
        monthlyFlows: flows,
        now: DateTime(2025, 4, 10),
        months: 12,
      );

      expect(history, hasLength(12));
      expect(history.last.month, DateTime(2025, 4, 1));
      expect(history.first.month, DateTime(2024, 5, 1));
    });

    test('adds up flows filed under different days of the same month', () {
      // The SQL bucket and a hand-built map do not have to agree on which day
      // of the month stands for it.
      final history = netWorthHistory(
        currentNetWorth: 1000,
        monthlyFlows: {
          DateTime(2025, 3, 1): 100,
          DateTime(2025, 3, 28, 13, 45): 400,
          DateTime(2025, 2, 1): 200,
        },
        now: DateTime(2025, 3, 31),
      );

      expect(history.last.value, 1000);
      expect(history[history.length - 2].value, 500);
    });

    test('is empty when the balance never moved', () {
      // No transaction in the window at all. The same figure repeated is not a
      // history, and a trend fitted through it would report a flat line at
      // 100% confidence out of no evidence whatsoever.
      expect(
        netWorthHistory(
          currentNetWorth: 1000,
          monthlyFlows: const {},
          now: DateTime(2025, 3, 17),
          months: 36,
        ),
        isEmpty,
      );
    });

    test('is empty when nothing is asked for', () {
      expect(
        netWorthHistory(
          currentNetWorth: 1000,
          monthlyFlows: const {},
          now: DateTime(2025, 3, 1),
          months: 0,
        ),
        isEmpty,
      );
    });
  });
}

final _jan = DateTime(2024, 1, 1);
final _feb = DateTime(2024, 2, 1);
final _mar = DateTime(2024, 3, 1);
final _apr = DateTime(2024, 4, 1);
final _may = DateTime(2024, 5, 1);
