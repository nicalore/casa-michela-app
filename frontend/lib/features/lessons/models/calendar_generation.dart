enum CalendarGenerationState
{
  running,

  // Stopped to ask whether to go on with rules that allow more.
  paused,
  done,
  failed,
  cancelled,
}

enum RemedyKind
{
  // A teacher there takes a discipline they lack.
  grant,

  // A teacher there gives more hours.
  hours,

  // A teacher with no hours is called in.
  call,

  // A pupil comes at other times.
  window,
}

// One thing to do for a calendar to exist.
class RemedyStep
{
  final RemedyKind kind;

  // The teacher or the pupil, by name.
  final String person;

  final String? subject;

  // Whole, as "15:00–16:30"; for a pupil, the ones before too.
  final List<String> hours;
  final List<String> before;

  // Said only where it tells one stretch from another: "presence" or "online".
  final String? mode;

  const RemedyStep({
    required this.kind,
    required this.person,
    this.subject,
    this.hours = const [],
    this.before = const [],
    this.mode,
  });

  factory RemedyStep.fromJson(Map<String, dynamic> json)
  {
    List<String> spans(String key) => [for (final span in json[key] as List<dynamic>? ?? const []) span as String];

    return RemedyStep(
      kind: RemedyKind.values.byName(json['kind'] as String),
      person: json['person'] as String,
      subject: json['subject'] as String?,
      hours: spans('hours'),
      before: spans('before'),
      mode: json['mode'] as String?,
    );
  }
}

// One automatic generation of a band, as the server tells it.
class CalendarGeneration
{
  final String id;
  final CalendarGenerationState state;

  // Why it failed or stopped, in the words to show.
  final String? reason;

  // Ways to a calendar where none exists, each a few steps.
  final List<List<RemedyStep>> remedies;

  // While paused: what going on allows.
  final String? prospect;

  // While running: what the solver is at, by name.
  final String? step;

  // The time the solver is given, each time it goes on.
  final int seconds;

  const CalendarGeneration({
    required this.id,
    required this.state,
    this.reason,
    this.remedies = const [],
    this.prospect,
    this.step,
    this.seconds = defaultSeconds,
  });

  static const int defaultSeconds = 600;

  factory CalendarGeneration.fromJson(Map<String, dynamic> json)
  {
    return CalendarGeneration(
      id: json['id'] as String,
      state: CalendarGenerationState.values.byName(json['state'] as String),
      reason: json['reason'] as String?,
      remedies: [
        for (final way in json['remedies'] as List<dynamic>? ?? const [])
          [for (final step in way as List<dynamic>) RemedyStep.fromJson(step as Map<String, dynamic>)],
      ],
      prospect: json['prospect'] as String?,
      step: json['step'] as String?,
      seconds: json['seconds'] as int? ?? defaultSeconds,
    );
  }
}
