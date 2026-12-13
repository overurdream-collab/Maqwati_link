import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Always points visually toward the right. Flutter's arrow glyphs can mirror
/// with RTL; the explicit icon direction prevents a second flip.
class MaqwatiBackButton extends StatelessWidget {
  const MaqwatiBackButton({
    super.key,
    this.onPressed,
    this.tooltip = 'رجوع',
    this.enabled = true,
    this.color,
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final bool enabled;
  final Color? color;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: !enabled
            ? null
            : onPressed ?? () => Navigator.of(context).maybePop(),
        icon: Icon(
          Icons.arrow_forward_rounded,
          textDirection: TextDirection.ltr,
          color: color,
        ),
      );
}

/// Standard route chrome: no meaningless arrow on a navigation root. An
/// inline screen can supply a leading button when Back changes local state.
class MaqwatiAppBar extends StatelessWidget implements PreferredSizeWidget {
  const MaqwatiAppBar({
    super.key,
    required this.title,
    this.leading,
    this.actions,
  });

  final Widget title;
  final Widget? leading;
  final List<Widget>? actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
        title: title,
        leading: leading ??
            (ModalRoute.of(context)?.impliesAppBarDismissal == true
                ? const MaqwatiBackButton()
                : null),
        actions: actions,
      );
}

/// Shared compact identity for the movement, customer and workspace tabs.
class MaqwatiSectionHeading extends StatelessWidget {
  const MaqwatiSectionHeading({
    super.key,
    required this.title,
    required this.icon,
    this.subtitle,
  });

  final String title;
  final IconData icon;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: c.cardBorder),
        borderRadius: BorderRadius.circular(17),
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [Color.lerp(c.card, c.petrol, .13)!, c.card],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(children: [
          ExcludeSemantics(
            child: Container(
              width: 37,
              height: 37,
              decoration: BoxDecoration(
                color: Color.lerp(c.card, c.petrol, .16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 21, color: c.petrol),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  container: true,
                  header: true,
                  child: Text(title,
                      style: TextStyle(
                          color: c.text,
                          fontSize: 17,
                          fontWeight: FontWeight.w900)),
                ),
                if (subtitle != null)
                  Text(subtitle!,
                      style: TextStyle(color: c.muted, fontSize: 11)),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}
