import '../../../core/utils/time_bucket.dart';
import '../models/teacher_hours_items.dart' show TeacherHoursStatus;

// The band a day's summary opens on, from the statuses of TimeBucket.values in order:
// the last with lessons done still to confirm, else the last confirmed, else none.
TimeBucket? bandToReview(List<TeacherHoursStatus> statuses)
{
  TimeBucket? lastOf(Set<TeacherHoursStatus> wanted)
  {
    for (var index = statuses.length - 1; index >= 0; index--)
    {
      if (wanted.contains(statuses[index]))
      {
        return TimeBucket.values[index];
      }
    }

    return null;
  }

  return lastOf({TeacherHoursStatus.live, TeacherHoursStatus.ready}) ?? lastOf({TeacherHoursStatus.confirmed});
}
