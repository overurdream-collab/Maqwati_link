import 'package:flutter/widgets.dart';

/// Shared geometry for merchant and customer financial summary carousels.
abstract final class AppLayout {
  static double financialCardHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    // Arabic labels wrap on narrow carousel cards. Keep space for those lines
    // instead of clipping text or shrinking the user's accessibility setting.
    final narrowAllowance = MediaQuery.sizeOf(context).width < 360 ? 32 : 0;
    return 240 * scale + (scale > 1 ? (scale - 1) * 280 : 0) + narrowAllowance;
  }
}
