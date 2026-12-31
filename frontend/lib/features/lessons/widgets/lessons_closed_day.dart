import 'package:flutter/material.dart';

import '../../../shared/widgets/app_empty_card.dart';
import '../../calendar/utils/calendar_strings.dart';

class LessonsClosedDay extends StatelessWidget
{
  final String? message;

  const LessonsClosedDay({super.key, this.message});

  @override
  Widget build(BuildContext context)
  {
    return AppEmptyRoom(
      card: AppEmptyCard(
        icon: Icons.event_busy_rounded,
        message: kAssociationClosedTitle,
        detail: message,
      ),
    );
  }
}
