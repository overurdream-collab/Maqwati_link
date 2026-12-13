import 'package:flutter/material.dart';
import 'maqwati_navigation.dart';
import '../theme/app_colors.dart';
import '../theme/premium_tokens.dart';

/// Fixed header shared by all merchant screens (RTL):
/// profile / greeting on the right; settings, notifications, night mode
/// on the left, matching the approved mobile preview.
class AppTopBar extends StatelessWidget {
  const AppTopBar({
    super.key,
    required this.isDark,
    required this.onSettingsTap,
    required this.onNotificationsTap,
    required this.onThemeTap,
    this.accountName = 'حساب التاجر',
    this.onBack,
  });

  final bool isDark;
  final VoidCallback onSettingsTap;
  final VoidCallback onNotificationsTap;
  final VoidCallback onThemeTap;
  final String accountName;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final greeting = DateTime.now().hour < 12 ? 'صباح الخير،' : 'مساء الخير،';
    return Padding(
      padding: const EdgeInsets.fromLTRB(11, 16, 14, 10),
      child: Row(
        children: [
          if (onBack != null)
            MaqwatiBackButton(
              key: const Key('workspace_tab_back'),
              tooltip: 'العودة للرئيسية',
              onPressed: onBack,
              color: c.petrol,
            ),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: c.pale,
              shape: BoxShape.circle,
              border: Border.all(color: c.mint, width: 2),
            ),
            alignment: Alignment.center,
            clipBehavior: Clip.antiAlias,
            child: Image.asset(
              context.premium.characterAsset,
              width: 40,
              height: 40,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              cacheWidth: (40 * MediaQuery.devicePixelRatioOf(context)).ceil(),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(greeting,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    )),
                Text(
                  accountName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.link,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 3),
          // In RTL visual order: notifications → theme → settings.
          AppSquareIconButton(
            icon: Icons.notifications_none_rounded,
            tooltip: 'التنبيهات',
            onTap: onNotificationsTap,
          ),
          const SizedBox(width: 5),
          AppSquareIconButton(
            icon: isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            tooltip: isDark ? 'الوضع النهاري' : 'الوضع الليلي',
            onTap: onThemeTap,
          ),
          const SizedBox(width: 5),
          AppSquareIconButton(
            icon: Icons.settings_rounded,
            tooltip: 'الضبط',
            onTap: onSettingsTap,
          ),
        ],
      ),
    );
  }
}

class AppSquareIconButton extends StatelessWidget {
  const AppSquareIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
        width: 48,
        height: 48,
        child: Tooltip(
          message: tooltip,
          excludeFromSemantics: true,
          child: Semantics(
              button: true,
              label: tooltip,
              excludeSemantics: true,
              onTap: onTap,
              child: Material(
                color: c.card,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  customBorder: const CircleBorder(),
                  child: Center(
                      child: Container(
                    width: 37,
                    height: 37,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: c.cardBorder),
                    ),
                    child: Icon(icon, size: 19, color: c.petrol),
                  )),
                ),
              )),
        ));
  }
}

/// One shared layout for both roles; destinations and center action stay role-specific.
class AppBottomBar extends StatelessWidget {
  const AppBottomBar(
      {super.key,
      required this.selectedIndex,
      required this.onSelect,
      required VoidCallback onAdd})
      : onCenter = onAdd,
        customer = false;
  const AppBottomBar.customer(
      {super.key, required this.selectedIndex, required this.onSelect})
      : onCenter = null,
        customer = true;

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback? onCenter;
  final bool customer;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final scaled = MediaQuery.textScalerOf(context).scale(11);
    final height = 84.0 + (scaled > 11 ? (scaled - 11) * 2.4 : 0);
    final centerLabel = customer ? 'استديو' : 'إضافة سريعة';
    final actionGradient = context.premium.accessibleAction;
    return SizedBox(
      key: Key(
          customer ? 'customer_green_bottom_bar' : 'merchant_green_bottom_bar'),
      height: height,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(
            top: 8,
            child: DecoratedBox(
                key: const Key('workspace_nav_surface'),
                decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [c.pale, c.card],
              ),
              border: Border(top: BorderSide(color: c.cardBorder)),
              boxShadow: [
                BoxShadow(
                    color: c.text.withValues(alpha: .06),
                    blurRadius: 24,
                    offset: const Offset(0, -7))
              ],
            ))),
        Positioned.fill(
            top: 8,
            child: Row(children: [
              _item(context, 0, 'الرئيسية', Icons.home_outlined),
              _item(context, 1, 'الحركة', Icons.history_rounded),
              const Expanded(child: SizedBox.shrink()),
              _item(
                  context,
                  3,
                  customer ? 'التجار' : 'العملاء',
                  customer
                      ? Icons.storefront_outlined
                      : Icons.people_outline_rounded),
              _item(
                  context,
                  4,
                  customer ? 'اكتشف' : 'مساحتي',
                  customer
                      ? Icons.explore_outlined
                      : Icons.person_outline_rounded),
            ])),
        Align(
            alignment: Alignment.topCenter,
            child: Semantics(
              label: centerLabel,
              button: true,
              selected: customer && selectedIndex == 2,
              excludeSemantics: true,
              onTap: customer ? () => onSelect(2) : onCenter,
              child: Tooltip(
                  message: centerLabel,
                  child: Material(
                    color: actionGradient.colors.first,
                    elevation: 4,
                    shape: const CircleBorder(),
                    child: InkWell(
                      key: customer
                          ? const Key('customer_nav_2')
                          : const Key('merchant_quick_add'),
                      onTap: customer ? () => onSelect(2) : onCenter,
                      customBorder: const CircleBorder(),
                      child: Ink(
                          key: const Key('workspace_nav_center_art'),
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            gradient: actionGradient,
                            shape: BoxShape.circle,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                      customer
                                          ? Icons.photo_library_rounded
                                          : Icons.add_rounded,
                                      size: customer ? 25 : 31,
                                      color: Colors.white),
                                  if (customer)
                                    Flexible(
                                        child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Text('استديو',
                                                style: TextStyle(
                                                    fontSize: 11,
                                                    height: 1.1,
                                                    fontWeight: FontWeight.w800,
                                                    color: Colors.white)))),
                                ]),
                          )),
                    ),
                  )),
            )),
      ]),
    );
  }

  Widget _item(BuildContext context, int index, String label, IconData icon) {
    final c = context.colors, active = selectedIndex == index;
    final ink = active ? c.link : c.text;
    return Expanded(
        child: Semantics(
      key: Key('${customer ? 'customer' : 'merchant'}_nav_$index'),
      label: label,
      button: true,
      selected: active,
      excludeSemantics: true,
      onTap: () => onSelect(index),
      child: InkWell(
        onTap: () => onSelect(index),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
          decoration: BoxDecoration(
              color: active
                  ? Color.alphaBlend(c.link.withValues(alpha: .09), c.pale)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(18)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 23, color: ink),
              const SizedBox(height: 4),
              Flexible(
                  child: Text(label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: TextStyle(
                          fontSize: 11,
                          height: 1.1,
                          fontWeight:
                              active ? FontWeight.w800 : FontWeight.w500,
                          color: ink))),
            ]),
          ),
        ),
      ),
    ));
  }
}

/// Reusable section heading for incoming Movement/Customers screens.
class AppSectionTitle extends StatelessWidget {
  const AppSectionTitle({super.key, required this.title, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      children: [
        Expanded(
          child: Text(title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: c.text,
              )),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class AppSurface extends StatelessWidget {
  const AppSurface(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: c.cardBorder),
        boxShadow: AppColors.cardShadow,
      ),
      child: child,
    );
  }
}
