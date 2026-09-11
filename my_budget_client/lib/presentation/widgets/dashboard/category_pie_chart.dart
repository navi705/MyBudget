import 'package:collection/collection.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:my_budget_client/core/extensions/context_extensions.dart';
import 'package:my_budget_client/core/utils/chart_color_utils.dart';
import 'package:my_budget_client/core/utils/icon_utils.dart';
import 'package:my_budget_client/core/utils/money_formatter.dart';
import 'package:my_budget_client/domain/entities/category.dart';
import 'package:my_budget_client/domain/entities/category_type.dart';
import 'package:my_budget_client/domain/entities/style.dart';

class CategoryPieChart extends StatelessWidget {
  final Map<String, double>
  categoryConvertedTotals; // Changed from List<GroupedTransactionTotal>
  final List<Category> categories;
  final List<Style> styles;
  final bool isIncome;
  final String currencyCode; // Added

  const CategoryPieChart({
    super.key,
    required this.categoryConvertedTotals,
    required this.categories,
    required this.styles,
    required this.isIncome,
    required this.currencyCode, // Added
  });

  @override
  Widget build(BuildContext context) {
    if (categoryConvertedTotals.isEmpty) {
      return SizedBox(
        height: 200,
        child: Center(child: Text(context.l10n.noDataForPeriod)),
      );
    }

    final filteredTotals = _getFilteredTotals();
    if (filteredTotals.isEmpty) {
      return SizedBox(
        height: 200,
        child: Center(child: Text(context.l10n.noDataForRange)),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth > 800; // Increased threshold
        final double maxDiameter;
        if (isWide) {
          // In Row: (Total - Gap) * (0.4)
          // Cap at 450 to make it significantly larger on big screens
          double calculated = (constraints.maxWidth - 48) * 0.4;
          maxDiameter = calculated.clamp(300.0, 450.0);
        } else {
          // In Column: min(width, fixed height)
          // Cap at 280 for mobile/narrow
          maxDiameter = constraints.maxWidth < 280
              ? constraints.maxWidth
              : 280.0;
        }

        // Calculate responsive dimensions
        // Safe margin to prevent clipping
        final double safeDiameter = maxDiameter > 32
            ? maxDiameter - 32
            : maxDiameter;
        final double totalRadius = safeDiameter / 2;

        // Maintain roughly 1:2 ratio between center hole and section ring
        // But clamp minimums so it doesn't vanish on very small screens
        //
        // The upper bounds are the wide layout's own budget: 60/90 held the
        // donut to 340dp across however wide a desktop window got, which made
        // the 450 cap on maxDiameter above unreachable and left the chart
        // looking undersized next to its list. The narrow layout keeps the old
        // ceiling, where the column has no width to spare anyway.
        final double centerCeiling = isWide ? 85.0 : 60.0;
        final double sectionCeiling = isWide ? 127.0 : 90.0;
        final double centerRadius = (totalRadius * 0.4).clamp(
          20.0,
          centerCeiling,
        );
        final double sectionRadius = (totalRadius * 0.6).clamp(
          30.0,
          sectionCeiling,
        );

        // Recalculate diameter based on clamped radii to be exact
        // This ensures the chart fits perfectly in the sized box we return
        final double actualDiameter =
            (centerRadius + sectionRadius) * 2 + 40; // +40 margin

        if (isWide) {
          return Row(
            crossAxisAlignment:
                CrossAxisAlignment.center, // Vertically center with list
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Constrain the chart side
              Container(
                constraints: BoxConstraints(
                  maxWidth: actualDiameter,
                  maxHeight: actualDiameter,
                ),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: _buildPieChart(
                    context,
                    filteredTotals,
                    centerRadius,
                    sectionRadius,
                  ),
                ),
              ),
              const SizedBox(width: 48), // Increased gap
              // No width cap of its own: the pane this sits in is already
              // capped, and a second limit here only reopened the gap on the
              // right that the outer one closes.
              Expanded(child: _buildCategoryList(context, filteredTotals)),
            ],
          );
        } else {
          return Column(
            children: [
              SizedBox(
                height: isWide ? maxDiameter : 300,
                child: _buildPieChart(
                  context,
                  filteredTotals,
                  centerRadius,
                  sectionRadius,
                ),
              ),
              const SizedBox(height: 24),
              _buildCategoryList(context, filteredTotals),
            ],
          );
        }
      },
    );
  }

  Widget _buildPieChart(
    BuildContext context,
    List<MapEntry<String, double>> filteredTotals,
    double centerRadius,
    double sectionRadius,
  ) {
    return PieChart(
      PieChartData(
        startDegreeOffset: -90, // Start from 12 o'clock
        sectionsSpace: 2,
        centerSpaceRadius: centerRadius,
        sections: _buildSections(context, filteredTotals, sectionRadius),
        borderData: FlBorderData(show: false),
      ),
    );
  }

  Widget _buildCategoryList(
    BuildContext context,
    List<MapEntry<String, double>> filteredTotals,
  ) {
    final totalSum = filteredTotals.fold(
      0.0,
      (sum, entry) => sum + entry.value,
    );

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: filteredTotals.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final entry = filteredTotals[index];
        final category = categories.firstWhere(
          (c) => c.id == entry.key,
          orElse: () => Category(
            id: 'unknown',
            name: context.l10n.dshUnknownCategory,
            type: CategoryType.expense,
            styleId: null,
          ),
        );
        final style = _getStyle(category.styleId);
        // Always use the palette color based on index to ensure distinct colors
        // for the chart, even if categories share the same style.
        final styleColor = ChartColorUtils.getPaletteColor(index);

        final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
        final color = ChartColorUtils.getAdaptiveColor(styleColor, isDarkTheme);

        final iconWidget = style != null
            ? IconUtils.getIconWidget(style)
            : Icon(
                Icons.category,
                color: Theme.of(context).colorScheme.onSurface,
                size: 16,
              );

        final percentage = totalSum > 0 ? (entry.value / totalSum) : 0.0;

        return _buildCategoryItem(
          context,
          category,
          entry.value,
          percentage,
          color,
          iconWidget,
        );
      },
    );
  }

  Widget _buildCategoryItem(
    BuildContext context,
    Category category,
    double amount,
    double percentage,
    Color color,
    Widget iconWidget,
  ) {
    final theme = Theme.of(context);
    // Currency formatting with symbol at end
    final symbol = NumberFormat.simpleCurrency(
      name: currencyCode,
    ).currencySymbol;
    final formattedAmount =
        '${MoneyFormatter.format(amount, currencyCode).trim()} $symbol';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: FittedBox(child: iconWidget),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  category.name,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                formattedAmount, // Updated
                style: theme.textTheme.titleSmall,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: percentage,
                    backgroundColor: theme.colorScheme.surfaceDim,
                    color: color,
                    minHeight: 6,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${(percentage * 100).toStringAsFixed(2)}%',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Helpers

  List<MapEntry<String, double>> _getFilteredTotals() {
    final totalsMap = <String, double>{};
    final targetCategoryIds = categories
        .where(
          (c) => isIncome ? c.type.name == 'income' : c.type.name == 'expense',
        )
        .map((c) => c.id)
        .toSet();

    // Iterate over the converted totals map
    for (final entry in categoryConvertedTotals.entries) {
      if (targetCategoryIds.contains(entry.key)) {
        // Use .abs() to ensure positive magnitude for chart and percentages
        totalsMap[entry.key] = entry.value.abs();
      }
    }

    return totalsMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
  }

  List<PieChartSectionData> _buildSections(
    BuildContext context,
    List<MapEntry<String, double>> filteredTotals,
    double sectionRadius,
  ) {
    final totalSum = filteredTotals.fold(
      0.0,
      (sum, entry) => sum + entry.value,
    );

    return filteredTotals.asMap().entries.map((item) {
      final index = item.key;
      final entry = item.value;
      /* Unused category retrieval was here */
      // Always use the palette color based on index to ensure distinct colors
      // for the chart, even if categories share the same style.
      final styleColor = ChartColorUtils.getPaletteColor(index);
      final percentage = totalSum > 0 ? (entry.value / totalSum) * 100 : 0.0;

      final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
      final adjustedColor = ChartColorUtils.getAdaptiveColor(
        styleColor,
        isDarkTheme,
      );

      // Compact format for chart slice
      final compactFormat = NumberFormat.compact();
      final symbol = NumberFormat.simpleCurrency(
        name: currencyCode,
      ).currencySymbol;
      final formattedValue = '${compactFormat.format(entry.value)}$symbol';

      // Determine text color based on ADJUSTED background luminance
      final textColor = ChartColorUtils.getContrastColor(adjustedColor);

      // Smart label logic
      String title = '';
      // Adjust label visibility threshold based on radius
      // Smaller radius = less space for text
      final labelThreshold = sectionRadius < 50
          ? 20
          : (sectionRadius < 80 ? 10 : 5);

      if (percentage > labelThreshold + 10) {
        // Large slice: Show everything
        title = '${percentage.toStringAsFixed(2)}%\n$formattedValue';
      } else if (percentage > labelThreshold) {
        // Medium slice: Show only percentage
        title = '${percentage.toStringAsFixed(2)}%';
      }
      // Small slice: Show nothing to prevent clutter

      return PieChartSectionData(
        color: adjustedColor,
        value: entry.value,
        title: title,
        radius: sectionRadius,
        titleStyle: TextStyle(
          fontSize: (sectionRadius / 7.5).clamp(
            9.0,
            14.0,
          ), // Responsive font size
          fontWeight: FontWeight.bold,
          color: textColor,
        ),
      );
    }).toList();
  }

  Style? _getStyle(String? styleId) {
    if (styleId == null) return null;
    return styles.firstWhereOrNull((s) => s.id == styleId);
  }
}
