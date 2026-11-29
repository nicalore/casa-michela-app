import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/language/app_language.dart';
import '../../../shared/widgets/page_transition.dart';
import '../../../shared/widgets/app_gradient_button.dart';
import '../../../shared/widgets/scroll_edge_fade.dart';
import '../models/person_item.dart';
import '../widgets/person_detail_cards.dart';
import '../widgets/person_detail_widgets.dart';

class PersonInfoTab extends StatelessWidget
{
  final PersonItem person;
  final VoidCallback onEdit;

  // Null when the person has no enrollment form to generate.
  final VoidCallback? onGenerateForm;

  // Null for a member: ISCRIVI is for someone on file who is none.
  final VoidCallback? onEnroll;

  final bool isGeneratingForm;

  const PersonInfoTab({
    super.key,
    required this.person,
    required this.onEdit,
    this.onGenerateForm,
    this.onEnroll,
    this.isGeneratingForm = false,
  });

  Widget _buildFullWidthCard(PersonDetailCard card)
  {
    return SizedBox(width: double.infinity, child: card);
  }

  @override
  Widget build(BuildContext context)
  {
    final String editLabel = tr('MODIFICA ANAGRAFICA', 'EDIT PERSONAL DETAILS');
    final String enrollLabel = tr('ISCRIVI', 'ENROL');
    // Side by side, the two are as wide as the wider.
    final double? pairWidth = onEnroll == null
        ? null
        : math.max(
            AppGradientButton.oneLineWidth(context, editLabel, icon: true),
            AppGradientButton.oneLineWidth(context, enrollLabel, icon: true),
          );

    return ScrollEdgeFade(
      child: TransitionScrollView(
        padding: const EdgeInsets.only(top: 16, bottom: 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: pageTransitionBlocks([
                PersonDetailCardPair(
                  first: identityCard(person),
                  second: residenceCard(person),
                ),
                const SizedBox(height: 24),
                PersonDetailCardPair(
                  first: birthCard(person),
                  second: contactsCard(person),
                ),
                for (final card in roleDetailCards(person, withCertifications: false, inCompensi: true)) ...[
                  const SizedBox(height: 24),
                  _buildFullWidthCard(card),
                ],
                const SizedBox(height: 48),
                Center(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 16,
                    runSpacing: 16,
                    children: [
                      AppGradientButton(
                        label: editLabel,
                        icon: Icons.edit_rounded,
                        width: pairWidth,
                        onPressed: onEdit,
                      ),
                      if (onEnroll case final VoidCallback enroll)
                        AppGradientButton(
                          label: enrollLabel,
                          icon: Icons.how_to_reg_rounded,
                          width: pairWidth,
                          onPressed: enroll,
                        ),
                      if (onGenerateForm case final VoidCallback generate)
                        AppGradientButton(
                          label: tr('GENERA DOCUMENTI DI ISCRIZIONE', 'CREATE ENROLMENT DOCUMENTS'),
                          icon: Icons.picture_as_pdf_outlined,
                          busy: isGeneratingForm,
                          onPressed: generate,
                        ),
                    ],
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
