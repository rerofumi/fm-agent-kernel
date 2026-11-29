/// Scheduling priority for LLM inference steps across concurrent actors and background jobs ([D-816]).
enum ExecutionPriority implements Comparable<ExecutionPriority> {
  /// Interactive foreground user chat (`session/prompt` without background task binding).
  high(weight: 300, wireName: 'high'),

  /// Background task / card execution or Ring 3 child sub-agent worker inference.
  normal(weight: 200, wireName: 'normal'),

  /// Post-task `RetrospectiveRunner` and sleep/memory consolidation jobs.
  low(weight: 100, wireName: 'low');

  const ExecutionPriority({required this.weight, required this.wireName});

  final int weight;
  final String wireName;

  @override
  int compareTo(ExecutionPriority other) => weight.compareTo(other.weight);

  static ExecutionPriority? tryParse(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'high' => ExecutionPriority.high,
      'normal' => ExecutionPriority.normal,
      'low' => ExecutionPriority.low,
      _ => null,
    };
  }
}
