import 'dart:convert';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';

import 'package:flutter/material.dart';
import '../widgets/maqwati_navigation.dart';
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../services/app_state.dart';
import '../services/fin08_api_client.dart';
import '../models/app_models.dart';
import '../models/storefront_models.dart';
import 'merchant_bookings_screen.dart';
import '../theme/app_colors.dart';
import '../theme/premium_tokens.dart';
import '../widgets/app_chrome.dart';
import '../widgets/merchant_space/merchant_space_models.dart';
import '../widgets/merchant_space/night_reminder_campaign.dart';
import '../widgets/merchant_space/booking_intake_policy.dart';
import '../widgets/merchant_space/space_service_tile.dart';
import '../widgets/quick_actions/approved_customer_picker_model.dart';
import '../widgets/merchant_space/reservation_daily_pdf.dart';
import '../widgets/merchant_space/worker_preparation_pdf.dart';

class MerchantSpaceTab extends StatefulWidget {
  const MerchantSpaceTab({
    super.key,
    required this.state,
    this.merchantId,
    this.active = true,
    this.onInlineBackChanged,
    this.verifiedNotificationOptInCustomerIds = const <String>{},
    this.verifiedFavoriteCustomerIds = const <String>{},
    this.verifiedReminderEvents,
    this.verifiedReminderCampaignId,
    this.verifiedReminderRecipientIds = const <String>{},
    this.bookingGateway,
  });

  final AppState state;
  final String? merchantId;
  final bool active;
  final ValueChanged<bool>? onInlineBackChanged;

  /// Authenticated operational booking transport. Null keeps the local-only
  /// preview behavior used by tests and the unauthenticated design shell.
  final BookingGateway? bookingGateway;

  /// Defaults to no permission until the preference service is connected.
  final Set<String> verifiedNotificationOptInCustomerIds;
  final Set<String> verifiedFavoriteCustomerIds;
  final List<ReminderEngagementEvent>? verifiedReminderEvents;
  final String? verifiedReminderCampaignId;
  final Set<String> verifiedReminderRecipientIds;

  @override
  State<MerchantSpaceTab> createState() => _MerchantSpaceTabState();
}

enum _SpaceService {
  studio('الاستوديو', Icons.video_collection_rounded),
  bookings('الحجوزات', Icons.calendar_month_rounded),
  notices('تنبيهات', Icons.campaign_rounded),
  ratings('التقييمات', Icons.star_rounded),
  statistics('الإحصاءات', Icons.bar_chart_rounded);

  const _SpaceService(this.title, this.icon);
  final String title;
  final IconData icon;
}

class _StudioDraft {
  const _StudioDraft(
      this.id, this.title, this.isVideo, this.image, this.createdAt,
      {this.mime = 'image/jpeg', this.dataBase64});
  final String id;
  final String title;
  final bool isVideo;
  final Uint8List? image;
  final DateTime createdAt;
  final String mime;
  final String? dataBase64;
}

class _MerchantSpaceTabState extends State<MerchantSpaceTab> {
  final _notifications = TextEditingController();
  final _picker = ImagePicker();
  final _draftBookings = <ReservationDraft>[];
  final _remoteBookings = <ReservationDraft>[];
  final _studioDrafts = <_StudioDraft>[];
  bool _bookingsLoading = false;
  String? _bookingsError;
  String? _verifiedBookingsDay;
  bool _settingsLoaded = false;
  DateTime _day = BookingIntakePolicy.firstBookingDay(clock.now());
  bool _isOpen = false;
  bool _exporting = false;
  bool _bookingsOpen = false;
  _SpaceService? _service;
  bool _storefrontLoaded = false;
  BookingIntakeSettings _bookingSettings = const BookingIntakeSettings();
  BookingNightReminderSettings _reminderSettings =
      const BookingNightReminderSettings();
  String _storeName = 'متجرك';
  String? _governorate;
  String _marketName = '';
  String _locationUrl = '';
  Uint8List? _banner;
  String? _bannerMime;
  bool _storefrontSaving = false;
  String? _storefrontError;
  List<StorefrontAd> _storefrontAds = const [];
  BroadcastAudience _audience = BroadcastAudience.all;
  String _noticeKind = 'عروض جديدة';

  static const _governorates = <String>[
    'أمانة العاصمة',
    'صنعاء',
    'عدن',
    'تعز',
    'إب',
    'ذمار',
    'الحديدة',
    'حجة',
    'عمران',
    'صعدة',
    'الجوف',
    'مأرب',
    'البيضاء',
    'الضالع',
    'لحج',
    'أبين',
    'شبوة',
    'حضرموت',
    'المهرة',
    'سقطرى',
    'ريمة',
    'المحويت',
  ];
  static const _templates = <String, String>{
    'عروض جديدة': 'وصلت عروض جديدة في متجرنا. تابعوا الجديد.',
    'وصول بضاعة': 'وصلت بضاعة جديدة إلى المتجر. نتشرف بزيارتكم.',
    'انخفاض الأسعار': 'انخفضت أسعار أصناف مختارة. تابعوا تحديثات المتجر.',
    'تذكير بالسداد': 'يرجى مراجعة المبالغ المستحقة في حسابكم.',
    'مراجعة المعلقات': 'لديكم عمليات تحتاج المراجعة والموافقة أو الرفض.',
    'تنبيه مخصص': '',
  };

  bool get _serverBookingsEnabled =>
      widget.bookingGateway != null &&
      (widget.merchantId?.trim().isNotEmpty ?? false);

  List<ReservationDraft> get _allBookings =>
      <ReservationDraft>[..._draftBookings, ..._remoteBookings];

  @override
  void initState() {
    super.initState();
    if (_serverBookingsEnabled) {
      _loadServerBookings(includeSettings: true);
      _loadStorefront();
    }
  }

  String _mimeForName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    return 'image/jpeg';
  }

  Future<void> _loadStorefront() async {
    final gateway = widget.bookingGateway;
    if (gateway == null || !_serverBookingsEnabled) return;
    try {
      final record = await gateway.merchantStorefront();
      if (!mounted) return;
      setState(() {
        if (record.storeName.isNotEmpty) _storeName = record.storeName;
        if (record.governorate.isNotEmpty) _governorate = record.governorate;
        _marketName = record.market;
        _locationUrl = record.locationUrl;
        _isOpen = record.isOpen;
        _banner =
            record.banner == null ? null : base64Decode(record.banner!.base64);
        _bannerMime = record.banner?.mime;
        _storefrontAds = record.ads;
        _studioDrafts
          ..clear()
          ..addAll(record.media.map((item) {
            final bytes = base64Decode(item.dataBase64);
            return _StudioDraft(
              item.id,
              item.caption.isEmpty
                  ? (item.isVideo ? 'فيديو' : 'صورة')
                  : item.caption,
              item.isVideo,
              item.isVideo ? null : bytes,
              DateTime.now(),
              mime: item.mime,
              dataBase64: item.dataBase64,
            );
          }));
        _storefrontLoaded = true;
        _storefrontError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _storefrontError = error is Fin08ApiError
            ? error.message
            : 'تعذر تحميل واجهة المتجر من الخادم.';
      });
    }
  }

  Future<void> _saveStorefront({bool notify = true, bool? open}) async {
    final gateway = widget.bookingGateway;
    if (_storefrontSaving) return;
    if (gateway == null || !_serverBookingsEnabled) {
      if (notify) {
        _message('واجهة المتجر محفوظة محلياً فقط؛ لم تُنشر للعملاء.');
      }
      return;
    }
    setState(() {
      _storefrontSaving = true;
      _storefrontError = null;
    });
    try {
      final draft = StorefrontDraft(
        storeName: _storeName == 'متجرك' ? '' : _storeName,
        governorate: _governorate ?? '',
        market: _marketName,
        locationUrl: _locationUrl,
        isOpen: open ?? _isOpen,
        banner: _banner == null
            ? null
            : StorefrontBanner(
                mime: _bannerMime ?? 'image/jpeg',
                base64: base64Encode(_banner!),
              ),
        ads: _storefrontAds,
        media: _studioDrafts
            .map((item) => StorefrontMedia(
                  id: item.id,
                  kind: item.isVideo ? 'video' : 'image',
                  mime: item.mime,
                  caption: item.title,
                  dataBase64: item.dataBase64 ??
                      (item.image == null ? '' : base64Encode(item.image!)),
                ))
            .where((item) => item.dataBase64.isNotEmpty)
            .toList(growable: false),
      );
      final record = await gateway.saveMerchantStorefront(draft);
      if (!mounted) return;
      setState(() {
        _storeName = record.storeName.isEmpty ? _storeName : record.storeName;
        _governorate =
            record.governorate.isEmpty ? _governorate : record.governorate;
        _marketName = record.market;
        _locationUrl = record.locationUrl;
        _isOpen = record.isOpen;
        _storefrontAds = record.ads;
        _storefrontSaving = false;
        _storefrontError = null;
      });
      if (notify) _message('تم نشر واجهة المتجر للعملاء.');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _storefrontSaving = false;
        _storefrontError = error is Fin08ApiError
            ? error.message
            : 'تعذر نشر واجهة المتجر. لم يتم تأكيد الحفظ.';
      });
      if (notify) _message(_storefrontError!);
    }
  }

  Future<void> _publishAd() async {
    final text = _notifications.text.trim();
    if (text.isEmpty) {
      _message('اكتب نص الإعلان أولاً.');
      return;
    }
    setState(() {
      _storefrontAds = [
        StorefrontAd(title: _noticeKind, body: text),
        ..._storefrontAds,
      ].take(20).toList(growable: false);
    });
    await _saveStorefront();
  }

  Future<void> _removeAd(int index) async {
    if (index < 0 || index >= _storefrontAds.length) return;
    setState(() {
      _storefrontAds = [..._storefrontAds]..removeAt(index);
    });
    await _saveStorefront();
  }

  @override
  void dispose() {
    _notifications.dispose();
    super.dispose();
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  String _bookingErrorText(Object error) => error is Fin08ApiError
      ? error.message
      : 'تعذر تحميل أو حفظ الحجوزات من الخادم. لم يتم تأكيد العملية.';

  ReservationStatus _reservationStatus(String value) => switch (value) {
        'awaiting_confirmation' => ReservationStatus.awaitingConfirmation,
        'confirmed' => ReservationStatus.confirmed,
        'preparing' => ReservationStatus.preparing,
        'ready' => ReservationStatus.ready,
        'collected' => ReservationStatus.collected,
        'cancelled' => ReservationStatus.cancelled,
        _ => ReservationStatus.awaitingConfirmation,
      };

  String _statusWire(ReservationStatus value) => switch (value) {
        ReservationStatus.awaitingConfirmation => 'awaiting_confirmation',
        ReservationStatus.confirmed => 'confirmed',
        ReservationStatus.preparing => 'preparing',
        ReservationStatus.ready => 'ready',
        ReservationStatus.collected => 'collected',
        ReservationStatus.cancelled => 'cancelled',
      };

  BookingSettlement _bookingSettlement(String value) => switch (value) {
        'paid' => BookingSettlement.paid,
        'unpaid' => BookingSettlement.unpaid,
        _ => BookingSettlement.unknown,
      };

  String _settlementWire(BookingSettlement value) => switch (value) {
        BookingSettlement.paid => 'paid',
        BookingSettlement.unpaid => 'unpaid',
        BookingSettlement.unknown => 'unknown',
      };

  ReservationDraft _draftFromServer(BookingRecord booking) {
    final day = booking.bookingDay;
    return ReservationDraft(
      id: booking.id,
      customerName: booking.customerName,
      phone: booking.customerPhone,
      item: booking.item,
      bundles: booking.bundles,
      day: DateTime(day.year, day.month, day.day),
      pickupTime: booking.pickupTime,
      createdAt: booking.createdAt,
      note: booking.note ?? '',
      status: _reservationStatus(booking.status),
      customerId: booking.customerId,
      merchantId: booking.merchantId,
      unitPrice: booking.unitPrice,
      currency: booking.currency,
      settlement: _bookingSettlement(booking.settlement),
      createdByRole: booking.createdByRole,
      debtStatus: booking.debtStatus,
    );
  }

  Future<void> _loadServerBookings({bool includeSettings = false}) async {
    final gateway = widget.bookingGateway;
    if (gateway == null || !_serverBookingsEnabled || _bookingsLoading) return;
    final requestedDay = _apiDay(_day);
    setState(() {
      _bookingsLoading = true;
      _bookingsError = null;
    });
    try {
      BookingSettingsRecord? settings;
      if (includeSettings && !_settingsLoaded) {
        settings = await gateway.merchantBookingSettings();
      }
      final loaded = <BookingRecord>[];
      String? cursor;
      var pages = 0;
      do {
        final page = await gateway.merchantBookings(
          day: requestedDay,
          cursor: cursor,
          limit: 100,
        );
        loaded.addAll(page.items);
        cursor = page.nextCursor;
        pages++;
      } while (cursor != null && pages < 10);
      if (!mounted || requestedDay != _apiDay(_day)) return;
      if (cursor != null) throw StateError('Incomplete booking list');
      setState(() {
        _verifiedBookingsDay = requestedDay;
        _remoteBookings
          ..clear()
          ..addAll(loaded.map(_draftFromServer));
        if (settings != null) {
          _settingsLoaded = true;
          _bookingSettings = BookingIntakeSettings(
            enabled: settings.enabled,
            allDay: settings.allDay,
            opensAtMinute: settings.opensAtMinute,
            closesAtMinute: settings.closesAtMinute,
          );
        }
      });
    } catch (error) {
      if (mounted && requestedDay == _apiDay(_day)) {
        setState(() => _bookingsError = _bookingErrorText(error));
      }
    } finally {
      if (mounted) {
        setState(() => _bookingsLoading = false);
        if (requestedDay != _apiDay(_day)) {
          _loadServerBookings(includeSettings: includeSettings);
        }
      }
    }
  }

  Future<void> _saveIntakeSettings(BookingIntakeSettings next) async {
    final previous = _bookingSettings;
    setState(() => _bookingSettings = next);
    final gateway = widget.bookingGateway;
    if (gateway == null || !_serverBookingsEnabled) return;
    try {
      final saved = await gateway.updateMerchantBookingSettings(
        enabled: next.enabled,
        allDay: next.allDay,
        opensAtMinute: next.opensAtMinute,
        closesAtMinute: next.closesAtMinute,
      );
      if (!mounted) return;
      setState(() {
        _settingsLoaded = true;
        _bookingSettings = BookingIntakeSettings(
          enabled: saved.enabled,
          allDay: saved.allDay,
          opensAtMinute: saved.opensAtMinute,
          closesAtMinute: saved.closesAtMinute,
        );
      });
    } catch (error) {
      if (mounted) {
        setState(() => _bookingSettings = previous);
        _message(_bookingErrorText(error));
      }
    }
  }

  Future<void> _modifyBookings(MerchantBookingAction action,
      List<String> ids, Map<String,String> unitPrices) async {
    final gateway = widget.bookingGateway;
    if (gateway is! BookingFulfillmentGateway || !_serverBookingsEnabled) {
      throw StateError('Booking actions require the financial server');
    }
    try {
      final rows = await (gateway as BookingFulfillmentGateway)
          .modifyBookings(action, ids, unitPrices: unitPrices);
      if (!mounted) return;
      setState(() {
        final replacements = {for (final row in rows) row.id: row};
        for (var i = 0; i < _remoteBookings.length; i++) {
          final updated = replacements[_remoteBookings[i].id];
          if (updated != null) _remoteBookings[i] = _draftFromServer(updated);
        }
      });
    } finally {
      if (mounted) await _loadServerBookings();
    }
  }

  Future<void> _updateBookingStatus(String id, ReservationStatus status) async {
    final index = _remoteBookings.indexWhere((booking) => booking.id == id);
    final gateway = widget.bookingGateway;
    if (index < 0 || gateway == null) {
      setState(() {
        final at = _draftBookings.indexWhere((b) => b.id == id);
        if (at >= 0) _draftBookings[at] = _draftBookings[at].withStatus(status);
      });
      return;
    }
    try {
      final updated =
          await gateway.updateMerchantBookingStatus(id, _statusWire(status));
      if (!mounted) return;
      final at = _remoteBookings.indexWhere((b) => b.id == id);
      if (at >= 0) setState(() => _remoteBookings[at] = _draftFromServer(updated));
    } catch (error) {
      if (!mounted) return;
      _message(_bookingErrorText(error));
    }
  }

  Future<void> _chooseBanner() async {
    try {
      final image = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        imageQuality: 85,
      );
      if (image == null) return;
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 3000000) {
        _message('حجم البانر كبير جداً. الحد الأقصى 3 ميجابايت.');
        return;
      }
      final mime = image.mimeType ?? _mimeForName(image.name);
      if (!const {'image/jpeg', 'image/png', 'image/webp'}.contains(mime)) {
        _message('صيغة البانر غير مدعومة. اختر JPG أو PNG أو WebP.');
        return;
      }
      setState(() {
        _banner = bytes;
        _bannerMime = mime;
      });
      await _saveStorefront();
    } catch (_) {
      if (mounted) _message('تعذر اختيار صورة البانر.');
    }
  }

  Future<void> _chooseMedia(bool video) async {
    try {
      final picked = video
          ? await _picker.pickVideo(source: ImageSource.gallery)
          : await _picker.pickImage(
              source: ImageSource.gallery,
              maxWidth: 1100,
              imageQuality: 80,
            );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 8000000) {
        _message('حجم الملف كبير جداً. الحد الأقصى 8 ميجابايت.');
        return;
      }
      final mime = picked.mimeType ?? _mimeForName(picked.name);
      final allowed = video
          ? const {'video/mp4', 'video/webm', 'video/quicktime'}
          : const {'image/jpeg', 'image/png', 'image/webp'};
      if (!allowed.contains(mime)) {
        _message('صيغة الملف غير مدعومة. اختر MP4/WebM/MOV للفيديو '
            'أو JPG/PNG/WebP للصور.');
        return;
      }
      setState(() {
        _studioDrafts.insert(
            0,
            _StudioDraft(
              'media-${DateTime.now().microsecondsSinceEpoch}',
              picked.name,
              video,
              video ? null : bytes,
              DateTime.now(),
              mime: mime,
              dataBase64: base64Encode(bytes),
            ));
      });
      await _saveStorefront();
    } catch (_) {
      if (mounted) _message('تعذر الوصول للوسائط. تحقق من أذونات المعرض.');
    }
  }

  Future<void> _removeMedia(int index) async {
    if (index < 0 || index >= _studioDrafts.length) return;
    setState(() {
      _studioDrafts.removeAt(index);
    });
    await _saveStorefront();
  }

  Future<void> _editProfile() async {
    final form = GlobalKey<FormState>();
    final name =
        TextEditingController(text: _storeName == 'متجرك' ? '' : _storeName);
    final market = TextEditingController(text: _marketName);
    final location = TextEditingController(text: _locationUrl);
    var governorate = _governorate;
    final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.colors.card,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, refresh) {
          final c = sheet.colors;
          return Padding(
            padding: EdgeInsets.fromLTRB(
                18, 9, 18, MediaQuery.viewInsetsOf(sheet).bottom + 20),
            child: SafeArea(
              child: SingleChildScrollView(
                child: Form(
                  key: form,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('إعدادات واجهة المتجر',
                          style: TextStyle(
                            color: c.petrol,
                            fontWeight: FontWeight.w900,
                            fontSize: 18,
                          )),
                      const SizedBox(height: 5),
                      Text(
                          _serverBookingsEnabled
                              ? 'يظهر العنوان للعملاء بعد حفظه على الخادم.'
                              : 'تُحفظ التغييرات هنا كمعاينة فقط حتى ربط خادم المتجر.',
                          style: TextStyle(color: c.muted, fontSize: 11)),
                      const SizedBox(height: 17),
                      TextFormField(
                        key: const Key('store_profile_name'),
                        controller: name,
                        maxLength: 70,
                        decoration: const InputDecoration(
                            labelText: 'اسم المتجر',
                            prefixIcon: Icon(Icons.storefront_outlined)),
                        validator: (v) => (v ?? '').trim().length < 2
                            ? 'أدخل اسم المتجر'
                            : null,
                      ),
                      const SizedBox(height: 7),
                      DropdownButtonFormField<String>(
                        key: const Key('store_profile_governorate'),
                        value: governorate,
                        isExpanded: true,
                        hint: const Text('اختر المحافظة'),
                        decoration: const InputDecoration(
                            labelText: 'المحافظة',
                            prefixIcon: Icon(Icons.place_outlined)),
                        items: [
                          for (final item in _governorates)
                            DropdownMenuItem(value: item, child: Text(item)),
                        ],
                        onChanged: (v) => refresh(() => governorate = v),
                        validator: (v) => v == null ? 'المحافظة مطلوبة' : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const Key('store_profile_market'),
                        controller: market,
                        maxLength: 90,
                        decoration: const InputDecoration(
                            labelText: 'اسم السوق / الشارع',
                            prefixIcon:
                                Icon(Icons.store_mall_directory_outlined)),
                        validator: (v) =>
                            (v ?? '').trim().isEmpty ? 'أدخل اسم السوق' : null,
                      ),
                      const SizedBox(height: 7),
                      TextFormField(
                        key: const Key('store_profile_location'),
                        controller: location,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                            labelText: 'رابط الموقع من الخرائط (اختياري)',
                            hintText: 'https://maps.app.goo.gl/...',
                            prefixIcon: Icon(Icons.map_outlined)),
                        validator: (v) {
                          if ((v ?? '').trim().isEmpty) return null;
                          final uri = Uri.tryParse(v!.trim());
                          return uri != null &&
                                  uri.scheme == 'https' &&
                                  (uri.host == 'maps.app.goo.gl' ||
                                      uri.host == 'maps.google.com' ||
                                      uri.host == 'www.google.com' ||
                                      uri.host == 'www.openstreetmap.org')
                              ? null
                              : 'أدخل رابط خرائط HTTPS معروفاً';
                        },
                      ),
                      const SizedBox(height: 13),
                      FilledButton.icon(
                        key: const Key('save_store_profile'),
                        onPressed: () {
                          if (form.currentState?.validate() != true) return;
                          Navigator.of(sheet).pop(true);
                        },
                        icon: const Icon(Icons.check_rounded),
                        label: Text(_serverBookingsEnabled ? 'حفظ البيانات' : 'حفظ المعاينة'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    if (updated == true) {
      setState(() {
        _storeName = name.text.trim();
        _governorate = governorate;
        _marketName = market.text.trim();
        _locationUrl = location.text.trim();
      });
      await _saveStorefront();
    }
    // The modal route remains mounted during its reverse animation.
    // Keep input controllers alive until the sheet is fully removed.
    await Future<void>.delayed(const Duration(milliseconds: 450));
    name.dispose();
    market.dispose();
    location.dispose();
  }

  Future<void> _pickDay() async {
    final day = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2025),
      lastDate: DateTime(2100),
      helpText: 'تاريخ كشف الحجوزات',
    );
    if (mounted && day != null) {
      setState(() => _day = day);
      if (_serverBookingsEnabled) _loadServerBookings();
    }
  }

  Future<void> _addBooking() async {
    DateTime targetDay() => BookingIntakePolicy.selectableBookingDay(_day, clock.now());
    final form = GlobalKey<FormState>();
    final name = TextEditingController();
    final phone = TextEditingController();
    final item = TextEditingController();
    final bundles = TextEditingController(text: '1');
    final time = TextEditingController(text: '11:00');
    final note = TextEditingController();
    final unitPrice = TextEditingController();
    String? linkedCustomerId;
    var bookingCurrency = CurrencyCode.yer;
    var settlement = BookingSettlement.unknown;
    final eligibleCustomers = ApprovedCustomerPickerModel.available(
      customers: widget.state.customers.value,
      relationships: widget.state.relationships.value,
      merchantId: widget.merchantId,
    );
    if (eligibleCustomers.isEmpty) {
      _message('لا يمكن تسجيل حجز بلا عميل مرتبط بالتاجر بموافقة الطرفين.');
      name.dispose();
      phone.dispose();
      item.dispose();
      bundles.dispose();
      time.dispose();
      note.dispose();
      unitPrice.dispose();
      return;
    }
    if (!BookingIntakePolicy.isWindowOpen(_bookingSettings, DateTime.now())) {
      _message('باب الحجوزات مغلق أو الوقت خارج ساعات الحجز المحددة.');
      name.dispose();
      phone.dispose();
      item.dispose();
      bundles.dispose();
      time.dispose();
      note.dispose();
      unitPrice.dispose();
      return;
    }
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.colors.card,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(builder: (sheet, refresh) {
        final c = sheet.colors;
        return Padding(
          padding: EdgeInsets.fromLTRB(
              18, 8, 18, MediaQuery.viewInsetsOf(sheet).bottom + 20),
          child: SafeArea(
            child: SingleChildScrollView(
              child: Form(
                key: form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('إضافة حجز سريع',
                        style: TextStyle(
                            fontSize: 19,
                            color: c.petrol,
                            fontWeight: FontWeight.w900)),
                    const SizedBox(height: 5),
                    Text(
                        'تاريخ الاستلام: ${_formatDay(targetDay())}. '
                        'من ٣ عصرًا بتوقيت صنعاء يبدأ حجز اليوم التالي. لا ينشئ الحجز دينًا.',
                        style: TextStyle(color: c.muted, fontSize: 11)),
                    const SizedBox(height: 13),
                    DropdownButtonFormField<String>(
                      key: const Key('booking_linked_customer'),
                      value: linkedCustomerId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'اختر العميل المعتمد (إلزامي)',
                        prefixIcon: Icon(Icons.verified_user_outlined),
                      ),
                      items: [
                        for (final option in eligibleCustomers)
                          DropdownMenuItem(
                            value: option.customer.id,
                            child: Text(option.customer.name,
                                overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      validator: (value) =>
                          value == null ? 'اختيار عميل مرتبط مطلوب' : null,
                      onChanged: (value) {
                        refresh(() => linkedCustomerId = value);
                        if (value != null) {
                          final chosen = eligibleCustomers
                              .firstWhere(
                                (x) => x.customer.id == value,
                              )
                              .customer;
                          name.text = chosen.name;
                          phone.text = chosen.phone;
                        }
                      },
                    ),
                    const SizedBox(height: 11),
                    TextFormField(
                      key: const Key('booking_phone'),
                      controller: phone,
                      readOnly: true,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                          labelText: 'رقم الجوال من الحساب المعتمد',
                          prefixIcon: Icon(Icons.phone_outlined)),
                    ),
                    const SizedBox(height: 11),
                    TextFormField(
                      key: const Key('booking_item'),
                      controller: item,
                      decoration: const InputDecoration(
                          labelText: 'الصنف / نوع القات',
                          prefixIcon: Icon(Icons.eco_outlined)),
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? 'أدخل الصنف' : null,
                    ),
                    const SizedBox(height: 11),
                    Row(children: [
                      Expanded(
                        child: TextFormField(
                          key: const Key('booking_bundles'),
                          controller: bundles,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          decoration:
                              const InputDecoration(labelText: 'عدد الربطات'),
                          validator: (v) {
                            final n = int.tryParse(v ?? '');
                            return n == null || n <= 0 || n > 10000
                                ? 'أدخل عدداً بين 1 و10000'
                                : null;
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          key: const Key('booking_pickup'),
                          controller: time,
                          keyboardType: TextInputType.datetime,
                          decoration: const InputDecoration(
                            labelText: 'وقت الاستلام',
                            hintText: '11:00',
                          ),
                          validator: (v) => RegExp(
                            r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$',
                          ).hasMatch(v ?? '')
                              ? null
                              : 'مثال: 11:00',
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    Row(children: [
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          key: const Key('booking_unit_price'),
                          controller: unitPrice,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'قيمة الربطة المقترحة (اختياري)',
                          ),
                          validator: (v) {
                            if ((v ?? '').trim().isEmpty) return null;
                            final input = v!.trim();
                            if (!RegExp(r'^[0-9]+([.][0-9]{1,2})?$')
                                .hasMatch(input)) {
                              return 'سعر موجب حتى منزلتين';
                            }
                            final amount = Decimal.tryParse(input);
                            if (amount == null || amount <= Decimal.zero) {
                              return 'سعر موجب حتى منزلتين';
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: DropdownButtonFormField<CurrencyCode>(
                          key: const Key('booking_currency'),
                          value: bookingCurrency,
                          isExpanded: true,
                          decoration:
                              const InputDecoration(labelText: 'العملة'),
                          items: [
                            for (final curr in CurrencyCode.values)
                              DropdownMenuItem(
                                value: curr,
                                child: Text(curr.name.toUpperCase()),
                              ),
                          ],
                          onChanged: (value) => refresh(() {
                            if (value != null) bookingCurrency = value;
                          }),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<BookingSettlement>(
                      key: const Key('booking_settlement'),
                      value: settlement,
                      decoration: const InputDecoration(
                          labelText: 'حالة التسوية قبل إنشاء دين'),
                      items: const [
                        DropdownMenuItem(
                          value: BookingSettlement.unknown,
                          child: Text('غير محدد بعد'),
                        ),
                        DropdownMenuItem(
                          value: BookingSettlement.paid,
                          child: Text('مسدد خارج التطبيق'),
                        ),
                        DropdownMenuItem(
                          value: BookingSettlement.unpaid,
                          child: Text('لم يسدد'),
                        ),
                      ],
                      onChanged: (value) => refresh(() {
                        if (value != null) settlement = value;
                      }),
                    ),
                    const SizedBox(height: 11),
                    TextFormField(
                      controller: note,
                      maxLength: 250,
                      decoration: const InputDecoration(
                          labelText: 'ملاحظات التجهيز (اختياري)',
                          prefixIcon: Icon(Icons.sticky_note_2_outlined)),
                    ),
                    FilledButton.icon(
                      key: const Key('booking_save_draft'),
                      onPressed: () {
                        if (form.currentState?.validate() != true) return;
                        final decision = BookingIntakePolicy.check(
                          settings: _bookingSettings,
                          merchantId: widget.merchantId,
                          customerId: linkedCustomerId,
                          customers: widget.state.customers.value,
                          relationships: widget.state.relationships.value,
                          now: clock.now(),
                          bookingDay: targetDay(),
                        );
                        if (!decision.allowed) {
                          ScaffoldMessenger.of(sheet).showSnackBar(
                              SnackBar(content: Text(decision.reason)));
                          return;
                        }
                        Navigator.of(sheet).pop(true);
                      },
                      icon: const Icon(Icons.playlist_add_check_rounded),
                      label: Text(_serverBookingsEnabled ? 'إرسال الحجز' : 'حفظ مسودة الحجز'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }),
    );
    if (!mounted) return;
    final gateway = widget.bookingGateway;
    if (added == true &&
        _serverBookingsEnabled &&
        gateway != null &&
        linkedCustomerId != null) {
      try {
        final created = await gateway.createMerchantBooking(
          customerId: linkedCustomerId!,
          item: item.text.trim(),
          bundles: int.parse(bundles.text),
          bookingDay: _apiDay(targetDay()),
          pickupTime: time.text.trim(),
          idempotencyKey: 'booking-${DateTime.now().microsecondsSinceEpoch}',
          note: note.text.trim(),
          unitPrice: unitPrice.text.trim(),
          currency: bookingCurrency,
          settlement: _settlementWire(settlement),
        );
        if (!mounted) return;
        final record = _draftFromServer(created);
        final dayChanged = _apiDay(record.day) != _apiDay(_day);
        setState(() {
          _day = record.day;
          if (dayChanged) _remoteBookings.clear();
          _remoteBookings.removeWhere((b) => b.id == created.id);
          _remoteBookings.add(record);
          _bookingsError = null;
        });
        _message('تم إرسال الحجز ليوم ${_formatDay(record.day)}.');
        await _loadServerBookings();
      } catch (error) {
        if (mounted) _message(_bookingErrorText(error));
      }
    } else if (added == true) {
      final decision = BookingIntakePolicy.check(
        settings: _bookingSettings,
        merchantId: widget.merchantId,
        customerId: linkedCustomerId,
        customers: widget.state.customers.value,
        relationships: widget.state.relationships.value,
        now: clock.now(),
        bookingDay: targetDay(),
      );
      if (!decision.allowed) {
        _message(decision.reason);
      } else {
        final day = targetDay();
        setState(() {
          _day = day;
          _draftBookings.add(ReservationDraft(
            id: 'local-${DateTime.now().microsecondsSinceEpoch}',
            customerName: name.text.trim(),
            phone: phone.text.trim(),
            item: item.text.trim(),
            bundles: int.parse(bundles.text),
            day: day,
            pickupTime: time.text.trim(),
            createdAt: DateTime.now(),
            note: note.text.trim(),
            customerId: linkedCustomerId,
            merchantId: widget.merchantId,
            unitPrice: unitPrice.text.trim().isEmpty
                ? null
                : Decimal.parse(unitPrice.text.trim()),
            currency: bookingCurrency,
            settlement: settlement,
          ));
        });
        _message('أضيف الحجز إلى قائمة هذا الجهاز مؤقتاً. '
            'لم يُرسل إلى العميل أو الخادم.');
      }
    }
    // A popped bottom sheet still animates out; disposing immediately
    // breaks TextFormField listeners during that transition.
    await Future<void>.delayed(const Duration(milliseconds: 450));
    name.dispose();
    phone.dispose();
    item.dispose();
    bundles.dispose();
    time.dispose();
    note.dispose();
    unitPrice.dispose();
  }

  bool get _bookingReportsAvailable => !_serverBookingsEnabled ||
      (!_bookingsLoading && _bookingsError == null &&
          _verifiedBookingsDay == _apiDay(_day));

  Future<void> _shareBookingPreparation(ReservationDailySummary summary) async {
    if (_exporting || !_bookingReportsAvailable) return;
    final day = _day;
    final storeName = _storeName;
    setState(() => _exporting = true);
    try {
      final pdf = await WorkerPreparationPdf.generate(
        day: day,
        storeName: storeName,
        summary: summary,
      );
      if (!mounted) return;
      final opened = await WorkerPreparationPdf.share(pdf, day);
      if (!opened && mounted) _message('لم تُفتح مشاركة كشف التجهيز.');
    } catch (_) {
      if (mounted) _message('تعذرت المشاركة. احفظ كشف التجهيز من شاشة الإدارة وحاول من تطبيق آخر.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _exportBookings(ReservationDailySummary summary) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      if (!_bookingReportsAvailable) {
        _message('حدّث حجوزات اليوم من الخادم قبل حفظ الكشف.');
        return;
      }
      final day = _day;
      final pdf = await ReservationDailyPdf.generate(
        day: day,
        storeName: _storeName,
        governorate: _governorate,
        marketName: _marketName,
        summary: summary,
      );
      if (!mounted) return;
      final saved = await ReservationDailyPdf.saveFile(pdf, day: day);
      if (!saved && mounted) _message('لم يُحفظ كشف التجهيز.');
    } catch (_) {
      if (mounted) _message('تعذر إعداد كشف التجهيز PDF.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _previewNotification(int recipients) {
    final msg = _notifications.text.trim();
    if (msg.isEmpty) {
      _message('اكتب رسالة التنبيه أولاً.');
      return;
    }
    final c = context.colors;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: c.card,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(19),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('مراجعة التنبيه',
                  style: TextStyle(
                      color: c.petrol,
                      fontSize: 18,
                      fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              Text('الفئة: ${_audience.label} • $recipients عميل',
                  style: TextStyle(color: c.muted)),
              const SizedBox(height: 7),
              Text(msg, style: TextStyle(color: c.text, height: 1.6)),
              const SizedBox(height: 12),
              Text(
                  'لا يوجد إرسال فعلي في هذه النسخة. يتطلب تفعيل '
                  'الخادم، أذونات العملاء، وحدود الإرسال.',
                  style: TextStyle(color: c.pendingText, fontSize: 11)),
              const SizedBox(height: 12),
              OutlinedButton(
                  onPressed: () => Navigator.of(sheet).pop(),
                  child: const Text('إغلاق المراجعة')),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatDay(DateTime value) =>
      '${value.year}/${value.month.toString().padLeft(2, '0')}/'
      '${value.day.toString().padLeft(2, '0')}';

  static String _apiDay(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  void _returnToGrid() {
    setState(() {
      _service = null;
      _bookingsOpen = false;
    });
    widget.onInlineBackChanged?.call(false);
  }

  void _openService(_SpaceService service) {
    setState(() => _service = service);
    widget.onInlineBackChanged?.call(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final summary = ReservationsQuery.forDay(_allBookings, _day);
    return PopScope(
      canPop: !widget.active || _service == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !widget.active || _service == null) return;
        if (_bookingsOpen) {
          setState(() => _bookingsOpen = false);
        } else {
          _returnToGrid();
        }
      },
      child: _bookingsOpen
          ? _bookingManager()
          : _service == null
              ? _serviceGrid(c, summary)
              : _servicePage(c, _service!, summary),
    );
  }

  void _openBookingManager() {
    setState(() => _bookingsOpen = true);
    if (_serverBookingsEnabled) _loadServerBookings(includeSettings: true);
  }

  Widget _bookingManager() {
    return MerchantBookingsScreen(
        bookings: _allBookings,
        reportsAvailable: _bookingReportsAvailable,
        day: _day,
        onDayChanged: (day) {
          setState(() => _day = day);
          if (_serverBookingsEnabled) _loadServerBookings();
        },
        onAddBooking: _addBooking,
        onUpdateBooking: _updateBookingStatus,
        onModifyBookings: widget.bookingGateway is BookingFulfillmentGateway &&
                _bookingReportsAvailable ? _modifyBookings : null,
        onRefreshBookings: _serverBookingsEnabled ? _loadServerBookings : null,
        onBack: () => setState(() => _bookingsOpen = false),
        state: widget.state,
        merchantId: widget.merchantId,
        storeName: _storeName,
        intakeSettings: _bookingSettings,
        onIntakeSettingsChanged: _saveIntakeSettings,
        reminderSettings: _reminderSettings,
        onReminderSettingsChanged: (next) =>
            setState(() => _reminderSettings = next),
        verifiedNotificationOptInCustomerIds:
            widget.verifiedNotificationOptInCustomerIds,
        verifiedFavoriteCustomerIds: widget.verifiedFavoriteCustomerIds,
        verifiedReminderEvents: widget.verifiedReminderEvents,
        verifiedReminderCampaignId: widget.verifiedReminderCampaignId,
        verifiedReminderRecipientIds: widget.verifiedReminderRecipientIds,
    );
  }

  Widget _serviceGrid(AppThemeColors c, ReservationDailySummary summary) {
    final needsConfirmation = _serverBookingsEnabled && _bookingReportsAvailable
        ? summary.orders.where((r) => r.status == ReservationStatus.awaitingConfirmation).length
        : 0;
    const mainServices = [
      _SpaceService.studio, _SpaceService.bookings,
      _SpaceService.notices, _SpaceService.ratings,
    ];
    return ListView(
      key: const PageStorageKey('merchant_space_scroll'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
      children: [
        const MaqwatiSectionHeading(
          title: 'مساحتي',
          icon: Icons.storefront_outlined,
        ),
        const SizedBox(height: 12),
        _hero(c),
        ..._storefrontFeedback(c),
        const SizedBox(height: 16),
        const AppSectionTitle(title: 'خدمات المتجر'),
        const SizedBox(height: 8),
        for (var i = 0; i < mainServices.length; i += 2) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var j = i; j < i + 2; j++) ...[
              if (j > i) const SizedBox(width: 8),
              Expanded(child: _serviceTile(mainServices[j], needsConfirmation)),
            ],
          ]),
          const SizedBox(height: 8),
        ],
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('space_service_statistics'),
            onPressed: () => _openService(_SpaceService.statistics),
            icon: const Icon(Icons.bar_chart_rounded),
            label: const Text('الإحصاءات'),
          ),
        ),
      ],
    );
  }

  Widget _serviceTile(_SpaceService service, int needsConfirmation) => SpaceServiceTile(
        key: ValueKey('space_service_${service.name}'),
        title: service.title,
        icon: service.icon,
        count: service == _SpaceService.bookings ? needsConfirmation : 0,
        onTap: () => _openService(service),
      );

  Widget _servicePage(AppThemeColors c, _SpaceService service, ReservationDailySummary summary) {
    return ListView(
      key: PageStorageKey('merchant_space_${service.name}'),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
      children: [
        Row(children: [
          MaqwatiBackButton(
            key: const Key('space_back_to_grid'),
            onPressed: _returnToGrid,
            tooltip: 'العودة إلى مساحتي',
            color: c.petrol,
          ),
          Expanded(child: MaqwatiSectionHeading(
            title: service.title, icon: service.icon,
          )),
        ]),
        const SizedBox(height: 8),
        if ({_SpaceService.studio, _SpaceService.notices}.contains(service))
          ..._storefrontFeedback(c),
        ...switch (service) {
          _SpaceService.bookings => [_dailyBookings(c, summary)],
          _SpaceService.studio => [_studio(c)],
          _SpaceService.notices => [
            AnimatedBuilder(
              animation: Listenable.merge([
                widget.state.customers, widget.state.relationships, widget.state.movements,
              ]),
              builder: (context, _) => _broadcast(c),
            ),
          ],
          _SpaceService.ratings => [_ratings(c)],
          _SpaceService.statistics => [
            _bookingStatistics(c, summary), const SizedBox(height: 12), _engagement(c),
          ],
        },
      ],
    );
  }

  List<Widget> _storefrontFeedback(AppThemeColors c) => [
        if (_storefrontSaving) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(minHeight: 2),
        ],
        if (_storefrontError != null) ...[
          const SizedBox(height: 8),
          AppSurface(
            padding: const EdgeInsets.all(10),
            child: Row(children: [
              Icon(Icons.cloud_off_outlined, color: c.danger, size: 18),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(_storefrontError!,
                      style: TextStyle(color: c.danger, fontSize: 10))),
              TextButton(
                  key: const Key('merchant_storefront_retry'),
                  onPressed: _loadStorefront,
                  child: const Text('إعادة')),
            ]),
          ),
        ],
      ];

  Widget _bookingStatistics(AppThemeColors c, ReservationDailySummary summary) =>
      AppSurface(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppSectionTitle(title: 'إحصاءات الحجوزات'),
          const SizedBox(height: 8),
          if (!_serverBookingsEnabled || !_bookingReportsAvailable)
            const Text('حمّل الحجوزات من الخادم لعرض الأرقام الموثقة.')
          else ...[
            Text('تاريخ الحجوزات: ${_formatDay(_day)}'),
            Text('بانتظار التأكيد: ${summary.orders.where((r) => r.status == ReservationStatus.awaitingConfirmation).length}'),
            Text('قيد التجهيز: ${summary.orders.where((r) => r.status == ReservationStatus.preparing).length}'),
            Text('جاهز للاستلام: ${summary.readyCount}'),
            Text('تم الاستلام: ${summary.orders.where((r) => r.status == ReservationStatus.collected).length}'),
          ],
        ],
      ));

  Widget _hero(AppThemeColors c) {
    final statusKnown = _serverBookingsEnabled &&
        _storefrontLoaded && _storefrontError == null;
    final canEdit = !_storefrontSaving &&
        (!_serverBookingsEnabled || statusKnown);
    final status = statusKnown
        ? (_isOpen ? 'مفتوح' : 'مغلق')
        : 'الحالة غير مؤكدة';
    final address = [
      if (_governorate?.isNotEmpty == true) _governorate!,
      if (_marketName.isNotEmpty) _marketName,
    ].join(' • ');
    return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: context.premium.forWhiteText(context.premium.action),
          borderRadius: BorderRadius.circular(23),
          boxShadow: AppColors.cardShadow,
        ),
        child: Stack(children: [
          if (_banner != null)
            Positioned.fill(child: Image.memory(_banner!, fit: BoxFit.cover)),
          if (_banner != null)
            Positioned.fill(
                child: Container(color: Colors.black.withValues(alpha: .45))),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('واجهة المتجر',
                    style: TextStyle(color: Colors.white, fontSize: 12)),
                const SizedBox(height: 3),
                Text(_storeName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 23)),
                Row(children: [
                  IconButton(
                    key: const Key('edit_store_location'),
                    tooltip: 'إضافة أو تعديل عنوان المتجر',
                    onPressed: canEdit ? _editProfile : null,
                    icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                    color: Colors.white,
                    disabledColor: Colors.white60,
                  ),
                  Expanded(child: Text(
                    address.isEmpty ? 'عنوان المتجر غير محدد' : address,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  )),
                ]),
                Material(
                  color: c.card,
                  borderRadius: BorderRadius.circular(13),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: 10, end: 4),
                    child: Row(children: [
                      Expanded(child: Text(status,
                        key: const Key('merchant_space_store_status'),
                        style: TextStyle(
                          color: !statusKnown ? c.muted : _isOpen ? c.success : c.text,
                          fontWeight: FontWeight.w800,
                        ),
                      )),
                      Semantics(
                        label: 'فتح أو إغلاق المتجر',
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Switch(
                            key: const Key('store_open_toggle'),
                            value: statusKnown && _isOpen,
                            onChanged: statusKnown && !_storefrontSaving
                                ? (value) => _saveStorefront(open: value)
                                : null,
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  _heroAction(
                      Icons.edit_outlined, 'بيانات المتجر', canEdit ? _editProfile : null),
                  _heroAction(Icons.photo_camera_outlined, 'تغيير البانر',
                      canEdit ? _chooseBanner : null),
                ]),
              ],
            ),
          ),
        ]),
      );
  }

  Widget _heroAction(IconData icon, String text, VoidCallback? callback) =>
      Material(
        color: Colors.white.withValues(alpha: .2),
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          onTap: callback,
          borderRadius: BorderRadius.circular(11),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: Colors.white, size: 15),
              const SizedBox(width: 5),
              Flexible(
                  child: Text(text,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800))),
            ]),
          ),
        ),
      );

  Widget _section(
          AppThemeColors c, IconData icon, String title, String subtitle,
          {Widget? action}) =>
      LayoutBuilder(builder: (context, constraints) {
        final separateAction = constraints.maxWidth < 300 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.3;
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                      color: c.pale, borderRadius: BorderRadius.circular(12)),
                  child: Icon(icon, color: c.petrol, size: 21),
                ),
                const SizedBox(width: 9),
                Expanded(
                    child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            color: c.text,
                            fontSize: 15,
                            fontWeight: FontWeight.w900)),
                    Text(subtitle,
                        style: TextStyle(color: c.muted, fontSize: 10)),
                  ],
                )),
                if (action != null && !separateAction) action,
              ]),
              if (action != null && separateAction)
                Align(alignment: AlignmentDirectional.centerEnd, child: action),
            ]);
      });

  Widget _dailyBookings(AppThemeColors c, ReservationDailySummary summary) =>
      AppSurface(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _section(c, Icons.event_note_outlined, 'الحجوزات حسب التاريخ',
                'كشف واحد لتجهيز الطلبات بدلاً من الاتصالات',
                action: FilledButton(
                  key: const Key('open_bookings_screen'),
                  onPressed: _openBookingManager,
                  child: const Text('إدارة الكل'),
                )),
            if (_bookingsLoading) ...[
              const SizedBox(height: 8),
              const LinearProgressIndicator(minHeight: 2),
            ],
            if (_bookingsError != null) ...[
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    child: Text(_bookingsError!,
                        style: TextStyle(color: c.danger, fontSize: 10))),
                TextButton(
                  onPressed: _bookingsLoading
                      ? null
                      : () => _loadServerBookings(includeSettings: true),
                  child: const Text('إعادة المحاولة'),
                ),
              ]),
            ],
            const SizedBox(height: 13),
            Row(children: [
              Expanded(
                  child: OutlinedButton.icon(
                key: const Key('booking_date'),
                onPressed: _pickDay,
                icon: const Icon(Icons.calendar_today_rounded, size: 15),
                label: Text(_formatDay(_day),
                    style: const TextStyle(fontSize: 11)),
              )),
              const SizedBox(width: 9),
              Expanded(
                  child: FilledButton.icon(
                key: const Key('booking_add_quick'),
                onPressed: _addBooking,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('حجز سريع', style: TextStyle(fontSize: 12)),
              )),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              _miniMetric(c, 'الحجوزات النشطة', '${summary.activeCount}',
                  Icons.receipt_long_rounded),
              const SizedBox(width: 7),
              _miniMetric(c, 'الربطات المطلوبة', '${summary.totalBundles}',
                  Icons.eco_outlined),
              const SizedBox(width: 7),
              _miniMetric(c, 'جاهز للاستلام', '${summary.readyCount}',
                  Icons.task_alt_rounded),
            ]),
            const SizedBox(height: 12),
            if (summary.orders.isEmpty)
              _empty(
                  c,
                  Icons.calendar_month_outlined,
                  'لا توجد حجوزات لهذا اليوم',
                  'أضف أول حجز وسيظهر في كشف التجهيز.')
            else
              for (final order in summary.orders) ...[
                _bookingRow(c, order),
                const SizedBox(height: 7),
              ],
            if (summary.bundlesByItem.isNotEmpty) ...[
              const SizedBox(height: 5),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final group in summary.bundlesByItem.entries)
                  Chip(
                    label: Text('${group.key}: ${group.value} ربطة',
                        style: const TextStyle(fontSize: 10)),
                    backgroundColor: c.pale,
                    side: BorderSide(color: c.cardBorder),
                  ),
              ]),
            ],
            const SizedBox(height: 7),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('booking_export_pdf'),
                onPressed: _exporting ? null : () => _exportBookings(summary),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: Text(
                    _exporting
                        ? 'جارٍ إعداد الكشف'
                        : 'استخراج كشف التجهيز اليومي PDF',
                    style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('booking_share_preparation_pdf'),
                onPressed: _exporting || !_bookingReportsAvailable
                    ? null
                    : () => _shareBookingPreparation(summary),
                icon: const Icon(Icons.share_outlined),
                label: const Text('مشاركة كشف التجهيز'),
              ),
            ),
            Text(
                'اختر واتساب أو أي تطبيق من قائمة المشاركة على الجوال. '
                'نسخة التجهيز لا تتضمن أرقام الهواتف أو المبالغ.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, color: c.muted)),
            Text(
                _serverBookingsEnabled
                    ? 'حجوزات تشغيلية فقط • لا تنشئ ديناً أو حركة مالية.'
                    : 'مسودة الجهاز فقط • لم تُربط خدمة الحجوزات بعد.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, color: c.muted)),
          ],
        ),
      );

  Widget _miniMetric(
          AppThemeColors c, String title, String value, IconData icon) =>
      Expanded(
          child: Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
            color: c.background,
            border: Border.all(color: c.cardBorder),
            borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: c.petrol, size: 16),
            const SizedBox(height: 5),
            Text(value,
                style: TextStyle(
                    fontWeight: FontWeight.w900, color: c.text, fontSize: 20)),
            FittedBox(
              fit: BoxFit.scaleDown,
              child:
                  Text(title, style: TextStyle(color: c.muted, fontSize: 10)),
            ),
          ],
        ),
      ));

  Widget _bookingRow(AppThemeColors c, ReservationDraft order) {
    final active = order.status != ReservationStatus.cancelled &&
        order.status != ReservationStatus.collected;
    return Container(
      key: Key('booking_row_${order.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      decoration: BoxDecoration(
          color: c.background,
          border: Border.all(color: c.cardBorder),
          borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        CircleAvatar(
            radius: 18,
            backgroundColor: c.pale,
            child:
                Icon(Icons.shopping_bag_outlined, color: c.petrol, size: 19)),
        const SizedBox(width: 7),
        Expanded(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(order.customerName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: c.text, fontSize: 12, fontWeight: FontWeight.w900)),
            Text('${order.item} • ${order.bundles} ربطة • ${order.pickupTime}',
                style: TextStyle(color: c.muted, fontSize: 10)),
            Text(order.status.label,
                style: TextStyle(
                    color: active ? c.pendingText : c.success,
                    fontSize: 10,
                    fontWeight: FontWeight.w700)),
          ],
        )),
        if (order.createdByRole != null)
          IconButton(
            tooltip: 'إدارة الحجز',
            onPressed: _openBookingManager,
            icon: const Icon(Icons.manage_search_rounded),
          )
        else PopupMenuButton<ReservationStatus>(
          tooltip: 'حالة الحجز المحلي',
          onSelected: (status) => setState(() {
            final index = _draftBookings.indexWhere((b) => b.id == order.id);
            if (index >= 0) {
              _draftBookings[index] = order.withStatus(status);
            }
          }),
          itemBuilder: (_) => [
            for (final status in ReservationStatus.values)
              PopupMenuItem(
                  value: status,
                  child:
                      Text(status.label, style: const TextStyle(fontSize: 12))),
          ],
          icon: Icon(Icons.more_vert_rounded, color: c.petrol),
        ),
      ]),
    );
  }

  Widget _empty(
          AppThemeColors c, IconData icon, String title, String subtitle) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 19, horizontal: 10),
        decoration: BoxDecoration(
            color: c.background,
            border: Border.all(color: c.cardBorder),
            borderRadius: BorderRadius.circular(13)),
        child: Column(children: [
          Icon(icon, color: c.muted, size: 27),
          const SizedBox(height: 7),
          Text(title,
              style: TextStyle(
                  color: c.text, fontSize: 12, fontWeight: FontWeight.w800)),
          const SizedBox(height: 5),
          Text(subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted, fontSize: 10)),
        ]),
      );

  Widget _studio(AppThemeColors c) => AppSurface(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _section(c, Icons.movie_creation_outlined, 'استوديو التاجر',
                'صور يومية وفيديوهات للترويج للبضاعة'),
            const SizedBox(height: 13),
            Row(children: [
              _studioTile(c, Icons.add_photo_alternate_outlined, 'إضافة صور',
                  AppColors.success, () => _chooseMedia(false)),
              const SizedBox(width: 9),
              _studioTile(c, Icons.video_call_outlined, 'إضافة فيديو',
                  AppColors.sea, () => _chooseMedia(true)),
            ]),
            const SizedBox(height: 10),
            if (_studioDrafts.isEmpty)
              Text('لم تُضف وسائط بعد. أضف صوراً أو فيديو ليظهر للعملاء.',
                  style: TextStyle(color: c.muted, fontSize: 11))
            else
              SizedBox(
                height: 100,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _studioDrafts.length,
                  separatorBuilder: (_, index) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final item = _studioDrafts[index];
                    return Container(
                      width: 110,
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                          color: c.background,
                          border: Border.all(color: c.cardBorder),
                          borderRadius: BorderRadius.circular(11)),
                      child: Column(children: [
                        SizedBox(
                          height: 51,
                          width: double.infinity,
                          child: item.image != null
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(7),
                                  child: Image.memory(item.image!,
                                      fit: BoxFit.cover))
                              : Icon(Icons.play_circle_outline_rounded,
                                  color: c.petrol, size: 36),
                        ),
                        const SizedBox(height: 4),
                        Text(item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: c.text, fontSize: 9)),
                        Row(children: [
                          Expanded(
                              child: Text(
                                  _serverBookingsEnabled ? 'منشور' : 'مسودة',
                                  style: TextStyle(
                                      color: _serverBookingsEnabled
                                          ? AppColors.success
                                          : c.pendingText,
                                      fontSize: 9))),
                          InkWell(
                              key: Key('studio_remove_$index'),
                              onTap: () => _removeMedia(index),
                              child:
                                  Icon(Icons.close, size: 13, color: c.danger)),
                        ]),
                      ]),
                    );
                  },
                ),
              ),
            const SizedBox(height: 10),
            Row(children: [
              Icon(Icons.send_outlined, color: c.petrol, size: 16),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(
                      'تظهر الصور والفيديوهات المنشورة في صفحة متجرك '
                      'لدى العملاء المرتبطين.',
                      style: TextStyle(color: c.muted, fontSize: 10))),
            ]),
          ],
        ),
      );

  Widget _studioTile(AppThemeColors c, IconData icon, String label, Color color,
          VoidCallback action) =>
      Expanded(
          child: Material(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: Key(
              label == 'إضافة صور' ? 'studio_add_photo' : 'studio_add_video'),
          onTap: action,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            constraints: const BoxConstraints(minHeight: 87),
            padding: const EdgeInsets.symmetric(vertical: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
                border: Border.all(color: color.withValues(alpha: .24)),
                borderRadius: BorderRadius.circular(14)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color, size: 27),
                const SizedBox(height: 8),
                Text(label,
                    style: TextStyle(
                        color: c.text,
                        fontSize: 12,
                        fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
      ));

  Widget _broadcast(AppThemeColors c) {
    final people = MerchantAudienceQuery.eligible(
      merchantId: widget.merchantId,
      customers: widget.state.customers.value,
      relationships: widget.state.relationships.value,
      movements: widget.state.movements.value,
      audience: _audience,
    );
    return AppSurface(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _section(c, Icons.campaign_outlined, 'تنبيهات العملاء',
              'معاينة للحملات فقط؛ الإرسال المباشر غير متاح حاليًا.'),
          const SizedBox(height: 12),
          SizedBox(
              height: 48 * MediaQuery.textScalerOf(context).scale(1),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: BroadcastAudience.values.length,
                separatorBuilder: (_, index) => const SizedBox(width: 7),
                itemBuilder: (context, i) {
                  final kind = BroadcastAudience.values[i];
                  final selected = _audience == kind;
                  return ChoiceChip(
                    key: Key('broadcast_${kind.name}'),
                    showCheckmark: false,
                    selected: selected,
                    selectedColor: c.pale,
                    backgroundColor: c.card,
                    side: BorderSide(color: selected ? c.petrol : c.cardBorder),
                    label: Text(kind.label,
                        style: TextStyle(
                            color: selected ? c.petrol : c.text,
                            fontSize: 11,
                            fontWeight: FontWeight.w700)),
                    onSelected: (_) => setState(() => _audience = kind),
                  );
                },
              )),
          const SizedBox(height: 10),
          Wrap(spacing: 12, runSpacing: 6, children: [
            Text('المستهدفون: ${people.length}',
                style: TextStyle(
                    color: c.petrol,
                    fontSize: 12,
                    fontWeight: FontWeight.w900)),
            Text('العلاقات المعتمدة فقط',
                style: TextStyle(color: c.muted, fontSize: 10)),
          ]),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: const Key('broadcast_template'),
            value: _noticeKind,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'نوع التنبيه'),
            items: [
              for (final kind in _templates.keys)
                DropdownMenuItem(
                    value: kind,
                    child: Text(kind, style: const TextStyle(fontSize: 12))),
            ],
            onChanged: (v) {
              if (v == null) return;
              setState(() {
                _noticeKind = v;
                _notifications.text = _templates[v] ?? '';
              });
            },
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('broadcast_message'),
            controller: _notifications,
            minLines: 2,
            maxLines: 4,
            maxLength: 280,
            decoration: const InputDecoration(
              hintText: 'اكتب التنبيه الذي تريد إرساله لعملائك...',
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('broadcast_review'),
              onPressed: () => _previewNotification(people.length),
              icon: const Icon(Icons.visibility_outlined),
              label: const Text('مراجعة التنبيه قبل الإرسال'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('broadcast_publish_ad'),
              onPressed: _storefrontSaving ? null : _publishAd,
              icon: const Icon(Icons.storefront_outlined),
              label: const Text('نشر كإعلان في صفحة المتجر'),
            ),
          ),
          if (_storefrontAds.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('إعلانات منشورة',
                style: TextStyle(
                    color: c.text, fontSize: 11, fontWeight: FontWeight.w900)),
            const SizedBox(height: 5),
            for (var i = 0; i < _storefrontAds.length; i++)
              Row(children: [
                Expanded(
                    child: Text(
                        '${_storefrontAds[i].title} • ${_storefrontAds[i].body}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.muted, fontSize: 10))),
                IconButton(
                    key: Key('broadcast_remove_ad_$i'),
                    visualDensity: VisualDensity.compact,
                    onPressed: _storefrontSaving ? null : () => _removeAd(i),
                    icon:
                        Icon(Icons.delete_outline, size: 17, color: c.danger)),
              ]),
          ],
          Text(
              'الإرسال الفعلي لم يُفعّل بعد؛ '
              'النشر هنا يظهر الإعلان في واجهة متجرك فقط.',
              style: TextStyle(color: c.muted, fontSize: 10)),
        ],
      ),
    );
  }

  Widget _engagement(AppThemeColors c) => AppSurface(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _section(c, Icons.analytics_outlined, 'تفاعل الجمهور',
                'ما الذي يشاهده عملاؤك ويتفاعلون معه؟'),
            const SizedBox(height: 13),
            Row(children: [
              _engagementMetric(c, 'المشاهدات', Icons.visibility_outlined),
              const SizedBox(width: 7),
              _engagementMetric(c, 'الإعجابات', Icons.favorite_border_rounded),
              const SizedBox(width: 7),
              _engagementMetric(c, 'المشاركات', Icons.ios_share_outlined),
            ]),
            const SizedBox(height: 11),
            _empty(
                c,
                Icons.insights_rounded,
                'الأكثر مشاهدة ومشاركة',
                'إحصاءات المشاهدات والتفاعل غير متصلة حاليًا. سيظهر ترتيب المحتوى '
                    'عند توفر بيانات مشاهدة ومشاركة حقيقية.'),
          ],
        ),
      );

  Widget _engagementMetric(AppThemeColors c, String title, IconData icon) =>
      Expanded(
          child: Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
            color: c.background,
            border: Border.all(color: c.cardBorder),
            borderRadius: BorderRadius.circular(11)),
        child: Column(children: [
          Icon(icon, color: c.petrol, size: 19),
          const SizedBox(height: 6),
          Text('—',
              style: TextStyle(
                  color: c.text, fontWeight: FontWeight.w900, fontSize: 20)),
          Text(title, style: TextStyle(color: c.muted, fontSize: 10)),
        ]),
      ));
  Widget _ratings(AppThemeColors c) {
    return AppSurface(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _section(c, Icons.star_border_rounded, 'تقييمات المتجر',
              'تقييمات العملاء بعد اعتماد الدين'),
          const SizedBox(height: 12),
          Text('تقييمات العملاء غير متصلة بالخادم حاليًا.',
              style: TextStyle(color: c.muted, fontSize: 13)),
          const SizedBox(height: 9),
          Text(
            'بعد موافقة العميل على تسجيل دين، يمكنه تقييم التاجر من '
            'نجمة إلى خمس نجوم وكتابة مراجعة. تقييم واحد لكل عميل '
            'قابل للتحديث، وتُنشر النتائج بعد التحقق والمراجعة.',
            style: TextStyle(color: c.muted, fontSize: 11, height: 1.55),
          ),
          const SizedBox(height: 8),
          Text(
              'الظهور في قائمة الأعلى تقييماً يحتاج 5 تقييمات '
              'موثقة على الأقل؛ لا تأثير للباقات على النزاهة.',
              style: TextStyle(
                  color: c.petrol, fontWeight: FontWeight.w700, fontSize: 11)),
        ],
      ),
    );
  }
}
