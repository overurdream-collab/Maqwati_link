import 'package:flutter/material.dart';

/// Shared geometry for the main-page ad and each swipeable balance card.
class HomeFeatureFrame extends StatelessWidget {
  const HomeFeatureFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: 174,
    child: ClipRRect(borderRadius: BorderRadius.circular(18), child: child),
  );
}
