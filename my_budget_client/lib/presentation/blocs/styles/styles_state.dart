part of 'styles_bloc.dart';

abstract class StylesState extends Equatable {
  const StylesState();

  @override
  List<Object?> get props => [];
}

class StylesInitial extends StylesState {}

class StylesLoadInProgress extends StylesState {}

class StylesLoadSuccess extends StylesState {
  final List<Style> styles;
  final Set<String> selectedStyleIds;
  final bool isSelectionModeActive;

  /// Message for an operation that failed while the list itself is still
  /// usable, so the screen can report it without replacing the list.
  final String? error;

  const StylesLoadSuccess([
    this.styles = const [],
    this.selectedStyleIds = const {},
    this.isSelectionModeActive = false,
    this.error,
  ]);

  StylesLoadSuccess copyWith({
    List<Style>? styles,
    Set<String>? selectedStyleIds,
    bool? isSelectionModeActive,
    String? error,
    bool clearError = false,
  }) {
    return StylesLoadSuccess(
      styles ?? this.styles,
      selectedStyleIds ?? this.selectedStyleIds,
      isSelectionModeActive ?? this.isSelectionModeActive,
      // Without an explicit clear a message outlives the failure that set it,
      // and the next identical failure is indistinguishable from the stale one.
      clearError ? null : (error ?? this.error),
    );
  }

  @override
  List<Object?> get props => [
    styles,
    selectedStyleIds,
    isSelectionModeActive,
    error,
  ];
}

class StylesLoadFailure extends StylesState {}
