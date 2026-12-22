import 'programme.dart';

/// What someone can do about the recording of a programme.
enum RecordingAction {
  record,
  recordSeries,

  /// Ends a recording that is running. What there is of it stays.
  stop,
  cancel,
  options,
  seriesOptions,
  cancelSeries,
}

/// In the order they are offered.
List<RecordingAction> recordingActions(Programme programme, {required DateTime now, required bool canRecord}) {
  if (!canRecord) {
    return const [];
  }

  final isPlanned = programme.timerId != null;
  final hasRule = programme.seriesTimerId != null;
  // The server accepts to record what is over, and then does nothing.
  final isOver = programme.isOverAt(now);
  return [
    if (!isPlanned && !isOver) RecordingAction.record,
    if (isPlanned && programme.isRecording) RecordingAction.stop,
    if (isPlanned && !programme.isRecording) ...[RecordingAction.cancel, RecordingAction.options],
    if (hasRule) ...[
      RecordingAction.seriesOptions,
      RecordingAction.cancelSeries,
    ] else if (programme.isSeries && !isOver)
      RecordingAction.recordSeries,
  ];
}
