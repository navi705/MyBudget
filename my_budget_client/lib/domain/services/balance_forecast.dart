/// Where the money is heading, read off the money that already moved.
///
/// The dashboard could answer "what do I have" and "what did I spend in
/// March", and nothing at all about the question a savings account is kept
/// for: whether the line is going up, and how far up it gets by the time it
/// matters. This fits a trend to the net-worth history and reads it forward.
///
/// Deliberately a pure function over a list of numbers - no repositories, no
/// currency, no dates beyond the month each point sits on. Everything that can
/// be argued about (which accounts count, which currency they are priced in,
/// how far back to look) is settled by the caller, so what is left here can be
/// checked against arithmetic done by hand.
library;

import 'dart:math' as math;

/// Which shape is fitted through the history.
enum ForecastModel {
  /// A straight line: the same amount added every month.
  ///
  /// What a salary looks like. Honest about a balance that grows by saving,
  /// and says nothing about returns.
  linear,

  /// A fixed percentage every month, fitted as a straight line through the
  /// logarithm of the balance.
  ///
  /// What an invested balance looks like. Only defined while every point is
  /// positive - the logarithm of a debt is not a number - so [fitForecast]
  /// returns null for a history that crossed zero rather than quietly dropping
  /// the months that did.
  exponential,
}

/// One month of history: the net worth at the end of [month].
class ForecastPoint {
  const ForecastPoint({required this.month, required this.value});

  /// Midnight on the first day of the month this figure belongs to.
  final DateTime month;

  /// Net worth, in whatever single currency the caller priced the series in.
  final double value;

  @override
  String toString() => 'ForecastPoint($month, $value)';
}

/// The balance the trend reaches at one point in the future.
class ForecastProjection {
  const ForecastProjection({
    required this.monthsAhead,
    required this.date,
    required this.value,
    required this.low,
    required this.high,
  });

  /// Months past the last month of the history.
  final int monthsAhead;

  /// The month [value] describes.
  final DateTime date;

  /// The trend's own answer.
  final double value;

  /// Bottom of the prediction interval - see [BalanceForecast.confidence].
  final double low;

  /// Top of the prediction interval.
  final double high;
}

/// A fitted trend and what it says about the future.
class BalanceForecast {
  const BalanceForecast({
    required this.model,
    required this.history,
    required this.fitted,
    required this.perMonth,
    required this.rSquared,
    required this.projections,
  });

  final ForecastModel model;

  /// The series that was fitted, oldest first.
  final List<ForecastPoint> history;

  /// The trend's own value at each month of [history] - the line drawn through
  /// the points, which is what makes a bad fit visible instead of arguable.
  final List<ForecastPoint> fitted;

  /// The monthly step of the trend: money per month under
  /// [ForecastModel.linear], a growth *rate* (0.01 being +1%) under
  /// [ForecastModel.exponential].
  final double perMonth;

  /// How much of the movement the trend accounts for, 0 to 1.
  ///
  /// Shown rather than hidden because it is the only thing separating a
  /// forecast from a guess: a balance that jumps around leaves this near zero,
  /// and a ten-year number computed from it deserves to be read as fiction.
  final double rSquared;

  /// Ordered by [ForecastProjection.monthsAhead].
  final List<ForecastProjection> projections;

  /// The share of outcomes the low/high band is meant to cover.
  static const double confidence = 0.95;

  /// The multiplier on the standard error behind that share.
  ///
  /// The normal approximation rather than a t distribution: the table would
  /// have to be carried for a correction that only matters for a handful of
  /// months of history, and a history that short already reports a weak fit.
  static const double z = 1.96;
}

/// The fewest points a trend can be fitted through.
///
/// Two points define a line exactly, leaving no residual to size an interval
/// with and no way to tell a trend from a coincidence.
const int minimumForecastPoints = 3;

/// Fits [model] through [history] and reads it forward to [horizonMonths].
///
/// Returns null when there is nothing to fit: fewer than
/// [minimumForecastPoints] months, every point on the same month, or - for
/// [ForecastModel.exponential] - a balance that was ever zero or negative.
BalanceForecast? fitForecast(
  List<ForecastPoint> history, {
  ForecastModel model = ForecastModel.linear,
  List<int> horizonMonths = const [12, 60, 120],
}) {
  if (history.length < minimumForecastPoints) return null;

  final sorted = [...history]..sort((a, b) => a.month.compareTo(b.month));
  final origin = sorted.first.month;

  // Months since the first point, not the index in the list: a gap in the
  // history is a real gap, and treating "January, February, November" as three
  // consecutive steps would flatten the trend by a factor of four.
  final xs = [
    for (final point in sorted) monthsBetween(origin, point.month).toDouble(),
  ];

  final isLog = model == ForecastModel.exponential;
  if (isLog && sorted.any((point) => point.value <= 0)) return null;

  final ys = [
    for (final point in sorted) isLog ? math.log(point.value) : point.value,
  ];

  final n = xs.length;
  final meanX = xs.reduce((a, b) => a + b) / n;
  final meanY = ys.reduce((a, b) => a + b) / n;

  var sxx = 0.0;
  var sxy = 0.0;
  for (var i = 0; i < n; i++) {
    final dx = xs[i] - meanX;
    sxx += dx * dx;
    sxy += dx * (ys[i] - meanY);
  }
  // Every point on one month: no run to measure a slope along.
  if (sxx == 0) return null;

  final slope = sxy / sxx;
  final intercept = meanY - slope * meanX;

  double lineAt(double x) => intercept + slope * x;

  // The residual sum of squares, and the total it is measured against. Both in
  // whatever space the fit happened in - for the exponential model that is the
  // logarithm, so its r-squared answers "how steadily did it compound", which
  // is the question that model is being asked.
  var sse = 0.0;
  var sst = 0.0;
  for (var i = 0; i < n; i++) {
    final residual = ys[i] - lineAt(xs[i]);
    sse += residual * residual;
    final deviation = ys[i] - meanY;
    sst += deviation * deviation;
  }

  // A balance that sat at one figure all year has nothing to explain: the line
  // goes through every point, and calling that a perfect fit is the truthful
  // answer - but 0/0 is not a number.
  final rSquared = sst == 0 ? 1.0 : (1 - sse / sst).clamp(0.0, 1.0).toDouble();

  // n - 2: a line spends two degrees of freedom, so three points leave one.
  final residualStdDev = math.sqrt(sse / (n - 2));

  double unwrap(double value) => isLog ? math.exp(value) : value;

  final lastMonth = sorted.last.month;
  final lastX = xs.last;

  final projections = <ForecastProjection>[];
  for (final months in horizonMonths) {
    final x = lastX + months;
    final centre = lineAt(x);

    // The band widens with distance from the middle of the history, which is
    // the point of drawing it: a ten-year figure extrapolated from two years
    // is arithmetic rather than knowledge, and this is where that shows.
    final dx = x - meanX;
    final standardError =
        residualStdDev * math.sqrt(1 + 1 / n + (dx * dx) / sxx);
    final margin = BalanceForecast.z * standardError;

    projections.add(
      ForecastProjection(
        monthsAhead: months,
        date: DateTime(lastMonth.year, lastMonth.month + months, 1),
        value: unwrap(centre),
        low: unwrap(centre - margin),
        high: unwrap(centre + margin),
      ),
    );
  }

  return BalanceForecast(
    model: model,
    history: sorted,
    fitted: [
      for (var i = 0; i < n; i++)
        ForecastPoint(month: sorted[i].month, value: unwrap(lineAt(xs[i]))),
    ],
    // Under the exponential model the slope lives in log space, where it is
    // the logarithm of the monthly growth factor.
    perMonth: isLog ? math.exp(slope) - 1 : slope,
    rSquared: rSquared,
    projections: projections,
  );
}

/// Whether [history] grew by money being put in rather than by money earning
/// money — in which case a compounding rate fitted to it is an artefact.
///
/// [ForecastModel.exponential] asks "what percentage does this balance add
/// every month", and on a savings balance the answer is arithmetic with no
/// meaning behind it. A salary of the same size every month is a large share of
/// a balance that started near zero and a small share of the same balance three
/// years later, so the fit reads the early months as explosive growth and the
/// rate it settles on is really a statement about how small the account used to
/// be. Compounded over ten years that turns a 385-a-month habit into a seven
/// figure sum, which is where this was noticed.
///
/// The two cases are told apart by what stays steady. Money paid in is steady
/// in currency - the same salary, the same transfer - and its share of the
/// balance falls as the balance grows. Money earned by the balance is steady as
/// a *share* - interest, dividends and gains recorded as income all scale with
/// what is held - and its size in currency grows. So both are measured on the
/// same footing, as spread relative to their own average, and whichever varies
/// less is the one describing the account.
///
/// Answers true when it cannot tell: too few usable steps, a balance that spent
/// the history at or below zero, or one that on average did not move at all.
/// The cost of being wrong is not symmetric - a compounding rate offered where
/// none exists is read as a forecast, while a compounding rate withheld from an
/// account that really does compound costs a toggle.
bool growthIsContributionDriven(List<ForecastPoint> history) {
  if (history.length < minimumForecastPoints) return true;

  final sorted = [...history]..sort((a, b) => a.month.compareTo(b.month));

  final flows = <double>[];
  final shares = <double>[];
  for (var i = 1; i < sorted.length; i++) {
    final base = sorted[i - 1].value;
    // A share of nothing is not a number, and a share of a debt has the sign
    // upside down. Those steps say nothing either way and are left out.
    if (base <= 0) continue;
    final flow = sorted[i].value - base;
    flows.add(flow);
    shares.add(flow / base);
  }
  // One step has no spread to speak of.
  if (flows.length < 2) return true;

  final flowSpread = _relativeSpread(flows);
  final shareSpread = _relativeSpread(shares);
  if (flowSpread == null || shareSpread == null) return true;

  return flowSpread <= shareSpread;
}

/// Standard deviation over the size of the average, or null when the average is
/// zero and the ratio is undefined.
///
/// Relative rather than absolute because the two series being compared are not
/// in the same unit - one is currency, the other a fraction - and only the
/// ratio of spread to level can be held against each other.
double? _relativeSpread(List<double> values) {
  final n = values.length;
  final mean = values.reduce((a, b) => a + b) / n;
  if (mean == 0) return null;

  var sumSquares = 0.0;
  for (final value in values) {
    final deviation = value - mean;
    sumSquares += deviation * deviation;
  }
  return math.sqrt(sumSquares / n) / mean.abs();
}

/// Net worth at the end of each month, walked back from what is held today.
///
/// [monthlyFlows] is what the transactions of each month add up to, priced in
/// the same currency as [currentNetWorth]. The balance at the end of a month is
/// today's balance minus everything that happened after it, which is the only
/// definition that agrees with the figure on the accounts screen - a series
/// summed forward from an opening balance drifts away from it by every
/// transaction the two disagree about.
///
/// [months] caps how far back the series goes. A history is not more useful for
/// being longer: a job change three years ago says nothing about next year, and
/// including it drags the line towards a slope that has stopped applying.
List<ForecastPoint> netWorthHistory({
  required double currentNetWorth,
  required Map<DateTime, double> monthlyFlows,
  required DateTime now,
  int months = 36,
}) {
  if (months < 1) return const [];

  // Keys arrive from a SQL bucket and from tests; normalising here means the
  // walk below can look a month up by identity of value rather than hoping
  // both sides picked the same day and time of day.
  final flows = <DateTime, double>{};
  for (final entry in monthlyFlows.entries) {
    final month = DateTime(entry.key.year, entry.key.month, 1);
    flows[month] = (flows[month] ?? 0.0) + entry.value;
  }

  final thisMonth = DateTime(now.year, now.month, 1);
  final points = <ForecastPoint>[];
  var running = currentNetWorth;

  // Backwards: this month's own flows come off first, which gives the balance
  // at the end of last month, and so on.
  for (var i = 0; i < months; i++) {
    final month = DateTime(thisMonth.year, thisMonth.month - i, 1);
    points.add(ForecastPoint(month: month, value: running));
    running -= flows[month] ?? 0.0;
  }

  // Months before the first transaction are the same figure repeated, and a
  // run of identical points is a flat trend nobody lived through - long enough
  // and it drags the slope towards zero on its own. The series starts one
  // month before the oldest month that actually moved: that point is the level
  // the first move started from, and dropping it would hide the first step.
  DateTime? oldestMoved;
  for (final entry in flows.entries) {
    if (entry.value == 0) continue;
    if (oldestMoved == null || entry.key.isBefore(oldestMoved)) {
      oldestMoved = entry.key;
    }
  }
  //
  // Nothing moved at all: every point is the same figure, which is not a
  // history of anything. Returning it would fit a flat line through it and
  // report a perfect fit - a confident forecast of "exactly this, forever",
  // built from no evidence. Empty says what is actually known.
  if (oldestMoved == null) return const [];

  final firstKept = DateTime(oldestMoved.year, oldestMoved.month - 1, 1);
  final trimmed = points
      .where((point) => !point.month.isBefore(firstKept))
      .toList();

  return trimmed.reversed.toList();
}

/// Whole months from [from] to [to], ignoring the day of the month.
int monthsBetween(DateTime from, DateTime to) =>
    (to.year - from.year) * 12 + (to.month - from.month);
