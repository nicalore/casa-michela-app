import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/language/app_language.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_message.dart';
import '../../../core/utils/money.dart';
import '../../../services/api_service.dart';
import '../../../shared/widgets/app_dialog_stack.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/dialog_components.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../association/tabs/tariffs/tariffs_strings.dart' show kInsuranceFee, kMembershipFee;
import '../models/annual_renewal_item.dart';
import '../models/student_payments_item.dart';
import '../utils/payments_strings.dart';
import '../utils/renewal_strings.dart';
import 'payment_dialog_parts.dart';

// The administrator's renewal: both fees of the new year, paid whole, with a date and a method.
// Whatever the day of January, the new year runs from the 1st. Pops the payments as they now stand.
Future<StudentPaymentsItem?> showAnnualRenewalDialog({
  required BuildContext context,
  required String taxCode,
  required String name,
  required AnnualRenewalItem renewal,
  String? method,
})
{
  return showBlurredDialog<StudentPaymentsItem>(
    context: context,
    barrierLabel: 'AnnualRenewal',
    builder: (_) => _AnnualRenewalDialog(taxCode: taxCode, name: name, renewal: renewal, method: method),
  );
}

String _field(int cents) => formatAmount(cents).replaceFirst('€', '').trim();

class _AnnualRenewalDialog extends StatefulWidget
{
  final String taxCode;
  final String name;
  final AnnualRenewalItem renewal;
  final String? method;

  const _AnnualRenewalDialog({required this.taxCode, required this.name, required this.renewal, this.method});

  @override
  State<_AnnualRenewalDialog> createState() => _AnnualRenewalDialogState();
}

class _AnnualRenewalDialogState extends State<_AnnualRenewalDialog>
{
  late final TextEditingController _membership = TextEditingController(
    text: _field(widget.renewal.membershipCents),
  );
  late final TextEditingController _insurance = TextEditingController(text: _field(widget.renewal.insuranceCents));
  late final PaymentInput _payment = PaymentInput(method: widget.method);
  String? _membershipError;
  String? _insuranceError;
  bool _saving = false;

  int get _year => widget.renewal.year;

  @override
  void dispose()
  {
    _membership.dispose();
    _insurance.dispose();
    _payment.dispose();
    super.dispose();
  }

  int get _total => (parseAmountCents(_membership.text) ?? 0) + (parseAmountCents(_insurance.text) ?? 0);

  static String? _errorOf(TextEditingController controller)
  {
    final int? cents = parseAmountCents(controller.text);

    if (controller.text.trim().isEmpty)
    {
      return kRequiredField;
    }

    return cents == null || cents <= 0 ? kInvalidAmountMessage : null;
  }

  Widget _amount(TextEditingController controller, String label, String? error, ValueChanged<String?> onError)
  {
    return AppTextField(
      controller: controller,
      label: label,
      hintText: tr('Es. 15,00', 'E.g. 15.00'),
      keyboardType: TextInputType.number,
      errorText: error,
      onChanged: (_) => setState(() => onError(null)),
    );
  }

  Future<void> _save() async
  {
    _membershipError = _errorOf(_membership);
    _insuranceError = _errorOf(_insurance);

    final Map<String, dynamic>? payment = _payment.read();
    setState(() {});

    if (payment == null || _membershipError != null || _insuranceError != null)
    {
      return;
    }

    setState(() => _saving = true);

    StudentPaymentsItem? saved;

    try
    {
      saved = await ApiService().renewEnrolmentYear(
        taxCode: widget.taxCode,
        membershipCents: parseAmountCents(_membership.text)!,
        insuranceCents: parseAmountCents(_insurance.text)!,
        payment: payment,
      );
    }
    catch (error)
    {
      if (mounted)
      {
        CustomSnackBar.show(context: context, message: readableApiError(error), isError: true);
      }
    }

    if (!mounted)
    {
      return;
    }

    if (saved == null)
    {
      setState(() => _saving = false);

      return;
    }

    Navigator.of(context).pop(saved);
  }

  @override
  Widget build(BuildContext context)
  {
    final TextStyle total = GoogleFonts.plusJakartaSans(
      fontSize: 16.5,
      fontWeight: FontWeight.w800,
      color: AppTheme.trialOceanText,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return AppDialogStack(
      eyebrow: kRenewalEyebrow,
      title: widget.name,
      maxWidth: kPaymentDialogWidth,
      footer: paymentDialogFooter(kRenewEnrolmentLabel, Icons.autorenew_rounded, _saving, _save),
      children: [
        AppDialogPill(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PaymentFactBox(eyebrow: renewalYearBox(_year), text: renewalValidity(_year)),
              PaymentBlockTitle(renewalFeesTitle(_year)),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _amount(_membership, kMembershipFee, _membershipError, (e) => _membershipError = e),
                  ),
                  const SizedBox(width: kPaymentFieldGap),
                  Expanded(
                    child: _amount(_insurance, kInsuranceFee, _insuranceError, (e) => _insuranceError = e),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: Text(kSettleTotal, style: total)),
                  Text(formatAmount(_total), style: total.copyWith(fontSize: 18, color: AppTheme.modifiedAccent)),
                ],
              ),
              PaymentFields(input: _payment, title: kPaymentBlock, onChanged: () => setState(() {})),
            ],
          ),
        ),
      ],
    );
  }
}
