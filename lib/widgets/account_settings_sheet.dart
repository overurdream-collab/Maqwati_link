import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/support_pilot.dart';

import '../theme/app_colors.dart';
import '../theme/account_appearance.dart';
import '../theme/premium_tokens.dart';
import 'maqwati_navigation.dart';

/// Shared settings page. Only supplied destinations render as action rows;
/// account details and privacy information are always read-only.
class AccountSettingsSheet extends StatelessWidget {
  const AccountSettingsSheet({
    super.key,
    required this.accountName,
    required this.roleLabel,
    this.address,
    this.phone,
    this.onChangeTheme,
    this.onOpenFin08,
    this.onOpenCustomerCode,
    this.onOpenSubscriptions,
    this.onOpenEngagement,
    this.onOpenStaff,
    this.onOpenWorkspaces,
    this.onLogout,
  });

  final String accountName;
  final String roleLabel;
  final String? address;
  final String? phone;
  final VoidCallback? onChangeTheme;
  final VoidCallback? onOpenFin08;
  final VoidCallback? onOpenCustomerCode;
  final VoidCallback? onOpenSubscriptions, onOpenEngagement;
  final VoidCallback? onOpenStaff, onOpenWorkspaces;
  final VoidCallback? onLogout;

  static Future<void> open(
    BuildContext context, {
    required String accountName,
    required String roleLabel,
    String? address,
    String? phone,
    VoidCallback? onChangeTheme,
    VoidCallback? onOpenFin08,
    VoidCallback? onOpenCustomerCode,
    VoidCallback? onOpenSubscriptions,
    VoidCallback? onOpenEngagement,
    VoidCallback? onOpenStaff,
    VoidCallback? onOpenWorkspaces,
    VoidCallback? onLogout,
  }) =>
      Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => AccountSettingsSheet(
          accountName: accountName,
          roleLabel: roleLabel,
          address: address,
          phone: phone,
          onChangeTheme: onChangeTheme,
          onOpenFin08: onOpenFin08,
          onOpenCustomerCode: onOpenCustomerCode,
          onOpenSubscriptions: onOpenSubscriptions,
          onOpenEngagement: onOpenEngagement,
          onOpenStaff: onOpenStaff,
          onOpenWorkspaces: onOpenWorkspaces,
          onLogout: onLogout,
        ),
      ));

  Future<void> _openSupport(BuildContext context, Uri uri) async {
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Exception {
      // Keep the settings page available if the test browser cannot open.
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر فتح صفحة الدعم التجريبية')),
      );
    }
  }

  // Existing destinations are owned by the role workspace navigator. Pop the
  // settings route first, preserving the tab and the workspace's back history.
  void _launch(BuildContext context, VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  void _openDetails(BuildContext context) {
    Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => _SettingsFrame(
        title: 'بيانات الحساب',
        subtitle: 'عرض بيانات الحساب',
        children: [
          _SettingsGroup(
            children: [
              _info('settings_profile_name', Icons.badge_outlined, 'الاسم',
                  accountName),
              _info(
                  'settings_profile_phone',
                  Icons.phone_android_outlined,
                  'رقم الجوال',
                  phone?.trim().isNotEmpty == true ? phone! : 'غير متاح'),
              _info(
                  'settings_profile_address',
                  Icons.location_on_outlined,
                  'العنوان',
                  address?.trim().isNotEmpty == true ? address! : 'غير متاح'),
            ],
          ),
          const SizedBox(height: 14),
          const _SettingsGroup(
            children: [
              _SettingsRow(
                icon: Icons.shield_outlined,
                title: 'الخصوصية والأمان',
                subtitle: 'البيانات المالية للحسابات المخوّلة فقط.',
              ),
            ],
          ),
        ],
      ),
    ));
  }

  Future<void> _choosePalette(
    BuildContext context,
    AccountAppearance appearance,
  ) async {
    final pink = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('لون الثيم'),
        children: [
          for (final (value, label) in [
            (false, 'الأزرق الملكي'),
            (true, 'الوردي'),
          ])
            SimpleDialogOption(
              key: Key(value ? 'settings_select_pink' : 'settings_select_blue'),
              onPressed: () => Navigator.of(dialogContext).pop(value),
              child: Row(
                children: [
                  if (appearance.pink == value) ...[
                    const Icon(Icons.check_rounded, size: 18),
                    const SizedBox(width: 8),
                  ],
                  Expanded(child: Text(label)),
                ],
              ),
            ),
        ],
      ),
    );
    if (context.mounted && pink != null) appearance.select(pink);
  }

  _SettingsRow _info(String key, IconData icon, String label, String value) =>
      _SettingsRow(key: Key(key), icon: icon, title: label, subtitle: value);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final appearance = AppearanceScope.maybeOf(context);
    final support = supportPilotUri(
      const String.fromEnvironment('MAQWATI_SUPPORT_PILOT_URL'),
    );

    return _SettingsFrame(
      title: 'الضبط',
      subtitle: 'الحساب وتفضيلات التطبيق',
      children: [
        _AccountCard(name: accountName, role: roleLabel),
        const _Heading('الحساب والعمل'),
        _SettingsGroup(
          children: [
            _SettingsRow(
              key: const Key('settings_profile'),
              icon: Icons.person_outline_rounded,
              title: 'بيانات الحساب',
              subtitle: 'الاسم ورقم الجوال والعنوان',
              onTap: () => _openDetails(context),
            ),
            if (onOpenCustomerCode case final open?)
              _SettingsRow(
                key: const Key('settings_customer_contact_qr'),
                icon: Icons.qr_code_2_rounded,
                title: 'كود رقمي للتاجر',
                subtitle: 'مشاركة رقم الجوال دون اعتماد ارتباط أو مبلغ',
                onTap: () => _launch(context, open),
              ),
            if (onOpenSubscriptions case final open?)
              _SettingsRow(
                key: const Key('settings_packages'),
                icon: Icons.credit_card_rounded,
                title: 'الباقات والاشتراك',
                subtitle: 'الباقة الحالية والطلبات',
                onTap: () => _launch(context, open),
              ),
            if (onOpenWorkspaces case final open?)
              _SettingsRow(
                key: const Key('settings_workspaces'),
                icon: Icons.work_outline_rounded,
                title: 'حسابات العمل',
                subtitle: 'الدعوات والمتاجر المصرح بها',
                onTap: () => _launch(context, open),
              ),
            if (onOpenStaff case final open?)
              _SettingsRow(
                key: const Key('settings_staff'),
                icon: Icons.groups_outlined,
                title: 'موظفو المتجر',
                subtitle: 'الفريق والصلاحيات',
                onTap: () => _launch(context, open),
              ),
            if (onOpenFin08 case final open?)
              _SettingsRow(
                key: const Key('settings_open_fin08'),
                icon: Icons.menu_book_outlined,
                title: 'السجل المالي',
                subtitle: 'العملاء والعلاقات والمطالبات الموثقة',
                onTap: () => _launch(context, open),
              ),
          ],
        ),
        if (onChangeTheme != null || appearance?.hasAccount == true) ...[
          const _Heading('تفضيلات التطبيق'),
          _SettingsGroup(
            children: [
              if (appearance?.hasAccount == true)
                _SettingsRow(
                  key: const Key('settings_color_palette'),
                  icon: Icons.palette_outlined,
                  title: 'لون الثيم',
                  subtitle: 'اختيار مستقل عن النهاري والليلي',
                  status: appearance!.pink ? 'وردي' : 'أزرق ملكي',
                  onTap: () => _choosePalette(context, appearance),
                ),
              if (onChangeTheme case final change?)
                _SettingsRow(
                  key: const Key('settings_appearance'),
                  icon: dark
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                  title: 'مظهر التطبيق',
                  subtitle: 'التبديل بين النهاري والليلي',
                  status: dark ? 'ليلي' : 'نهاري',
                  onTap: change,
                ),
            ],
          ),
        ],
        if (onOpenEngagement != null || support != null) ...[
          const _Heading('المساعدة والمعلومات'),
          _SettingsGroup(
            children: [
              if (support != null)
                _SettingsRow(
                  key: const Key('settings_support_pilot'),
                  icon: Icons.support_agent_rounded,
                  title: 'خدمة العملاء (تجريبي)',
                  subtitle: 'استخدم بيانات اختبار فقط',
                  onTap: () => _openSupport(context, support),
                ),
              if (onOpenEngagement case final open?)
                _SettingsRow(
                  key: const Key('settings_engagement'),
                  icon: Icons.chat_bubble_outline_rounded,
                  title: 'شاركنا رأيك',
                  subtitle: 'الاقتراحات والشكاوى',
                  onTap: () => _launch(context, open),
                ),
            ],
          ),
        ],
        if (onLogout case final logout?) ...[
          const SizedBox(height: 14),
          OutlinedButton.icon(
            key: const Key('settings_logout'),
            onPressed: () => _launch(context, logout),
            style: OutlinedButton.styleFrom(
              foregroundColor: c.danger,
              backgroundColor: c.card,
              side: BorderSide(color: c.danger.withValues(alpha: .37)),
            ),
            icon: const Icon(Icons.logout_rounded, size: 18),
            label: const Text('تسجيل الخروج'),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          'مقوتي لينك',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, color: c.muted),
        ),
      ],
    );
  }
}

class _SettingsFrame extends StatelessWidget {
  const _SettingsFrame({
    required this.title,
    required this.subtitle,
    required this.children,
  });
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: c.background,
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: ListView(
                key: const Key('account_settings_sections'),
                padding: const EdgeInsets.fromLTRB(15, 13, 15, 22),
                children: [
                  Row(
                    children: [
                      Material(
                        color: c.card,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: c.cardBorder),
                        ),
                        child: MaqwatiBackButton(color: c.link),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(title,
                                  style: TextStyle(
                                    fontSize: 22,
                                    height: 1.35,
                                    fontWeight: FontWeight.w900,
                                    color: c.text,
                                  )),
                            ),
                            Text(subtitle,
                                style: TextStyle(fontSize: 11, color: c.muted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 13),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.name, required this.role});
  final String name;
  final String role;

  @override
  Widget build(BuildContext context) {
    final visual = context.premium;
    return ClipRRect(
      borderRadius: BorderRadius.circular(17),
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: visual.forWhiteText(visual.action)),
        child: Stack(
          children: [
            PositionedDirectional(
              end: -38,
              top: -99,
              child: IgnorePointer(
                child: Container(
                  width: 168,
                  height: 168,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white24),
                    boxShadow: const [
                      BoxShadow(color: Colors.white12, spreadRadius: 13),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: Container(
                      width: 46,
                      height: 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: Colors.white38),
                      ),
                      child: const Icon(Icons.person_outline_rounded,
                          color: Colors.white, size: 25),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              height: 1.38,
                              color: Colors.white,
                            )),
                        Text('الحساب: $role',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.white)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(3, 12, 3, 5),
        child: Semantics(
          header: true,
          child: Text(title,
              style: TextStyle(
                color: context.colors.link,
                fontWeight: FontWeight.w900,
                fontSize: 13,
              )),
        ),
      );
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
        color: context.colors.card,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: context.colors.cardBorder),
        ),
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              children[i],
            ],
          ],
        ),
      );
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.status,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 49),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.pale,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 18, color: c.link),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                        color: c.text,
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w800,
                      )),
                  Text(subtitle,
                      style: TextStyle(
                          color: c.muted, fontSize: 11, height: 1.35)),
                  if (status case final value?)
                    Text(value,
                        style: TextStyle(
                            color: c.link,
                            fontSize: 10,
                            fontWeight: FontWeight.w800)),
                ],
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 5),
              const ExcludeSemantics(
                child: Icon(Icons.chevron_left_rounded,
                    textDirection: TextDirection.ltr, size: 19),
              ),
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return content;
    return Semantics(
      button: true,
      label: title,
      hint: [subtitle, if (status != null) status!].join('، '),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}
