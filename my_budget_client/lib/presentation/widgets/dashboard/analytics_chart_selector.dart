import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:my_budget_client/core/extensions/context_extensions.dart';
import 'package:my_budget_client/core/utils/money_formatter.dart';
import 'package:my_budget_client/core/utils/chart_color_utils.dart';
import 'package:my_budget_client/domain/entities/account.dart';
import 'package:my_budget_client/domain/entities/currency_designation.dart';
import 'package:my_budget_client/presentation/widgets/dashboard/balance_line_chart.dart';

/// Arcs the donuts draw before folding the rest into a single one.
///
/// The charts took a slice per account and per currency, and the tail of that
/// is a run of sub-degree slivers: they cost a path and a colour lookup each,
/// they cannot carry a label, and against a 2dp gap between sections they are
/// mostly gap. The legend below the chart still lists every entry, so nothing
/// is lost from the figure - only from the ring.
const int _maxDrawnSlices = 12;

class BalanceReportWidget extends StatefulWidget {
  final DateTime dateRangeStart;
  final DateTime dateRangeEnd;
  final Map<DateTime, double> dailyNetWorth;
  final Map<DateTime, Map<String, double>> dayBalances;
  final Map<String, double> currencyBreakdown; // Added
  final Map<String, double> accountBreakdown; // Added
  final List<Account> accounts;
  final String currencyCode;
  final Map<String, CurrencyDesignation> currencyDesignations; // Added

  const BalanceReportWidget({
    super.key,
    required this.dateRangeStart,
    required this.dateRangeEnd,
    required this.dailyNetWorth,
    required this.dayBalances,
    required this.currencyBreakdown, // Added
    required this.accountBreakdown, // Added
    required this.accounts,
    required this.currencyCode,
    required this.currencyDesignations, // Added
  });

  @override
  State<BalanceReportWidget> createState() => _BalanceReportWidgetState();
}

class _BalanceReportWidgetState extends State<BalanceReportWidget> {
  String? _selectedAccountId; // null means "All Accounts"

  @override
  Widget build(BuildContext context) {
    final isAllAccounts = _selectedAccountId == null;

    // Single-account charts are built from dayBalances (per-account daily history).

    return Column(
      children: [
        // 1. Account Filter Dropdown (constrained width on desktop)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxWidth = constraints.maxWidth > 600
                  ? 400.0
                  : constraints.maxWidth;
              return Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: _AccountSelector(
                    accounts: widget.accounts,
                    selectedAccountId: _selectedAccountId,
                    onChanged: (val) =>
                        setState(() => _selectedAccountId = val),
                  ),
                ),
              );
            },
          ),
        ),

        Expanded(
          child: SingleChildScrollView(
            // Always scrollable, so the pull-to-refresh above this pane still
            // gets a gesture: with the default physics content that fits the
            // viewport reports no scroll notifications at all, and the pull
            // would simply do nothing.
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 2. Main Balance Chart (Trend)
                _buildMainChartSection(isAllAccounts),

                const SizedBox(height: 32),

                // 3. Distribution Charts (Only if All Accounts)
                if (isAllAccounts) ...[
                  const Divider(),
                  const SizedBox(height: 24),
                  _buildDistributions(context),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Height of the net-worth trend chart.
  ///
  /// Fixed heights left a maximised desktop window with a third of the pane
  /// empty below the charts, so both this and [_pieSectionHeight] take a share
  /// of the window instead. The lower clamp is the height they used to be, so
  /// nothing shrinks on a phone; the upper one stops a very tall window from
  /// stretching a month of data into a near-flat line.
  double _trendChartHeight(BuildContext context) =>
      (MediaQuery.sizeOf(context).height * 0.34).clamp(300.0, 560.0);

  /// Height of one distribution donut. See [_trendChartHeight].
  double _pieSectionHeight(BuildContext context) =>
      (MediaQuery.sizeOf(context).height * 0.26).clamp(220.0, 420.0);

  Widget _buildMainChartSection(bool isAllAccounts) {
    // If specific account, we need its data.
    // NOTE: The widget props currently don't include 'dayBalances' map needed for specific account history.

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(height: 8),
        Text(
          isAllAccounts
              ? context.l10n.dashboardTotalNetWorthTrend
              : context.l10n.dashboardAccountBalanceTrend,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 24),
        Container(
          height: _trendChartHeight(context),
          width: double.infinity,
          padding: const EdgeInsets.only(right: 16, top: 24, bottom: 8),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: Theme.of(context).dividerColor.withValues(alpha: 0.05),
            ),
          ),
          child: BalanceLineChart(
            dailyNetWorth: _getDataForChart(),
            dateRangeStart: widget.dateRangeStart,
            dateRangeEnd: widget.dateRangeEnd,
            currencySymbol: _getCurrencySymbolForChart(),
            currencyCode: widget.currencyCode,
          ),
        ),
      ],
    );
  }

  String _getCurrencySymbolForChart() {
    String currencyCode;

    if (_selectedAccountId == null) {
      // All Accounts: use the selected main currency
      currencyCode = widget.currencyCode;
    } else {
      // Specific account: use that account's currency
      final account = widget.accounts.cast<Account?>().firstWhere(
        (a) => a?.id == _selectedAccountId,
        orElse: () => null,
      );
      currencyCode = account?.currencyCode ?? widget.currencyCode;
    }

    // Look up custom designation symbol
    final designation = widget.currencyDesignations.values
        .cast<CurrencyDesignation?>()
        .firstWhere((d) => d?.currencyCode == currencyCode, orElse: () => null);
    return designation?.value ?? currencyCode;
  }

  Map<DateTime, double> _getDataForChart() {
    Map<DateTime, double> sourceData;

    if (_selectedAccountId == null) {
      sourceData = widget.dailyNetWorth;
    } else {
      // Extract history for specific account
      final singleAccountData = <DateTime, double>{};
      for (final entry in widget.dayBalances.entries) {
        final date = entry.key;
        final balancesMap = entry.value;
        if (balancesMap.containsKey(_selectedAccountId)) {
          singleAccountData[date] = balancesMap[_selectedAccountId]!;
        } else {
          singleAccountData[date] = 0.0;
        }
      }
      sourceData = singleAccountData;
    }

    // Filter to only include dates within the selected period
    final filteredData = <DateTime, double>{};
    for (final entry in sourceData.entries) {
      final date = entry.key;
      if (!date.isBefore(widget.dateRangeStart) &&
          !date.isAfter(widget.dateRangeEnd)) {
        filteredData[date] = entry.value;
      }
    }
    return filteredData;
  }

  Widget _buildDistributions(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 800) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _buildAccountDistribution(context)),
              const SizedBox(width: 48),
              Expanded(flex: 3, child: _buildCurrencyDistribution(context)),
            ],
          );
        } else {
          return Column(
            children: [
              _buildAccountDistribution(context),
              const SizedBox(height: 32),
              _buildCurrencyDistribution(context),
            ],
          );
        }
      },
    );
  }

  Widget _buildAccountDistribution(BuildContext context) {
    final data = _getAccountDistribution();
    return _buildPieSection(
      context,
      context.l10n.dashboardWealthDistribution,
      data,
    );
  }

  Widget _buildCurrencyDistribution(BuildContext context) {
    final data = _getCurrencyDistribution();
    return _buildPieSection(
      context,
      context.l10n.dashboardCurrencyBreakdown,
      data,
    );
  }

  Widget _buildPieSection(
    BuildContext context,
    String title,
    List<MapEntry<String, double>> data,
  ) {
    final total = data.fold(0.0, (sum, e) => sum + e.value);

    // Show empty state if no data for this period
    if (data.isEmpty || total <= 0) {
      return Column(
        children: [
          Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 24),
          SizedBox(
            height: _pieSectionHeight(context),
            child: Center(
              child: Text(
                context.l10n.noDataForPeriod,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ),
          ),
        ],
      );
    }

    final theme = Theme.of(context);
    final isDarkTheme = theme.brightness == Brightness.dark;
    // Everything past the cap shares one muted colour, so the legend rows for
    // those entries point at the arc they were folded into.
    final tailColor = theme.colorScheme.outlineVariant;
    final colors = [
      for (var index = 0; index < data.length; index++)
        if (index < _maxDrawnSlices)
          ChartColorUtils.getAdaptiveColor(
            ChartColorUtils.getPaletteColor(index),
            isDarkTheme,
          )
        else
          tailColor,
    ];

    return Column(
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 24),
        SizedBox(
          height: _pieSectionHeight(context),
          child: PieChart(
            PieChartData(
              sectionsSpace: 2,
              centerSpaceRadius: 40,
              sections: [
                for (
                  var index = 0;
                  index < data.length && index < _maxDrawnSlices;
                  index++
                )
                  _pieSlice(data[index].value, colors[index], total),
                if (data.length > _maxDrawnSlices)
                  _pieSlice(
                    data
                        .skip(_maxDrawnSlices)
                        .fold(0.0, (sum, e) => sum + e.value),
                    tailColor,
                    total,
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        // A Wrap measures every child against unbounded width, so the legend
        // label - which concatenates an account/currency name, a percentage,
        // an amount and a currency code - never wrapped or ellipsised and just
        // ran off the card. LayoutBuilder supplies the one thing the Wrap
        // will not: the width a single line actually has.
        LayoutBuilder(
          builder: (context, constraints) {
            return Wrap(
              spacing: 16,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: data.asMap().entries.map((item) {
                final index = item.key;
                final e = item.value;
                final percentage = total > 0 ? (e.value / total) * 100 : 0.0;
                final color = colors[index];
                return ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${e.key} ${percentage.toStringAsFixed(2)}% (${MoneyFormatter.format(e.value, widget.currencyCode)} ${widget.currencyCode})',
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  PieChartSectionData _pieSlice(double value, Color color, double total) {
    final percentage = total > 0 ? (value / total) * 100 : 0.0;
    return PieChartSectionData(
      color: color,
      value: value,
      // Below about a twentieth of the ring the label is wider than the arc it
      // sits on, so it is left off rather than drawn across its neighbours.
      title: percentage > 5 ? '${percentage.toStringAsFixed(2)}%' : '',
      radius: 60,
      titleStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.bold,
        color: ChartColorUtils.getContrastColor(color),
      ),
    );
  }

  List<MapEntry<String, double>> _getAccountDistribution() {
    final map = <String, double>{};
    for (final acc in widget.accounts) {
      // Use pre-calculated converted balance from Bloc
      final convertedBalance = widget.accountBreakdown[acc.id] ?? 0.0;
      if (convertedBalance > 0) {
        map[acc.name] = convertedBalance;
      }
    }
    return map.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  }

  List<MapEntry<String, double>> _getCurrencyDistribution() {
    // Use pre-calculated currency breakdown from Bloc (already converted)
    return widget.currencyBreakdown.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
  }
}

/// The account filter, lifted out of [BalanceReportWidget] so hovering it stops
/// rebuilding the charts.
///
/// A pointer entering the box only changes its fill and border, but the
/// `setState` behind that lived on the report's state, so every frame of the
/// 200ms animation rebuilt the net-worth trend chart and both distribution
/// donuts underneath it as well.
class _AccountSelector extends StatefulWidget {
  final List<Account> accounts;
  final String? selectedAccountId;
  final ValueChanged<String?> onChanged;

  const _AccountSelector({
    required this.accounts,
    required this.selectedAccountId,
    required this.onChanged,
  });

  @override
  State<_AccountSelector> createState() => _AccountSelectorState();
}

class _AccountSelectorState extends State<_AccountSelector> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.click,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        padding: EdgeInsets.zero,
        height: 44,
        decoration: BoxDecoration(
          color: _isHovered
              ? colorScheme.surfaceContainerHighest
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _isHovered
                ? colorScheme.onSurface.withValues(alpha: 0.2)
                : colorScheme.onSurface.withValues(alpha: 0.1),
            width: 1,
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String?>(
            value: widget.selectedAccountId,
            isExpanded: true,
            isDense: true,
            focusColor: Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            icon: Icon(
              Icons.unfold_more_rounded,
              color: colorScheme.onSurfaceVariant,
              size: 20,
            ),
            dropdownColor: colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            onChanged: widget.onChanged,
            selectedItemBuilder: (BuildContext context) {
              // Directional alignment: `centerLeft` would pin the label to the
              // physical left even in the ar / ur layouts.
              return [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    context.l10n.allLabel,
                    style: TextStyle(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                ...widget.accounts.map((acc) {
                  return Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      acc.name,
                      style: TextStyle(
                        color: colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                }),
              ];
            },
            items: [
              DropdownMenuItem<String?>(
                value: null,
                child: Text(
                  context.l10n.allLabel,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
              ...widget.accounts.map((acc) {
                return DropdownMenuItem<String?>(
                  value: acc.id,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // The menu item is width-bounded by the dropdown, so a
                      // long account name has to ellipsise rather than push
                      // the balance out of the item. A Spacer cannot do that:
                      // it only eats leftover space, it never yields any.
                      Expanded(
                        child: Text(
                          acc.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colorScheme.onSurface),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _formatCurrency(acc.balance, acc.currencyCode),
                        style: TextStyle(
                          color: colorScheme.secondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  String _formatCurrency(double amount, String code) {
    return '${MoneyFormatter.format(amount, code)} $code';
  }
}
