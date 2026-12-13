/// Shared right-to-left column order for the account screen and its PDFs.
enum CustomerStatementColumn {
  date('التاريخ', 20),
  description('البيان', 29),
  amount('المبلغ', 22),
  status('الحالة', 17),
  type('النوع', 12);

  const CustomerStatementColumn(this.title, this.weight);
  final String title;
  final int weight;

  /// Column right edge and available text width inside the common PDF grid.
  (double, double) get pdfBounds {
    const right = 754.0;
    const span = 715.0;
    final previous =
        values.take(index).fold<int>(0, (sum, item) => sum + item.weight);
    return (right - span * previous / 100, span * weight / 100 - 10);
  }
}
