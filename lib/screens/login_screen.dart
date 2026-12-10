import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../features/auth/auth_input_validation.dart';
import '../services/fin25_otp_client.dart';
import '../services/maqwati_api_config.dart';
import '../theme/account_appearance.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../theme/premium_tokens.dart';
import '../widgets/auth/login_feature_highlights.dart';
import '../widgets/auth/premium_auth_brand_hero.dart';
import 'fin25_otp_screen.dart';
import 'registration_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.isDark,
    required this.onToggleTheme,
  });

  final bool isDark;
  final VoidCallback onToggleTheme;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _phone = TextEditingController();
  bool _previewPink = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppearanceScope.maybeOf(context)?.hasAccount == true) {
      // The public preview is deliberately not a remembered account setting.
      _previewPink = false;
    }
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  void _supportUnavailable() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'قناة خدمة العملاء لم تُربط بعد. سيظهر رقم التواصل المعتمد بعد تفعيله.',
        ),
      ),
    );
  }

  void _signInWithSms() {
    if (!_formKey.currentState!.validate()) return;
    final String phone;
    try {
      phone = Fin25OtpClient.normalizeYemeniPhone(_phone.text);
    } on Fin25OtpException catch (error) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
      return;
    }
    final origin = MaqwatiApiConfig.origin;
    if (origin == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'لم يُجهَّز عنوان خدمة تسجيل الدخول الآمن لهذا الإصدار.',
          ),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Fin25OtpScreen(
          phone: phone,
          baseUri: origin,
          identityBaseUri: origin,
          isDark: widget.isDark,
          onToggleTheme: widget.onToggleTheme,
          appearancePreviewPink: _previewPink,
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(BuildContext context) {
    final c = context.colors;
    final border = Color.alphaBlend(
      c.muted.withValues(alpha: widget.isDark ? .6 : .8),
      c.card,
    );
    OutlineInputBorder outline(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(30),
      borderSide: BorderSide(color: color),
    );
    return InputDecoration(
      filled: true,
      fillColor: c.card,
      enabledBorder: outline(border),
      border: outline(border),
      focusedBorder: outline(c.link),
      errorBorder: outline(c.danger),
      focusedErrorBorder: outline(c.danger),
      labelStyle: TextStyle(color: c.muted),
      floatingLabelStyle: TextStyle(color: c.link),
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: AppTheme.build(dark: widget.isDark, pink: _previewPink),
    child: Builder(builder: _buildLogin),
  );

  Widget _buildLogin(BuildContext context) {
    final c = context.colors;
    final compact = MediaQuery.sizeOf(context).height < 860;
    return Scaffold(
      backgroundColor: c.background,
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 7),
        child: Container(
          key: const Key('approved_glass_login_frame'),
          decoration: BoxDecoration(
            color: context.premium.surface,
            borderRadius: BorderRadius.circular(43),
            border: Border.all(color: context.premium.outline, width: 1.4),
            boxShadow: [
              BoxShadow(
                color: context.premium.shadow,
                blurRadius: 28,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(42),
            child: Container(
              decoration: BoxDecoration(gradient: context.premium.canvas),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: IgnorePointer(
                        child: SizedBox(
                          height: 90,
                          width: double.infinity,
                          child: CustomPaint(
                            painter: _ApprovedLoginWavesPainter(
                              context.premium,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SafeArea(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        compact ? 12 : 18,
                        compact ? 6 : 12,
                        compact ? 12 : 18,
                        compact ? 24 : 26,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final heroWidth =
                                      constraints.maxWidth +
                                      (compact ? 24 : 36);
                                  final heroHeight = (heroWidth * .69).clamp(
                                    210.0,
                                    270.0,
                                  );
                                  return SizedBox(
                                    height: heroHeight,
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        Positioned.fill(
                                          child: OverflowBox(
                                            minWidth: heroWidth,
                                            maxWidth: heroWidth,
                                            minHeight: heroHeight,
                                            maxHeight: heroHeight,
                                            child: PremiumAuthBrandHero(
                                              displayHeight: heroHeight,
                                              artFraction: .53,
                                              referenceStyle: true,
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          top: 20,
                                          left: 0,
                                          right: 0,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Container(
                                                decoration: BoxDecoration(
                                                  color:
                                                      context.premium.surface,
                                                  borderRadius:
                                                      BorderRadius.circular(27),
                                                  border: Border.all(
                                                    color:
                                                        context.premium.outline,
                                                  ),
                                                ),
                                                child: DropdownButtonHideUnderline(
                                                  child: DropdownButton<String>(
                                                    key: const Key(
                                                      'login_language',
                                                    ),
                                                    value: 'ar',
                                                    isDense: true,
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 12,
                                                          vertical: 12,
                                                        ),
                                                    iconSize: 18,
                                                    icon: Icon(
                                                      Icons
                                                          .keyboard_arrow_down_rounded,
                                                      color: context
                                                          .premium
                                                          .accent,
                                                    ),
                                                    style: TextStyle(
                                                      fontFamily: 'Cairo',
                                                      color:
                                                          context.premium.ink,
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                                    items: const [
                                                      DropdownMenuItem(
                                                        value: 'ar',
                                                        child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              Icons
                                                                  .language_rounded,
                                                              size: 19,
                                                            ),
                                                            SizedBox(width: 7),
                                                            Text('العربية'),
                                                          ],
                                                        ),
                                                      ),
                                                    ],
                                                    onChanged: (_) {},
                                                  ),
                                                ),
                                              ),
                                              const Spacer(),
                                              IconButton(
                                                key: const Key('login_palette'),
                                                tooltip: _previewPink
                                                    ? 'اختيار المظهر الأزرق'
                                                    : 'اختيار المظهر الوردي',
                                                onPressed: () => setState(
                                                  () => _previewPink =
                                                      !_previewPink,
                                                ),
                                                icon: Icon(
                                                  Icons.palette_outlined,
                                                  color: context.premium.accent,
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: widget.isDark
                                                    ? 'الوضع النهاري'
                                                    : 'الوضع الليلي',
                                                onPressed: widget.onToggleTheme,
                                                icon: Icon(
                                                  widget.isDark
                                                      ? Icons
                                                            .light_mode_outlined
                                                      : Icons
                                                            .dark_mode_outlined,
                                                  color: c.link,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                              SizedBox(height: compact ? 0 : 3),
                              Container(
                                padding: EdgeInsets.fromLTRB(
                                  compact ? 13 : 19,
                                  compact ? 12 : 18,
                                  compact ? 13 : 19,
                                  compact ? 10 : 19,
                                ),
                                decoration: BoxDecoration(
                                  color: context.premium.surface,
                                  borderRadius: BorderRadius.circular(38),
                                  border: Border.all(
                                    color: context.premium.outline,
                                    width: 1.5,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: context.premium.shadow,
                                      blurRadius: 26,
                                      offset: const Offset(0, 12),
                                    ),
                                  ],
                                ),
                                child: Form(
                                  key: _formKey,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                        'مرحبًا بك',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: context.premium.ink,
                                          fontSize: 26,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        'أدخل رقم جوالك للمتابعة بأمان',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: context.premium.muted,
                                          fontSize: 12,
                                        ),
                                      ),
                                      SizedBox(height: compact ? 9 : 13),
                                      Container(
                                        key: const Key(
                                          'bilateral_approval_message',
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 9,
                                          horizontal: 11,
                                        ),
                                        decoration: BoxDecoration(
                                          color: context.premium.selected,
                                          borderRadius: BorderRadius.circular(
                                            17,
                                          ),
                                          border: Border.all(
                                            color: context.premium.outline,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.verified_user_outlined,
                                              color: context.premium.accent,
                                              size: 20,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                'التاجر يسجّل، والعميل يعتمد',
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  color: context.premium.ink,
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      SizedBox(height: compact ? 10 : 16),
                                      TextFormField(
                                        key: const Key('login_phone'),
                                        controller: _phone,
                                        autovalidateMode:
                                            AutovalidateMode.onUserInteraction,
                                        inputFormatters: [
                                          FilteringTextInputFormatter
                                              .digitsOnly,
                                          LengthLimitingTextInputFormatter(9),
                                        ],
                                        keyboardType: TextInputType.phone,
                                        textDirection: TextDirection.ltr,
                                        textAlign: TextAlign.right,
                                        autofillHints: const [
                                          AutofillHints.telephoneNumber,
                                        ],
                                        decoration: _inputDecoration(context)
                                            .copyWith(
                                              labelText: 'رقم الجوال',
                                              hintText: '771234567',
                                              prefixIcon: const Icon(
                                                Icons.phone_android_rounded,
                                              ),
                                              suffixIcon: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                    ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  textDirection:
                                                      TextDirection.ltr,
                                                  children: [
                                                    Text(
                                                      '+967',
                                                      key: const Key(
                                                        'login_country_code',
                                                      ),
                                                      textDirection:
                                                          TextDirection.ltr,
                                                      style: TextStyle(
                                                        color:
                                                            context.premium.ink,
                                                        fontSize: 14,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Container(
                                                      width: 1,
                                                      height: 24,
                                                      color: context
                                                          .premium
                                                          .outline,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                        validator: AuthInputValidation.phone,
                                      ),
                                      SizedBox(height: compact ? 8 : 12),
                                      TextFormField(
                                        key: const Key('login_pin'),
                                        enabled: false,
                                        obscureText: true,
                                        decoration: _inputDecoration(context)
                                            .copyWith(
                                              labelText: 'رمز الدخول',
                                              hintText: '••••',
                                              prefixIcon: const Icon(
                                                Icons.lock_outline_rounded,
                                              ),
                                            ),
                                      ),
                                      Align(
                                        alignment:
                                            AlignmentDirectional.centerEnd,
                                        child: TextButton(
                                          key: const Key('login_forgot_pin'),
                                          onPressed: _signInWithSms,
                                          child: const Text(
                                            'نسيت رمز الدخول؟',
                                            style: TextStyle(fontSize: 12),
                                          ),
                                        ),
                                      ),
                                      Text(
                                        'الدخول واستعادة الوصول متاحان حاليًا برمز SMS فقط.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: context.premium.muted,
                                        ),
                                      ),
                                      SizedBox(height: compact ? 8 : 12),
                                      FilledButton.icon(
                                        key: const Key('login_with_otp'),
                                        onPressed: _signInWithSms,
                                        style: FilledButton.styleFrom(
                                          minimumSize: const Size.fromHeight(
                                            54,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              32,
                                            ),
                                          ),
                                        ),
                                        icon: const Icon(Icons.sms_outlined),
                                        label: const Text(
                                          'تسجيل الدخول',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                      SizedBox(height: compact ? 5 : 10),
                                      Wrap(
                                        alignment: WrapAlignment.center,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 4,
                                        children: [
                                          Text(
                                            'ليس لديك حساب؟',
                                            style: TextStyle(
                                              color: context.premium.muted,
                                              fontSize: 12,
                                            ),
                                          ),
                                          TextButton.icon(
                                            key: const Key('open_registration'),
                                            onPressed: () =>
                                                Navigator.of(context).push(
                                                  MaterialPageRoute<void>(
                                                    builder: (_) =>
                                                        RegistrationScreen(
                                                          isDark: widget.isDark,
                                                          onToggleTheme: widget
                                                              .onToggleTheme,
                                                        ),
                                                  ),
                                                ),
                                            iconAlignment: IconAlignment.end,
                                            icon: const Icon(
                                              Icons.chevron_left_rounded,
                                            ),
                                            label: const Text(
                                              'إنشاء حساب جديد',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              SizedBox(height: compact ? 5 : 16),
                              Center(
                                child: TextButton.icon(
                                  key: const Key('login_customer_support'),
                                  onPressed: _supportUnavailable,
                                  icon: Icon(
                                    Icons.headset_mic_outlined,
                                    color: context.premium.accent,
                                  ),
                                  label: Text(
                                    'خدمة العملاء',
                                    style: TextStyle(
                                      color: context.premium.accent,
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(height: compact ? 5 : 14),
                              const LoginFeatureHighlights(),
                              SizedBox(height: compact ? 9 : 20),
                              Center(
                                child: Text(
                                  'جميع الحقوق محفوظة لشركة GiC ©',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: context.premium.muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ApprovedLoginWavesPainter extends CustomPainter {
  const _ApprovedLoginWavesPainter(this.palette);

  final PremiumVisualPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final back = Path()
      ..moveTo(0, size.height * .27)
      ..cubicTo(
        size.width * .24,
        -size.height * .12,
        size.width * .38,
        size.height * 1.10,
        size.width * .67,
        size.height * .52,
      )
      ..cubicTo(
        size.width * .83,
        size.height * .11,
        size.width * .94,
        size.height * .14,
        size.width,
        size.height * .37,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    final front = Path()
      ..moveTo(0, size.height * .72)
      ..cubicTo(
        size.width * .23,
        size.height * .35,
        size.width * .36,
        size.height * 1.28,
        size.width * .56,
        size.height * .80,
      )
      ..cubicTo(
        size.width * .79,
        size.height * .21,
        size.width * .89,
        size.height * .61,
        size.width,
        size.height * .57,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      back,
      Paint()
        ..shader = LinearGradient(
          colors: [palette.selected, palette.accent.withValues(alpha: .45)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      front,
      Paint()
        ..shader = LinearGradient(
          colors: [palette.accent.withValues(alpha: .65), palette.selected],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant _ApprovedLoginWavesPainter oldDelegate) =>
      oldDelegate.palette != palette;
}
