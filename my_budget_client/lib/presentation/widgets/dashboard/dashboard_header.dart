import 'package:flutter/material.dart';
import 'package:my_budget_client/core/enums/filter_enums.dart';
import 'package:my_budget_client/core/extensions/context_extensions.dart';
import 'package:my_budget_client/core/theme/app_spacing.dart';
import 'package:my_budget_client/core/utils/date_display.dart';
import 'package:my_budget_client/presentation/widgets/dashboard/dashboard_currency_selector.dart';
import 'package:my_budget_client/presentation/widgets/directional_icon.dart';

import 'package:my_budget_client/presentation/widgets/multi_level_tooltip.dart';

class DashboardHeader extends StatelessWidget {
  // ... (keep fields)
  final DateTime selectedDay;
  final DateStep dateStep;
  final String currencyCode;
  final List<String> availableCurrencies;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onTitleTap;
  final Function(String) onCurrencySelected;
  final Function(DateStep) onDateStepChanged;

  const DashboardHeader({
    super.key,
    required this.selectedDay,
    required this.dateStep,
    required this.currencyCode,
    required this.availableCurrencies,
    required this.onPrevious,
    required this.onNext,
    required this.onTitleTap,
    required this.onCurrencySelected,
    required this.onDateStepChanged,
  });

  @override
  Widget build(BuildContext context) {
    String title;
    if (dateStep == DateStep.month) {
      title = DateDisplay.monthYear(context, selectedDay);
    } else {
      title = selectedDay.year.toString();
    }

    final onSurface = Theme.of(context).colorScheme.onSurface;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < kMobileBreakpoint;

        // Shared Components
        final leftArrow = MultiLevelTooltip(
          message: context.l10n.previousPeriodTooltip,
          actionId: 'prev_period',
          description: context.l10n.previousPeriodDescription,
          child: IconButton(
            // Mirrors in ar/ur: "previous month" has to point at the earlier
            // side of the reading direction, not at the left of the screen.
            icon: DirectionalIcon.previous(color: onSurface),
            onPressed: onPrevious,
          ),
        );

        final rightArrow = MultiLevelTooltip(
          message: context.l10n.nextPeriodTooltip,
          actionId: 'next_period',
          description: context.l10n.nextPeriodDescription,
          child: IconButton(
            icon: DirectionalIcon.next(color: onSurface),
            onPressed: onNext,
          ),
        );

        final titleWidget = MultiLevelTooltip(
          message: context.l10n.selectDateTooltip,
          // Screen-agnostic, like `prev_period` and `next_period` above: every
          // screen that shows a period carries the same date button, one
          // binding serves all of them, and only the focused screen answers.
          // The old `dashboard_pick_date` was a fourth id nothing could bind.
          actionId: 'pick_date',
          description: context.l10n.dshSelectDateDescription,
          child: _PeriodSelector(title: title, onTap: onTitleTap),
        );

        final currencySelector = MultiLevelTooltip(
          message: context.l10n.currencyLabel,
          actionId: 'dashboard_currency',
          description: context.l10n.dshCurrencyDescription,
          child: DashboardCurrencySelector(
            selectedCurrency: currencyCode,
            availableCurrencies: availableCurrencies,
            onCurrencyChanged: onCurrencySelected,
          ),
        );

        final viewSwitcher = MultiLevelTooltip(
          message: context.l10n.dshChangeViewTooltip,
          actionId: 'dashboard_switch_view',
          description: context.l10n.dshChangeViewDescription,
          child: SegmentedButton<DateStep>(
            segments: [
              ButtonSegment(
                value: DateStep.month,
                label: Text(context.l10n.dshMonthlyAbbreviation),
              ),
              ButtonSegment(
                value: DateStep.year,
                label: Text(context.l10n.dshYearlyAbbreviation),
              ),
            ],
            selected: {dateStep},
            onSelectionChanged: (Set<DateStep> newSelection) {
              onDateStepChanged(newSelection.first);
            },
            showSelectedIcon: false,
            style: ButtonStyle(
              // Was compact + shrinkWrap, which left the two segments about
              // 32dp tall - well under the 48dp a finger reliably hits, and
              // they sit side by side, so a miss picked the other one.
              minimumSize: WidgetStateProperty.all(const Size(0, 48)),
              padding: WidgetStateProperty.all(
                const EdgeInsets.symmetric(horizontal: 10),
              ),
              backgroundColor: WidgetStateProperty.resolveWith<Color>((states) {
                if (states.contains(WidgetState.selected)) {
                  return Theme.of(context).colorScheme.primary;
                }
                return Theme.of(context).colorScheme.surfaceContainerHighest;
              }),
              foregroundColor: WidgetStateProperty.resolveWith<Color>((states) {
                if (states.contains(WidgetState.selected)) {
                  return Theme.of(context).colorScheme.onPrimary;
                }
                return Theme.of(context).colorScheme.onSurface;
              }),
            ),
          ),
        );

        // --- MOBILE LAYOUT (2 Rows) ---
        if (isMobile) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Row 1: Arrows and Title
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  leftArrow,
                  Expanded(child: titleWidget),
                  rightArrow,
                ],
              ),
              const SizedBox(height: 4),
              // Row 2: Controls
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  currencySelector,
                  const SizedBox(width: 8),
                  viewSwitcher,
                ],
              ),
            ],
          );
        }

        // --- DESKTOP/WIDE LAYOUT (1 Row) ---
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                leftArrow,
                const SizedBox(width: 8),
                currencySelector,
                const SizedBox(width: 16),
                titleWidget,
                const SizedBox(width: 16),
                viewSwitcher,
                const SizedBox(width: 8),
                rightArrow,
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PeriodSelector extends StatefulWidget {
  final String title;
  final VoidCallback onTap;

  const _PeriodSelector({required this.title, required this.onTap});

  @override
  State<_PeriodSelector> createState() => _PeriodSelectorState();
}

class _PeriodSelectorState extends State<_PeriodSelector> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          // The text alone left the row about 40dp tall, under the 48dp a
          // finger reliably hits. A minimum rather than a fixed height: the
          // label grows with the system font scale and must not be capped.
          constraints: const BoxConstraints(minHeight: 48),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: _isHovered
                ? colorScheme.surfaceContainerHighest
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _isHovered
                  ? colorScheme.onSurface.withValues(alpha: 0.1)
                  : Colors.transparent,
              width: 1,
            ),
          ),
          // The title is the full month name and the year, and the longest
          // of them does not fit the space the shortest does: on a narrow
          // phone "Сентябрь 2026" wrapped to a second line while every
          // other month stayed on one, so the header changed height as the
          // user stepped through the year. Ellipsis is not an option for a
          // period label - a truncated year says nothing - so it shrinks to
          // fit instead, the same way the day cells and the period summary
          // handle their own overflow.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              widget.title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colorScheme.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
