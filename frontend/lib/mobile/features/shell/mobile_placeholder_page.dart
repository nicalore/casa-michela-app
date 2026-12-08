import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../layout/mobile_breakpoints.dart';
import '../../shared/widgets/mobile_empty_card.dart';
import '../../shared/widgets/mobile_nav_sheet.dart';

const double _margin = 20;

class MobilePlaceholderPage extends StatelessWidget
{
  final String title;

  // Null: «In arrivo».
  final String? message;
  final IconData icon;

  const MobilePlaceholderPage({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.construction_rounded,
  });

  @override
  Widget build(BuildContext context)
  {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(_margin, 4, _margin, MobileNavSheet.collapsedHeightFor(context)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 30,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: Colors.white,
              ),
            ),
            Expanded(
              child: Center(
                child: MobileEmptyCard(
                  icon: icon,
                  message: message ?? tr('In arrivo', 'Coming soon'),
                  tablet: MobileBreakpoints.of(context).isTablet,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
