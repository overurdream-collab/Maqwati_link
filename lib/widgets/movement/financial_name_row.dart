import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';

/// Matching list surface for customer accounts and financial movements.
class FinancialNameCard extends StatelessWidget {
  const FinancialNameCard({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final radius = BorderRadius.circular(14);
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: c.cardBorder),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.all(11), child: child),
      ),
    );
  }
}

/// Shared horizontal geometry keeps the name in the same space even when
/// the trailing account state and movement amount have different lengths.
class FinancialNameRow extends StatelessWidget {
  const FinancialNameRow({
    super.key,
    required this.name,
    required this.subtitle,
    this.subtitleDirection,
    this.trailing,
  });

  final String name;
  final String subtitle;
  final TextDirection? subtitleDirection;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: c.pale,
            child: Icon(Icons.person_rounded, size: 18, color: c.petrol),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.text,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  textDirection: subtitleDirection,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.muted, fontSize: 10),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: constraints.maxWidth * .36,
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: trailing,
            ),
          ),
        ],
      ),
    );
  }
}
