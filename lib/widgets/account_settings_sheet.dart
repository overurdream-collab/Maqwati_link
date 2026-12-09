import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// One consistent settings surface for both customer and merchant roles.
/// Profile changes, package subscriptions and password updates must be
/// connected to a verified identity API before they are enabled.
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
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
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
      );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const pending = 'تتطلب هذه العملية اتصالاً آمنًا بحساب موثق';
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: .84,
        child: ListView(
          key: const Key('account_settings_sections'),
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
          children: [
            Text('الضبط',
                style: TextStyle(
                  color: c.petrol,
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                )),
            const SizedBox(height: 9),
            _heading('بيانات الحساب', c),
            ListTile(
              key: const Key('settings_profile_name'),
              leading: Icon(Icons.badge_outlined, color: c.petrol),
              title: const Text('الاسم'),
              subtitle: Text(accountName),
            ),
            ListTile(
              key: const Key('settings_profile_address'),
              leading: Icon(Icons.location_on_outlined, color: c.petrol),
              title: const Text('العنوان'),
              subtitle: Text(address?.trim().isNotEmpty == true
                  ? address!
                  : 'غير متاح في هذه المعاينة'),
            ),
            ListTile(
              key: const Key('settings_profile_phone'),
              leading: Icon(Icons.phone_android_outlined, color: c.petrol),
              title: const Text('رقم الجوال'),
              subtitle: Text(phone?.trim().isNotEmpty == true
                  ? phone!
                  : 'لا يُعرض دون جلسة موثقة'),
            ),
            if (onOpenCustomerCode != null)
              ListTile(
                key: const Key('settings_customer_contact_qr'),
                leading: Icon(Icons.qr_code_2_rounded, color: c.petrol),
                title: const Text('كود رقمي للتاجر'),
                subtitle: const Text('مشاركة رقم الجوال فقط؛ بدون اعتماد ارتباط أو مبلغ.'),
                onTap: () {
                  Navigator.of(context).pop();
                  onOpenCustomerCode!();
                },
              ),
            const Divider(),
            _heading('الحساب والاشتراك', c),
            ListTile(
              key: const Key('settings_change_password'),
              leading: Icon(Icons.password_rounded, color: c.petrol),
              title: const Text('تغيير كلمة المرور'),
              subtitle: const Text(pending),
              enabled: false,
            ),
            ListTile(
              key: const Key('settings_packages'),
              leading: Icon(Icons.workspace_premium_outlined, color: c.petrol),
              title: const Text('الباقات'),
              subtitle: Text(onOpenSubscriptions == null
                  ? 'تتطلب جلسة موثقة واتصالًا بالخادم'
                  : 'باقتي وطلباتي وإثبات الدفع'),
              enabled: onOpenSubscriptions != null,
              onTap: onOpenSubscriptions == null
                  ? null
                  : () {
                      Navigator.of(context).pop();
                      onOpenSubscriptions!();
                    },
            ),
            const Divider(),
            if (onOpenEngagement != null)
              ListTile(
                  leading: const Icon(Icons.forum_outlined),
                  title: const Text('شاركنا رأيك'),
                  subtitle: const Text('الاستبيانات والاقتراحات والشكاوى'),
                  onTap: () {
                    Navigator.pop(context);
                    onOpenEngagement!();
                  }),
            if (onOpenStaff != null)
              ListTile(
                  key: const Key('settings_staff'),
                  leading: const Icon(Icons.groups_outlined),
                  title: const Text('موظفو المتجر'),
                  subtitle: const Text('دعوات مستقلة وصلاحيات ونشاط'),
                  onTap: () {
                    Navigator.of(context).pop();
                    onOpenStaff!();
                  }),
            if (onOpenWorkspaces != null)
              ListTile(
                  key: const Key('settings_workspaces'),
                  leading: const Icon(Icons.workspaces_outline),
                  title: const Text('حسابات العمل'),
                  subtitle: const Text('دعواتي ومساحات المتاجر المصرح بها'),
                  onTap: () {
                    Navigator.of(context).pop();
                    onOpenWorkspaces!();
                  }),
            _heading('الثقة والمعلومات', c),
            ListTile(
              key: const Key('settings_privacy'),
              leading: Icon(Icons.shield_outlined, color: c.petrol),
              title: const Text('الخصوصية والأمان'),
              subtitle: const Text(
                  'لا تُعرض البيانات المالية إلا بصلاحيات وجلسة موثقة'),
            ),
            ListTile(
              key: const Key('settings_about'),
              leading: Icon(Icons.info_outline, color: c.petrol),
              title: const Text('حول التطبيق'),
              subtitle: Text('مقوتي لينك — $roleLabel'),
            ),
            if (onOpenFin08 != null)
              ListTile(
                key: const Key('settings_open_fin08'),
                leading: Icon(Icons.menu_book_outlined, color: c.petrol),
                title: const Text('سجل FIN08 الموثق'),
                subtitle: const Text('العملاء والعلاقات والمطالبات من الخادم'),
                onTap: () {
                  Navigator.of(context).pop();
                  onOpenFin08!();
                },
              ),
            if (onChangeTheme != null)
              ListTile(
                leading: Icon(Icons.palette_outlined, color: c.petrol),
                title: const Text('تغيير المظهر'),
                onTap: () {
                  Navigator.of(context).pop();
                  onChangeTheme!();
                },
              ),
            if (onLogout != null)
              ListTile(
                key: const Key('settings_logout'),
                leading: Icon(Icons.logout_rounded, color: c.danger),
                title: Text('تسجيل الخروج', style: TextStyle(color: c.danger)),
                onTap: () {
                  Navigator.of(context).pop();
                  onLogout!();
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _heading(String title, AppThemeColors c) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 13, 8, 4),
        child: Text(title,
            style: TextStyle(
              color: c.petrol,
              fontWeight: FontWeight.w900,
              fontSize: 13,
            )),
      );
}
