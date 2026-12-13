import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/fin08_api_client.dart';
import '../../services/movement_report.dart';
import '../../services/report_pdf_output.dart';
import 'movement_report_pdf.dart';

class MovementExportButton extends StatefulWidget {
  const MovementExportButton({
    super.key,
    required this.gateway,
    required this.from,
    required this.to,
    required this.currency,
    required this.merchant,
  });

  final Fin08HttpClaimsGateway? gateway;
  final DateTime from, to;
  final CurrencyCode? currency;
  final bool merchant;

  @override
  State<MovementExportButton> createState() => _MovementExportButtonState();
}

class _MovementExportButtonState extends State<MovementExportButton>
    with AutomaticKeepAliveClientMixin {
  bool _busy = false;

  @override
  bool get wantKeepAlive => _busy;

  Future<void> _export() async {
    final gateway = widget.gateway;
    if (gateway == null) {
      _message('التصدير متاح فقط من الحساب الموثق المتصل بالخادم.');
      return;
    }
    final from = widget.from;
    final to = widget.to;
    final currency = widget.currency;
    final merchant = widget.merchant;
    setState(() => _busy = true);
    updateKeepAlive();
    try {
      final report = await MovementReport.load(
        gateway,
        from: from,
        to: to,
        currency: currency,
        merchant: merchant,
      );
      if (!mounted || gateway != widget.gateway) return;
      final bytes = await MovementReportPdf.create(report);
      if (!mounted || gateway != widget.gateway) return;
      final saved = await ReportPdfOutput.save(
        bytes,
        'maqwati_movement_${movementReportDate(from)}_${movementReportDate(to)}.pdf',
      );
      if (mounted && saved) _message('تم تصدير تقرير الحركة.');
    } on Fin08ApiError catch (error) {
      if (mounted) _message(error.message);
    } catch (_) {
      if (mounted) _message('تعذّر إكمال تقرير الحركة. حاول مرة أخرى.');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        updateKeepAlive();
      }
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FilledButton(
      onPressed: _busy ? null : _export,
      child: Text(
        _busy ? 'جارٍ التصدير…' : 'تصدير التقرير',
        textAlign: TextAlign.center,
      ),
    );
  }
}
