import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../models/app_models.dart';
import '../../services/movement_report.dart';
import '../finance_display.dart';

/// A4 report using the same local Arabic shaping approach as account PDFs.
abstract final class MovementReportPdf {
  static const _width = 794;
  static const _height = 1123;
  static const _rowsPerPage = 15;

  static Future<Uint8List> create(MovementReport report) async {
    final document = pw.Document();
    for (final currency in report.currencies) {
      final rows = report.rows.where((r) => r.currency == currency).toList();
      final count =
          rows.isEmpty ? 1 : (rows.length + _rowsPerPage - 1) ~/ _rowsPerPage;
      for (var i = 0; i < count; i++) {
        final image = await _page(report, currency, rows, i, count);
        document.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Image(
              pw.MemoryImage(image),
              fit: pw.BoxFit.fill,
              width: PdfPageFormat.a4.width,
              height: PdfPageFormat.a4.height,
            ),
          ),
        );
      }
    }
    return document.save();
  }

  static Future<Uint8List> _page(
    MovementReport report,
    CurrencyCode currency,
    List<MovementReportRow> rows,
    int page,
    int count,
  ) async {
    const blue = Color(0xff173973);
    const white = Color(0xffffffff);
    const muted = Color(0xff405873);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    void box(double x, double y, double w, double h, Color color) {
      canvas.drawRect(Rect.fromLTWH(x, y, w, h), Paint()..color = color);
    }

    void label(
      String value,
      double right,
      double top,
      double width, {
      double size = 15,
      Color color = blue,
      bool bold = false,
      bool leftToRight = false,
      int lines = 1,
    }) {
      final painter = TextPainter(
        textDirection: leftToRight ? TextDirection.ltr : TextDirection.rtl,
        textAlign: TextAlign.right,
        maxLines: lines,
        ellipsis: '…',
        text: TextSpan(
          text: value,
          style: TextStyle(
            fontSize: size,
            fontFamily: 'Cairo',
            color: color,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      )..layout(maxWidth: width);
      painter.paint(canvas, Offset(right - width, top));
      painter.dispose();
    }

    String total(MovementStatus status, MovementType type) =>
        FinanceDisplay.amount(
          rows
              .where((row) => row.status == status && row.type == type)
              .fold(Decimal.zero, (sum, row) => sum + row.amount),
        );

    box(0, 0, _width.toDouble(), _height.toDouble(), white);
    box(0, 0, _width.toDouble(), 115, blue);
    label(
      'مقوتي لينك | تقرير الحركة',
      755,
      19,
      720,
      size: 28,
      color: white,
      bold: true,
    );
    label(
      '${FinanceDisplay.currencyName(currency)} (${currency.name.toUpperCase()})',
      755,
      62,
      450,
      size: 19,
      color: white,
    );
    label(
      '${movementReportDate(report.from)}  –  ${movementReportDate(report.to)}',
      320,
      67,
      280,
      color: white,
      leftToRight: true,
    );
    label(
      'التاريخ الأصلي للعملية بتوقيت عدن • من سجل الخادم • جميع الحالات',
      754,
      129,
      720,
      color: muted,
    );
    label(
      'إجماليات الفترة للعملة المحددة • ${rows.length} حركة',
      754,
      156,
      720,
      size: 19,
      bold: true,
    );
    final summaries = [
      (MovementStatus.approved, 'معتمدة | مؤثرة في الرصيد'),
      (MovementStatus.pending, 'معلّقة | خارج الرصيد'),
      (MovementStatus.rejected, 'مرفوضة | خارج الرصيد'),
      (MovementStatus.cancelled, 'ملغاة أو مستبدلة | خارج الرصيد'),
    ];
    for (final (index, (status, title)) in summaries.indexed) {
      final y = 188.0 + index * 23;
      if (index.isEven) box(35, y - 1, 722, 23, const Color(0xffeef5ff));
      label(title, 746, y, 340);
      label('ديون: ${total(status, MovementType.debt)}', 402, y, 200);
      label('تسديدات: ${total(status, MovementType.payment)}', 207, y, 165);
    }
    box(35, 284, 722, 30, blue);
    label('التاريخ / المرجع', 746, 288, 150, color: white, bold: true);
    label(
      report.merchant ? 'العميل / البيان' : 'التاجر / البيان',
      584,
      288,
      264,
      color: white,
      bold: true,
    );
    label('نوع العملية وحالتها', 313, 288, 145, color: white, bold: true);
    label('المبلغ', 154, 288, 116, color: white, bold: true);
    final first = page * _rowsPerPage;
    for (var i = first; i < rows.length && i < first + _rowsPerPage; i++) {
      final row = rows[i];
      final y = 315.0 + (i - first) * 49;
      if (i.isEven) box(35, y, 722, 48, const Color(0xfff1f6fc));
      label(
        movementReportDate(row.recordedAt),
        746,
        y + 3,
        150,
        leftToRight: true,
      );
      label(
        row.reference,
        746,
        y + 21,
        151,
        size: 9,
        color: muted,
        leftToRight: true,
        lines: 2,
      );
      label(row.party, 584, y + 2, 264, bold: true);
      label(
        row.details.isEmpty ? '—' : row.details,
        584,
        y + 20,
        264,
        size: 11,
        color: muted,
        lines: 2,
      );
      label(row.type == MovementType.debt ? 'دين' : 'تسديد', 313, y + 2, 144);
      label(
        switch (row.status) {
          MovementStatus.approved => 'معتمدة',
          MovementStatus.pending => 'معلّقة',
          MovementStatus.rejected => 'مرفوضة',
          MovementStatus.cancelled => 'ملغاة / مستبدلة',
        },
        313,
        y + 21,
        144,
        size: 12,
        color: muted,
      );
      label(
        FinanceDisplay.amount(row.amount),
        154,
        y + 4,
        112,
        size: 12,
        bold: true,
        leftToRight: true,
        lines: 2,
      );
    }
    if (rows.isEmpty)
      label('لا توجد حركات خلال الفترة المحددة.', 746, 333, 710);
    label(
      'صفحة ${page + 1} من $count لهذه العملة • لا تُجمع العملات',
      746,
      1072,
      700,
      color: muted,
      size: 13,
    );
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(_width, _height);
      try {
        final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }
}
