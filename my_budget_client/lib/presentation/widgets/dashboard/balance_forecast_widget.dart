import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:my_budget_client/core/extensions/context_extensions.dart';
import 'package:my_budget_client/core/theme/app_spacing.dart';
import 'package:my_budget_client/core/theme/money_colors.dart';
import 'package:my_budget_client/core/utils/money_formatter.dart';
import 'package:my_budget_client/domain/services/balance_forecast.dart';

/// The longest horizon the tab reads out, and the far edge of its chart.
const int _maxHorizonMonths = 120;

/// The three figures the cards show.
const List<int> _cardHorizons = [12, 60, _maxHorizonMonths];

/// Below this, the trend explains so little of the movement that the numbers
/// above it are arithmetic rather than a forecast, and the tab says so.
const double _weakFitThreshold = 0.3;

/// How far back the trend is fitted through.
///
/// Not the whole history: a job change four years ago says nothing about next
/// year, and leaving it in drags the line towards a slope that stopped
/// applying. Three years is long enough to average out a good month and short
/// enough to still be about the present.
const int _historyMonths = 36;

/// Where the balance is heading, fitted through where it has been.
///
/// Everything on this tab is one number carried a long way forward, so the
/// widget is built around making the fit arguable rather than hiding it: the
/// history and the trend are drawn on the same axes, the band around the
/// projection widens with distance, and the r-squared is printed beside the
/// figures instead of behind them.
class BalanceForecastWidget extends StatefulWidget {
  const BalanceForecastWidget({
    super.key,
    required this.currentNetWorth,
    required this.monthlyNetFlows,
    required this.currencyCode,
    this.now,
  });

  /// Everything held today, priced in [currencyCode].
  final double currentNetWorth;

  /// What each month's transactions add up to, keyed on the first of it.
  final Map<DateTime, double> monthlyNetFlows;

  final String currencyCode;

  /// The day the history is walked back from. Injectable so a test does not
  /// have to move the clock.
  final DateTime? now;

  @override
  State<BalanceForecastWidget> createState() => _BalanceForecastWidgetState();
}

class _BalanceForecastWidgetState extends State<BalanceForecastWidget> {
  ForecastModel _model = ForecastModel.linear;

  @override
  Widget build(BuildContext context) {
    final history = netWorthHistory(
      currentNetWorth: widget.currentNetWorth,
      monthlyFlows: widget.monthlyNetFlows,
      now: widget.now ?? DateTime.now(),
      months: _historyMonths,
    );

    // Every month asked for, not just the three on the cards: the band and the
    // projected line are drawn month by month, and a curve through three points
    // 48 months apart is a triangle.
    final horizons = [for (var m = 1; m <= _maxHorizonMonths; m++) m];

    // Whether the compound model can be offered, so the toggle can be disabled
    // with a reason rather than silently producing nothing.
    //
    // Two separate reasons it cannot be offered, and the user is told which.
    // The fit itself fails on a balance that touched zero. It succeeds - and
    // lies - on a balance that grows by being paid into, where the rate it
    // finds is a fact about how small the account used to be rather than about
    // what it earns; see [growthIsContributionDriven].
    final contributionDriven = growthIsContributionDriven(history);
    final compoundPossible =
        !contributionDriven &&
        fitForecast(
              history,
              model: ForecastModel.exponential,
              horizonMonths: const [12],
            ) !=
            null;

    // Not fitted at all when the model it would be fitted with is one this
    // history cannot answer. Withholding it from the toggle is not enough:
    // a compound fit through a savings balance succeeds, so a user who had
    // already switched to it - and whose history became contribution-driven
    // when the next transaction landed - would go on being shown the figure
    // the toggle is now refusing to offer. Null puts the reason on the screen
    // instead, which is the same path a balance that touched zero takes.
    final forecast = _model == ForecastModel.exponential && !compoundPossible
        ? null
        : fitForecast(history, model: _model, horizonMonths: horizons);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kDashboardPaneMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ModelToggle(
                model: _model,
                compoundEnabled: compoundPossible,
                onChanged: (model) => setState(() => _model = model),
              ),
              const SizedBox(height: AppSpacing.lg),
              if (forecast == null)
                _EmptyState(
                  // A history that exists but cannot be compounded is a
                  // different problem from no history at all, and the fix for
                  // it is a different button.
                  reason:
                      !compoundPossible && _model == ForecastModel.exponential
                      ? (contributionDriven
                            ? context.l10n.forecastCompoundContributions
                            : context.l10n.forecastCompoundUnavailable)
                      : null,
                )
              else
                ..._buildForecast(context, forecast),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildForecast(BuildContext context, BalanceForecast forecast) {
    final l10n = context.l10n;
    return [
      SizedBox(
        height: 260,
        child: LayoutBuilder(
          builder: (context, constraints) => _ForecastChart(
            forecast: forecast,
            currencyCode: widget.currencyCode,
            width: constraints.maxWidth,
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      const _Legend(),
      const SizedBox(height: AppSpacing.lg),
      _HorizonCards(forecast: forecast, currencyCode: widget.currencyCode),
      const SizedBox(height: AppSpacing.lg),
      _FitSummary(forecast: forecast, currencyCode: widget.currencyCode),
      if (forecast.rSquared < _weakFitThreshold) ...[
        const SizedBox(height: AppSpacing.md),
        _WeakFitNotice(message: l10n.forecastWeakFit),
      ],
    ];
  }
}

class _ModelToggle extends StatelessWidget {
  const _ModelToggle({
    required this.model,
    required this.compoundEnabled,
    required this.onChanged,
  });

  final ForecastModel model;
  final bool compoundEnabled;
  final ValueChanged<ForecastModel> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          child: SegmentedButton<ForecastModel>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: ForecastModel.linear,
                label: Text(l10n.forecastModelLinear),
                icon: const Icon(Icons.trending_up),
              ),
              ButtonSegment(
                value: ForecastModel.exponential,
                label: Text(l10n.forecastModelCompound),
                icon: const Icon(Icons.auto_graph),
                enabled: compoundEnabled,
                tooltip: compoundEnabled
                    ? null
                    : l10n.forecastCompoundUnavailable,
              ),
            ],
            selected: {model},
            onSelectionChanged: (selection) => onChanged(selection.first),
          ),
        ),
      ],
    );
  }
}

/// The history and the trend on one pair of axes.
///
/// Both lines are plotted against months since the first month of the history,
/// so the gap between a chart point and the month it stands for is the same on
/// both - drawing the projection against its own index would slide it against
/// the history by however many months the history is missing.
class _ForecastChart extends StatelessWidget {
  const _ForecastChart({
    required this.forecast,
    required this.currencyCode,
    required this.width,
  });

  final BalanceForecast forecast;
  final String currencyCode;

  /// How wide the chart is drawn, which decides how many years it can name.
  final double width;

  /// What the left axis takes before the plot starts, matching the
  /// `reservedSize` its titles are given below.
  static const double _leftAxisWidth = 52;

  /// The room one year label needs to still read as a year.
  ///
  /// A four-digit number at the size used below is about 22 logical pixels
  /// wide; the rest is the gap that stops two of them running together. Ten
  /// years of forecast drawn over three of history is thirteen labels, which a
  /// desktop chart has room for and a phone does not - there they overlapped
  /// into a band of digits.
  static const double _minLabelSpacing = 46;

  /// Months between one labelled year and the next, for a chart [width] wide
  /// spanning [maxX] months.
  ///
  /// Always a whole number of years: the labels ARE years, so an interval of
  /// eighteen months would put half of them on a month nobody wrote down.
  static double _yearLabelInterval(double width, double maxX) {
    final plotWidth = width.isFinite ? width - _leftAxisWidth : 0.0;
    final labelsThatFit = plotWidth <= _minLabelSpacing
        ? 2
        : plotWidth ~/ _minLabelSpacing;
    final years = (maxX / 12).ceil();
    final yearsPerLabel = years <= labelsThatFit
        ? 1
        : (years / labelsThatFit).ceil();
    return 12.0 * yearsPerLabel;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final money = MoneyColors.of(context);
    final origin = forecast.history.first.month;

    double x(DateTime month) => monthsBetween(origin, month).toDouble();

    final historySpots = [
      for (final point in forecast.history) FlSpot(x(point.month), point.value),
    ];
    final trendSpots = [
      for (final point in forecast.fitted) FlSpot(x(point.month), point.value),
      for (final projection in forecast.projections)
        FlSpot(x(projection.date), projection.value),
    ];
    // The band starts where the projection does. Drawn as two lines with the
    // area between them filled, which is the only way fl_chart will shade a
    // region that is not anchored to an axis.
    final lowSpots = [
      for (final projection in forecast.projections)
        FlSpot(x(projection.date), projection.low),
    ];
    final highSpots = [
      for (final projection in forecast.projections)
        FlSpot(x(projection.date), projection.high),
    ];

    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final spot in [
      ...historySpots,
      ...trendSpots,
      ...lowSpots,
      ...highSpots,
    ]) {
      if (spot.y.isNaN || spot.y.isInfinite) continue;
      if (spot.y < minY) minY = spot.y;
      if (spot.y > maxY) maxY = spot.y;
    }
    if (minY == double.infinity) return const SizedBox.shrink();

    final rangeY = maxY - minY;
    final padY = rangeY > 0 ? rangeY * 0.08 : (maxY.abs() * 0.1 + 1);
    minY -= padY;
    maxY += padY;

    final maxX = trendSpots.last.x;
    final labelInterval = _yearLabelInterval(width, maxX);
    final gridColor = theme.dividerColor.withValues(alpha: 0.1);
    final trendColor = theme.colorScheme.primary;

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: maxX,
        minY: minY,
        maxY: maxY,
        clipData: const FlClipData.all(),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: true,
          // One gridline per label, so the two cannot disagree about which
          // years the chart is marking.
          verticalInterval: labelInterval,
          horizontalInterval: rangeY > 0 ? rangeY / 4 : 1,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: gridColor, strokeWidth: 1),
          getDrawingVerticalLine: (_) =>
              FlLine(color: gridColor, strokeWidth: 1),
        ),
        borderData: FlBorderData(
          show: true,
          border: Border.all(color: gridColor),
        ),
        titlesData: FlTitlesData(
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              interval: labelInterval,
              getTitlesWidget: (value, meta) {
                // fl_chart labels the far edge of the axis on top of the
                // interval, and that edge is whatever month the forecast ends
                // in - eleven months past the last labelled year here, which
                // on a phone put two years' digits within a thumbnail of each
                // other. The axis names years, so it names them where they
                // fall.
                if (value % labelInterval != 0) {
                  return const SizedBox.shrink();
                }
                final month = DateTime(
                  origin.year,
                  origin.month + value.round(),
                  1,
                );
                return Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    '${month.year}',
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 10),
                  ),
                );
              },
            ),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 52,
              interval: rangeY > 0 ? rangeY / 3 : 1,
              getTitlesWidget: (value, meta) {
                if (value == meta.min || value == meta.max) {
                  return const SizedBox.shrink();
                }
                return Text(
                  _compact(value),
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 10),
                );
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (touchedSpots) => [
              for (final spot in touchedSpots)
                LineTooltipItem(
                  '${MoneyFormatter.format(spot.y, currencyCode)} '
                  '$currencyCode',
                  TextStyle(
                    color: theme.colorScheme.onSurface,
                    fontWeight: FontWeight.bold,
                  ),
                ),
            ],
          ),
        ),
        // The shaded band, filled between the two invisible bounds below.
        betweenBarsData: [
          BetweenBarsData(
            fromIndex: 0,
            toIndex: 1,
            color: trendColor.withValues(alpha: 0.12),
          ),
        ],
        lineBarsData: [
          // 0 and 1: the band, drawn first so the lines sit on top of it.
          LineChartBarData(
            spots: lowSpots,
            color: trendColor.withValues(alpha: 0.25),
            barWidth: 0,
            dotData: const FlDotData(show: false),
          ),
          LineChartBarData(
            spots: highSpots,
            color: trendColor.withValues(alpha: 0.25),
            barWidth: 0,
            dotData: const FlDotData(show: false),
          ),
          // The trend, dashed for the whole of its length: the part of it that
          // crosses the history is a fit and the rest is an extrapolation, and
          // neither is a balance that was ever held.
          LineChartBarData(
            spots: trendSpots,
            color: trendColor,
            barWidth: 2,
            dashArray: const [6, 4],
            dotData: const FlDotData(show: false),
          ),
          // The history last, so it reads as the thing the rest is derived
          // from rather than as one more line among four.
          LineChartBarData(
            spots: historySpots,
            color: money.neutral,
            barWidth: 3,
            isStrokeCapRound: true,
            dotData: const FlDotData(show: false),
          ),
        ],
      ),
    );
  }
}

/// Which line is which, spelled out - four series on one chart is past what a
/// reader will guess at.
class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final money = MoneyColors.of(context);

    Widget entry(Color color, String label, {bool dashed = false}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 16,
          height: dashed ? 2 : 3,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(label, style: theme.textTheme.bodySmall),
      ],
    );

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: AppSpacing.lg,
      runSpacing: AppSpacing.xs,
      children: [
        entry(money.neutral, l10n.forecastLegendHistory),
        entry(
          theme.colorScheme.primary,
          l10n.forecastLegendTrend,
          dashed: true,
        ),
        entry(
          theme.colorScheme.primary.withValues(alpha: 0.25),
          l10n.forecastLegendRange,
        ),
      ],
    );
  }
}

/// The answer to the question the tab exists for: 1, 5 and 10 years out.
class _HorizonCards extends StatelessWidget {
  const _HorizonCards({required this.forecast, required this.currencyCode});

  final BalanceForecast forecast;
  final String currencyCode;

  @override
  Widget build(BuildContext context) {
    final byHorizon = {
      for (final projection in forecast.projections)
        projection.monthsAhead: projection,
    };
    final cards = [
      for (final months in _cardHorizons)
        if (byHorizon[months] != null)
          _HorizonCard(
            projection: byHorizon[months]!,
            currencyCode: currencyCode,
          ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        // Three cards of money do not fit a phone side by side, and squeezing
        // them turns every figure into an ellipsis.
        if (constraints.maxWidth < kMobileBreakpoint) {
          return Column(
            children: [
              for (final card in cards) ...[
                card,
                if (card != cards.last) const SizedBox(height: AppSpacing.sm),
              ],
            ],
          );
        }
        return Row(
          children: [
            for (final card in cards) ...[
              Expanded(child: card),
              if (card != cards.last) const SizedBox(width: AppSpacing.sm),
            ],
          ],
        );
      },
    );
  }
}

class _HorizonCard extends StatelessWidget {
  const _HorizonCard({required this.projection, required this.currencyCode});

  final ForecastProjection projection;
  final String currencyCode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final money = MoneyColors.of(context);

    final label = switch (projection.monthsAhead) {
      12 => l10n.forecastHorizon1Year,
      60 => l10n.forecastHorizon5Years,
      _ => l10n.forecastHorizon10Years,
    };

    String amount(double value) =>
        '${MoneyFormatter.format(value, currencyCode)} $currencyCode';

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.labelMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(
              amount(projection.value),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: money.forAmount(projection.value),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            // The band, printed rather than only drawn: the single figure above
            // it is the one people quote, and the width of this is the whole
            // caveat.
            Text(
              '${amount(projection.low)} — ${amount(projection.high)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The three numbers that say how much the cards above are worth.
class _FitSummary extends StatelessWidget {
  const _FitSummary({required this.forecast, required this.currencyCode});

  final BalanceForecast forecast;
  final String currencyCode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final money = MoneyColors.of(context);

    final perMonth = forecast.model == ForecastModel.exponential
        ? '${forecast.perMonth >= 0 ? '+' : ''}'
              '${(forecast.perMonth * 100).toStringAsFixed(2)}%'
        : '${forecast.perMonth >= 0 ? '+' : ''}'
              '${MoneyFormatter.format(forecast.perMonth, currencyCode)} '
              '$currencyCode';

    Widget stat(String label, String value, {Color? color}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );

    return Wrap(
      spacing: AppSpacing.xl,
      runSpacing: AppSpacing.sm,
      children: [
        stat(
          l10n.forecastPerMonthLabel,
          perMonth,
          color: money.forAmount(forecast.perMonth),
        ),
        stat(
          l10n.forecastFitLabel,
          '${(forecast.rSquared * 100).toStringAsFixed(0)}%',
        ),
        stat(
          l10n.forecastHistoryLabel,
          l10n.forecastHistoryMonths(forecast.history.length),
        ),
      ],
    );
  }
}

class _WeakFitNotice extends StatelessWidget {
  const _WeakFitNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(message, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({this.reason});

  /// Why this particular history cannot be fitted, when there is a more
  /// specific answer than "not enough of it".
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
      child: Column(
        children: [
          Icon(
            Icons.query_stats,
            size: 48,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            reason ?? l10n.forecastNotEnoughHistory,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            l10n.forecastNotEnoughHistoryHint,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Axis labels only: a ten-year projection can run to seven figures, and the
/// full number would take the chart's left margin with it.
String _compact(double value) {
  final abs = value.abs();
  if (abs >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
  if (abs >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
  return value.toStringAsFixed(0);
}
