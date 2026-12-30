import '../../../core/utils/time_bucket.dart';
import '../models/teacher_hours_items.dart' show TeacherHoursStatus;

typedef BandProgress = ({TeacherHoursStatus status, bool lessonsOver});

// The band a day's summary opens on, from those of TimeBucket.values in order:
// the last with lessons done still to confirm, else the last confirmed, else none.
TimeBucket? bandToReview(List<BandProgress> bands)
{
  TimeBucket? lastWhere(bool Function(BandProgress band) test)
  {
    final int index = bands.lastIndexWhere(test);

    return index < 0 ? null : TimeBucket.values[index];
  }

  return lastWhere(
        (band) => band.status == TeacherHoursStatus.ready || (band.status == TeacherHoursStatus.live && band.lessonsOver),
      ) ??
      lastWhere((band) => band.status == TeacherHoursStatus.confirmed);
}
