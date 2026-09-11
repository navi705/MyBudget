import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:my_budget_client/core/utils/calendar_day.dart';
import 'package:my_budget_client/core/enums/filter_enums.dart';
import 'package:my_budget_client/core/theme/app_spacing.dart';
import 'package:my_budget_client/presentation/blocs/inflation/inflation_bloc.dart';
import 'package:my_budget_client/presentation/widgets/calendar_step_picker.dart';
import 'package:my_budget_client/presentation/widgets/generic/generic_filter_app_bar.dart';
import 'package:my_budget_client/presentation/widgets/inflation_filter_dialog.dart';
import 'package:my_budget_client/presentation/widgets/multi_level_tooltip.dart';

import 'package:my_budget_client/core/extensions/context_extensions.dart';

class InflationTabAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  final InflationState state;

  const InflationTabAppBar({super.key, required this.state});

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight * 1.5);

  String _formatDate(BuildContext context) {
    if (state.filterMode == FilterMode.range) {
      if (state.activeDateRange == null) return context.l10n.selectDateLabel;
      final start = MaterialLocalizations.of(
        context,
      ).formatShortDate(state.activeDateRange!.start);
      final end = MaterialLocalizations.of(
        context,
      ).formatShortDate(state.activeDateRange!.end);
      return '$start - $end';
    }

    switch (state.dateStep) {
      case DateStep.day:
        return MaterialLocalizations.of(
          context,
        ).formatShortDate(state.activeDate);
      case DateStep.month:
        return MaterialLocalizations.of(
          context,
        ).formatMonthYear(state.activeDate);
      case DateStep.year:
        return state.activeDate.year.toString();
    }
  }

  void _navigate(InflationBloc bloc, int i) {
    if (state.filterMode == FilterMode.range) return;

    DateTime newDate = state.activeDate;
    if (state.dateStep == DateStep.day) {
      newDate = addDays(newDate, i);
    } else if (state.dateStep == DateStep.month) {
      newDate = DateTime(newDate.year, newDate.month + i, newDate.day);
    } else if (state.dateStep == DateStep.year) {
      newDate = DateTime(newDate.year + i, newDate.month, newDate.day);
    }
    bloc.add(ChangeInflationActiveDate(newDate));
  }

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<InflationBloc>();
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final l10n = context.l10n;

    if (state.isSelectionModeActive) {
      return _SelectionAppBar(
        selectionCount: state.selectedRates.length,
        totalCount: state.rates.length,
        onClearSelection: () => bloc.add(DeselectAllInflationRates()),
        onSelectAll: () => toggleInflationSelectAll(bloc, state),
        onDelete: () => showInflationDeleteConfirmation(context, bloc, state),
      );
    }

    final isMobile = MediaQuery.of(context).size.width < kMobileBreakpoint;

    final centerWidget = Row(
      mainAxisAlignment: isMobile
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.center,
      mainAxisSize: isMobile ? MainAxisSize.max : MainAxisSize.min,
      children: [
        MultiLevelTooltip(
          message: l10n.previousPeriodTooltip,
          actionId: 'prev_period',
          description: l10n.previousPeriodDescription,
          child: IconButton(
            icon: Icon(Icons.chevron_left, color: onSurface),
            onPressed: () => _navigate(bloc, -1),
          ),
        ),
        if (isMobile)
          IconButton(
            tooltip: l10n.filterTooltip,
            icon: Icon(Icons.tune, color: onSurface),
            onPressed: () => showInflationFilterDialog(context),
          )
        else if (!isMobile) ...[
          IconButton(
            tooltip: l10n.filterTooltip,
            icon: Icon(Icons.tune, color: onSurface),
            onPressed: () => showInflationFilterDialog(context),
          ),
        ],
        if (!isMobile) const SizedBox(width: 8),
        // `flex: 0` made this child inflexible *and* unbounded, so a long
        // localised date range wrapped onto a second line inside a bar of
        // fixed height. A loose Flexible still shrink-wraps on desktop but
        // caps the child at the space actually left over; on mobile a tight
        // fit reproduces the old Expanded behaviour.
        Flexible(
          fit: isMobile ? FlexFit.tight : FlexFit.loose,
          child: MultiLevelTooltip(
            message: l10n.selectDateTooltip,
            actionId: 'pick_date',
            description: l10n.selectDateDescription,
            child: InkWell(
              onTap: () => showInflationCalendar(context, state),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12.0),
                alignment: Alignment.center,
                child: Text(
                  _formatDate(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: onSurface,
                    fontSize: isMobile ? 16 : 18,
                    fontWeight: isMobile ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (isMobile)
          RotatedBox(
            quarterTurns: state.sort == Sort.ascending ? 2 : 0,
            child: MultiLevelTooltip(
              message: l10n.sortOrderTooltip,
              actionId: 'sort_order',
              description: l10n.sortOrderDescription,
              child: IconButton(
                icon: Icon(Icons.sort, color: onSurface),
                onPressed: () => toggleInflationSort(bloc, state),
              ),
            ),
          )
        else if (!isMobile) ...[
          const SizedBox(width: 8),
        ],
        if (!isMobile) ...[
          const SizedBox(width: 8),
          RotatedBox(
            quarterTurns: state.sort == Sort.ascending ? 2 : 0,
            child: MultiLevelTooltip(
              message: l10n.sortOrderTooltip,
              actionId: 'sort_order',
              description: l10n.sortOrderDescription,
              child: IconButton(
                icon: Icon(Icons.sort, color: onSurface),
                onPressed: () => toggleInflationSort(bloc, state),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        MultiLevelTooltip(
          message: l10n.nextPeriodTooltip,
          actionId: 'next_period',
          description: l10n.nextPeriodDescription,
          child: IconButton(
            icon: Icon(Icons.chevron_right, color: onSurface),
            onPressed: () => _navigate(bloc, 1),
          ),
        ),
      ],
    );

    return GenericFilterAppBar(
      centerWidget: centerWidget,
      totalCountText: l10n.totalCountLabel(state.totalCount),
    );
  }
}

// The date picker, the sort toggle and the two selection actions are drawn by
// this app bar, but the Hot Keys screen offers all four as bindable actions and
// the ScreenShortcuts that has to run them lives in inflation_tab.dart, one
// widget above. Top-level functions let the button and the hotkey call one
// implementation instead of two that can drift apart.
void showInflationCalendar(BuildContext context, InflationState state) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) {
      return BlocProvider.value(
        value: context.read<InflationBloc>(),
        child: CalendarStepPicker(
          initialDate: state.activeDate,
          initialRange: state.activeDateRange,
          initialStep: state.dateStep,
          initialFilterMode: state.filterMode,
          rangeOptionVisibility: PickerVisibility.visible,
          onApply: (date, range, step, mode) {
            final bloc = context.read<InflationBloc>();
            if (state.filterMode != mode) {
              bloc.add(ChangeInflationFilterMode(mode));
            }
            if (state.dateStep != step) {
              bloc.add(ChangeInflationDateStep(step));
            }
            if (mode == FilterMode.range && range != null) {
              bloc.add(ChangeInflationActiveDateRange(range));
            } else {
              bloc.add(ChangeInflationActiveDate(date));
            }
          },
        ),
      );
    },
  );
}

void toggleInflationSort(InflationBloc bloc, InflationState state) {
  bloc.add(
    ChangeInflationSort(
      state.sort == Sort.ascending ? Sort.descending : Sort.ascending,
    ),
  );
}

/// Selects everything, or clears the selection when everything already is.
///
/// `DeselectAllInflationRates` also leaves selection mode, which is what makes
/// the same button read "deselect all" and then close the bar.
void toggleInflationSelectAll(InflationBloc bloc, InflationState state) {
  if (state.selectedRates.length == state.rates.length) {
    bloc.add(DeselectAllInflationRates());
  } else {
    bloc.add(SelectAllInflationRates());
  }
}

void showInflationDeleteConfirmation(
  BuildContext context,
  InflationBloc bloc,
  InflationState state,
) {
  final l10n = context.l10n;
  showDialog(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.inflationDeleteConfirmTitle),
      content: Text(
        l10n.inflationDeleteConfirmMessage(state.selectedRates.length),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancelButton),
        ),
        TextButton(
          onPressed: () {
            bloc.add(DeleteSelectedInflationRates());
            Navigator.pop(context);
          },
          child: Text(
            l10n.deleteButton,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    ),
  );
}

class _SelectionAppBar extends StatelessWidget implements PreferredSizeWidget {
  final int selectionCount;
  final int totalCount;
  final VoidCallback onClearSelection;
  final VoidCallback onSelectAll;
  final VoidCallback onDelete;

  const _SelectionAppBar({
    required this.selectionCount,
    required this.totalCount,
    required this.onClearSelection,
    required this.onSelectAll,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isAllSelected = selectionCount == totalCount && totalCount > 0;

    return AppBar(
      leading: MultiLevelTooltip(
        message: l10n.closeSelectionTooltip,
        actionId: 'inflation_selection_close',
        description: l10n.exitSelectionDescription,
        child: IconButton(
          icon: const Icon(Icons.close),
          onPressed: onClearSelection,
        ),
      ),
      title: Text(l10n.selectedCountLabel(selectionCount)),
      actions: [
        MultiLevelTooltip(
          message: isAllSelected
              ? l10n.deselectAllButton
              : l10n.selectAllButton,
          actionId: 'inflation_selection_all',
          description: isAllSelected
              ? l10n.contextMenuDeselectAll
              : l10n.contextMenuSelectAll,
          child: IconButton(
            icon: Icon(
              isAllSelected
                  ? Icons.deselect_outlined
                  : Icons.select_all_outlined,
            ),
            onPressed: onSelectAll,
          ),
        ),
        if (selectionCount > 0)
          MultiLevelTooltip(
            message: l10n.deleteSelectedButton,
            actionId: 'inflation_selection_delete',
            description: l10n.inflationDeleteConfirmMessage(selectionCount),
            child: IconButton(
              icon: const Icon(Icons.delete),
              onPressed: onDelete,
            ),
          ),
      ],
    );
  }

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}
