import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:http/http.dart' as http;

import '../models/app_models.dart';
import 'identity_session_client.dart';
import 'offline/financial_vault.dart';
import 'client_diagnostics.dart';
import '../models/storefront_models.dart';

/// An authenticated transport; the token MUST be issued by a trusted identity
/// provider after actual phone verification. Never use a PIN/local phone check
/// as authentication. The client does not persist tokens or claims.
class Fin08ApiError implements Exception {
  const Fin08ApiError(this.message, {this.statusCode, this.code});
  final String message;
  final int? statusCode;
  final String? code;
  @override
  String toString() => 'Fin08ApiError: $message';
}

class Fin08Page<T> {
  const Fin08Page(this.items, this.nextCursor);
  final List<T> items;
  final String? nextCursor;
  bool get hasMore => nextCursor != null;
}

class InboxNotice {
  const InboxNotice(this.id, this.title, this.message, this.source, this.at);

  final String id, title, message, source;
  final DateTime at;

  factory InboxNotice.fromJson(Map<String, dynamic> row) => InboxNotice(
        _str(row, 'id'),
        _str(row, 'title'),
        _str(row, 'message'),
        _str(row, 'source'),
        _date(row, 'received_at'),
      );
}

abstract interface class NotificationInboxGateway {
  Future<Fin08Page<InboxNotice>> notificationInbox({String? cursor});
}

enum Fin08Stage {
  outsideApp,
  awaitingReview,
  acceptedAwaitingRelationship,
  acceptedAwaitingPosting,
  rejected,
  approved,
  amendmentPending,
  superseded;

  static Fin08Stage fromWire(String value) => switch (value) {
        'outside_app' => outsideApp,
        'awaiting_review' => awaitingReview,
        'accepted_awaiting_relationship' => acceptedAwaitingRelationship,
        'accepted_awaiting_posting' => acceptedAwaitingPosting,
        'rejected' => rejected,
        'approved' => approved,
        'amendment_pending' => amendmentPending,
        'superseded' => superseded,
        _ => throw const FormatException('Unknown FIN-08 claim stage'),
      };

  String labelFor(MovementType kind) => kind == MovementType.payment
      ? switch (this) {
          outsideApp => 'دفعة خارج التطبيق — غير معتمدة',
          awaitingReview => 'دفعة بانتظار موافقة العميل — غير معتمدة',
          acceptedAwaitingRelationship =>
            'وافق العميل على الدفعة — العلاقة معلقة',
          acceptedAwaitingPosting => 'الدفعة تنتظر الترحيل',
          rejected => 'دفعة مرفوضة — لا تؤثر على الرصيد',
          approved => 'دفعة معتمدة',
          amendmentPending => 'العملية تنتظر رد التاجر على طلب تعديل',
          superseded => 'تم استبدال العملية بسجل أحدث',
        }
      : label;

  String get label => switch (this) {
        outsideApp => 'عميل خارج التطبيق — غير معتمد',
        awaitingReview => 'بانتظار موافقة العميل — غير معتمد',
        acceptedAwaitingRelationship => 'وافق العميل — الارتباط معلق',
        acceptedAwaitingPosting => 'بانتظار الترحيل الموثق',
        rejected => 'مرفوض — لا يدخل الرصيد',
        approved => 'دين معتمد',
        amendmentPending => 'طلب تعديل مبلغ الدين قيد مراجعة التاجر',
        superseded => 'دين أصلي مستبدل — لا يكرر احتسابه',
      };
}

CurrencyCode _currency(Object? wire) {
  if (wire is! String) throw const FormatException('Currency missing');
  return switch (wire) {
    'YER' => CurrencyCode.yer,
    'SAR' => CurrencyCode.sar,
    'USD' => CurrencyCode.usd,
    _ => throw const FormatException('Unsupported currency'),
  };
}

MovementType _movementType(Object? value) => switch (value) {
      null || 'debt' => MovementType.debt,
      'payment' => MovementType.payment,
      _ => throw const FormatException('Unknown movement type'),
    };

Decimal _optionalDecimal(Map<String, dynamic> data, String key) {
  final value = data[key];
  if (value == null) return Decimal.zero; // FIN-08 response compatibility.
  if (value is! String) throw const FormatException('Invalid money field');
  return Decimal.parse(value);
}

String _str(Map<String, dynamic> data, String key, {String? alternative}) {
  final value = data[key] ?? (alternative == null ? null : data[alternative]);
  if (value is! String || value.isEmpty) throw FormatException('Missing $key');
  return value;
}

DateTime _date(Map<String, dynamic> data, String key) =>
    DateTime.parse(_str(data, key));

class Fin08MerchantContact {
  const Fin08MerchantContact(
      {required this.id,
      required this.name,
      required this.phone,
      required this.createdAt,
      this.hasVerifiedAppAccount,
      this.localQueued = false});
  final String id;
  final String name;
  final String phone;
  final DateTime createdAt;
  final bool? hasVerifiedAppAccount;
  final bool localQueued;

  factory Fin08MerchantContact.fromJson(Map<String, dynamic> json) =>
      Fin08MerchantContact(
        id: _str(json, 'contact_id', alternative: 'id'),
        name: _str(json, 'name'),
        phone: _str(json, 'phone'),
        createdAt: _date(json, 'created_at'),
        hasVerifiedAppAccount: json['has_verified_app_account'] as bool?,
        localQueued: json['local_queued'] == true,
      );
}

class Fin08MerchantClaim {
  const Fin08MerchantClaim(
      {required this.id,
      required this.contactId,
      required this.amount,
      required this.currency,
      required this.createdAt,
      required this.stage,
      this.description,
      this.type = MovementType.debt,
      this.relationshipId,
      this.relationshipStatus,
      this.executedBy,
      this.executorName});
  final String id;
  final String contactId;
  final Decimal amount;
  final CurrencyCode currency;
  final String? description;
  final DateTime createdAt;
  final Fin08Stage stage;
  final MovementType type;
  final String? relationshipId;
  final String? relationshipStatus;
  final String? executedBy, executorName;

  factory Fin08MerchantClaim.fromJson(Map<String, dynamic> json) =>
      Fin08MerchantClaim(
        id: _str(json, 'claim_id', alternative: 'id'),
        contactId: _str(json, 'contact_id'),
        amount: Decimal.parse(_str(json, 'amount')),
        currency: _currency(json['currency']),
        description: json['description'] as String?,
        createdAt: _date(json, 'created_at'),
        stage: Fin08Stage.fromWire(_str(json, 'stage')),
        type: _movementType(json['type']),
        relationshipId: json['relationship_id'] as String?,
        relationshipStatus: json['relationship_status'] as String?,
        executedBy: json['executed_by'] as String?,
        executorName: json['executor_name'] as String?,
      );
}

class Fin08PreviousClaim {
  const Fin08PreviousClaim(
      {required this.id,
      required this.merchantId,
      required this.merchantName,
      required this.amount,
      required this.currency,
      required this.createdAt,
      required this.stage,
      this.description,
      this.type = MovementType.debt});
  final String id;
  final String merchantId;
  final String merchantName;
  final Decimal amount;
  final CurrencyCode currency;
  final DateTime createdAt;
  final String? description;
  final Fin08Stage stage;
  final MovementType type;
  bool get canReview => stage == Fin08Stage.awaitingReview;

  factory Fin08PreviousClaim.fromJson(Map<String, dynamic> json) =>
      Fin08PreviousClaim(
        id: _str(json, 'claim_id'),
        merchantId: _str(json, 'merchant_id'),
        merchantName: _str(json, 'merchant_display_name'),
        amount: Decimal.parse(_str(json, 'amount')),
        currency: _currency(json['currency']),
        description: json['description'] as String?,
        createdAt: _date(json, 'created_at'),
        stage: Fin08Stage.fromWire(_str(json, 'stage')),
        type: _movementType(json['type']),
      );
}

class Fin08CustomerRelationship {
  const Fin08CustomerRelationship(
      {required this.id,
      required this.merchantId,
      required this.merchantName,
      required this.status,
      required this.createdAt,
      this.createdByRole = ParticipantRole.merchant});
  final String id;
  final String merchantId;
  final String merchantName;
  final String status;
  final DateTime createdAt;
  final ParticipantRole createdByRole;
  bool get canDecide =>
      status == 'pending' && createdByRole != ParticipantRole.customer;
  factory Fin08CustomerRelationship.fromJson(Map<String, dynamic> json) {
    final state = _str(json, 'status');
    if (!['pending', 'approved', 'rejected'].contains(state)) {
      throw const FormatException('Unknown relationship status');
    }
    return Fin08CustomerRelationship(
        id: _str(json, 'relationship_id'),
        merchantId: _str(json, 'merchant_id'),
        merchantName: _str(json, 'merchant_display_name'),
        status: state,
        createdAt: _date(json, 'created_at'),
        createdByRole: json['created_by_role'] == 'customer'
            ? ParticipantRole.customer
            : ParticipantRole.merchant);
  }
}

class Fin08RelationshipReceipt {
  const Fin08RelationshipReceipt(
      {required this.relationshipId,
      required this.status,
      required this.newlyPostedDebts});
  final String relationshipId;
  final String status;
  final int newlyPostedDebts;
}

class Fin08ClaimCreditWarning {
  const Fin08ClaimCreditWarning(this.currency, this.limit, this.projected);
  final CurrencyCode currency;
  final Decimal limit, projected;
  factory Fin08ClaimCreditWarning.fromJson(Map<String, dynamic> json) {
    if (json['scope'] !=
            'approved_balance_plus_this_new_debt_not_pending_claims' ||
        json['mode'] != 'warn')
      throw const FormatException('Unverified credit warning');
    return Fin08ClaimCreditWarning(
        _currency(json['currency']),
        Decimal.parse(_str(json, 'limit_amount')),
        Decimal.parse(_str(json, 'projected_balance')));
  }
}

class Fin08ClaimReceipt {
  const Fin08ClaimReceipt(
      {required this.claimId,
      required this.replayed,
      this.creditWarning,
      this.localQueued = false,
      this.ledgerPosted = false});
  final String claimId;
  final bool replayed;
  final Fin08ClaimCreditWarning? creditWarning;
  final bool localQueued;
  final bool ledgerPosted;
}

class Fin08ClaimDecisionReceipt {
  const Fin08ClaimDecisionReceipt(
      {required this.claimId,
      required this.decision,
      required this.recorded,
      required this.ledgerPosted});
  final String claimId;
  final String decision;
  final bool recorded;
  final bool ledgerPosted;
}

class Fin08CurrencyBuckets {
  Fin08CurrencyBuckets(
      {required this.currency,
      required this.outsideApp,
      required this.awaitingCustomer,
      required this.approvedFromClaims,
      Decimal? outsideAppPayments,
      Decimal? awaitingPayments,
      Decimal? approvedPaymentsFromClaims})
      : outsideAppPayments = outsideAppPayments ?? Decimal.zero,
        awaitingPayments = awaitingPayments ?? Decimal.zero,
        approvedPaymentsFromClaims = approvedPaymentsFromClaims ?? Decimal.zero;
  final CurrencyCode currency;
  final Decimal outsideApp;
  final Decimal outsideAppPayments;
  final Decimal awaitingCustomer;
  final Decimal awaitingPayments;
  final Decimal approvedPaymentsFromClaims;

  /// Only approved pre-registration claims, NOT full accounting net.
  final Decimal approvedFromClaims;
  factory Fin08CurrencyBuckets.fromJson(Map<String, dynamic> json) =>
      Fin08CurrencyBuckets(
        currency: _currency(json['currency']),
        outsideApp: Decimal.parse(_str(json, 'outside_app')),
        awaitingCustomer:
            Decimal.parse(_str(json, 'awaiting_customer_or_relationship')),
        approvedFromClaims: Decimal.parse(_str(json, 'approved_from_claims')),
        outsideAppPayments: _optionalDecimal(json, 'outside_app_payments'),
        awaitingPayments: _optionalDecimal(json, 'awaiting_payments'),
        approvedPaymentsFromClaims:
            _optionalDecimal(json, 'approved_payments_from_claims'),
      );
}

/// Enables mock transport and customer/merchant UI without fake success.
class Fin08MerchantRelationship {
  const Fin08MerchantRelationship(
      {required this.id,
      required this.contactId,
      required this.contactName,
      required this.status,
      required this.createdAt,
      this.decidedAt,
      this.createdByRole = ParticipantRole.merchant});
  final String id;
  final String contactId;
  final String contactName;
  final String status;
  final DateTime createdAt;
  final DateTime? decidedAt;

  /// Server-authoritative requester when supplied. Older servers do not send
  /// this field; merchant-created invitations remain the safe default.
  final ParticipantRole createdByRole;
  bool get canOpenLedger => status == 'approved';
  factory Fin08MerchantRelationship.fromJson(Map<String, dynamic> json) {
    final state = _str(json, 'status');
    if (!['pending', 'approved', 'rejected'].contains(state)) {
      throw const FormatException('Unknown relationship status');
    }
    final requestedBy = json['created_by_role'] ?? json['requested_by_role'];
    return Fin08MerchantRelationship(
      id: _str(json, 'relationship_id'),
      contactId: _str(json, 'contact_id'),
      contactName: _str(json, 'contact_display_name'),
      status: state,
      createdAt: _date(json, 'created_at'),
      decidedAt:
          json['decided_at'] is String ? _date(json, 'decided_at') : null,
      createdByRole: requestedBy == 'customer'
          ? ParticipantRole.customer
          : ParticipantRole.merchant,
    );
  }
}

const _bookingStatuses = {
  'awaiting_confirmation',
  'confirmed',
  'preparing',
  'ready',
  'collected',
  'cancelled',
};
const _bookingSettlements = {'unknown', 'paid', 'unpaid'};

Decimal? _nullableDecimal(Map<String, dynamic> data, String key) {
  final value = data[key];
  if (value == null) return null;
  if (value is! String) throw const FormatException('Invalid money field');
  return Decimal.parse(value);
}

class BookingSettingsRecord {
  const BookingSettingsRecord({
    required this.merchantId,
    required this.enabled,
    required this.allDay,
    required this.opensAtMinute,
    required this.closesAtMinute,
    this.updatedAt,
  });

  final String merchantId;
  final bool enabled;
  final bool allDay;
  final int opensAtMinute;
  final int closesAtMinute;
  final DateTime? updatedAt;

  factory BookingSettingsRecord.fromJson(Map<String, dynamic> json) {
    final opens = json['opens_at_minute'];
    final closes = json['closes_at_minute'];
    if (json['enabled'] is! bool ||
        json['all_day'] is! bool ||
        opens is! int ||
        closes is! int ||
        opens < 0 ||
        opens > 1439 ||
        closes < 0 ||
        closes > 1439) {
      throw const FormatException('Invalid booking settings');
    }
    return BookingSettingsRecord(
      merchantId: _str(json, 'merchant_id'),
      enabled: json['enabled'] as bool,
      allDay: json['all_day'] as bool,
      opensAtMinute: opens,
      closesAtMinute: closes,
      updatedAt: json['updated_at'] is String
          ? DateTime.parse(json['updated_at'] as String)
          : null,
    );
  }
}

class BookingRecord {
  const BookingRecord({
    required this.id,
    required this.merchantId,
    required this.merchantName,
    required this.customerId,
    required this.customerName,
    required this.customerPhone,
    required this.item,
    required this.bundles,
    required this.bookingDay,
    required this.pickupTime,
    required this.note,
    required this.unitPrice,
    required this.currency,
    required this.settlement,
    required this.status,
    required this.createdByRole,
    this.debtStatus,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String merchantId;
  final String merchantName;
  final String customerId;
  final String customerName;
  final String customerPhone;
  final String item;
  final int bundles;
  final DateTime bookingDay;
  final String pickupTime;
  final String? note;
  final Decimal? unitPrice;
  final CurrencyCode currency;
  final String settlement;
  final String status;
  final ParticipantRole createdByRole;
  final String? debtStatus;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory BookingRecord.fromJson(Map<String, dynamic> json) {
    final status = _str(json, 'status');
    final settlement = _str(json, 'settlement');
    final role = _str(json, 'created_by_role');
    final bundles = json['bundles'];
    if (!_bookingStatuses.contains(status) ||
        !_bookingSettlements.contains(settlement) ||
        (role != 'merchant' && role != 'customer') ||
        bundles is! int ||
        bundles < 1 ||
        bundles > 10000) {
      throw const FormatException('Invalid booking record');
    }
    return BookingRecord(
      id: _str(json, 'booking_id'),
      merchantId: _str(json, 'merchant_id'),
      merchantName: _str(json, 'merchant_display_name'),
      customerId: _str(json, 'customer_id'),
      customerName: _str(json, 'customer_name'),
      customerPhone: _str(json, 'customer_phone'),
      item: _str(json, 'item'),
      bundles: bundles,
      bookingDay: DateTime.parse(_str(json, 'booking_day')),
      pickupTime: _str(json, 'pickup_time'),
      note: json['note'] as String?,
      unitPrice: _nullableDecimal(json, 'unit_price'),
      currency: _currency(json['currency']),
      settlement: settlement,
      status: status,
      createdByRole: role == 'customer'
          ? ParticipantRole.customer
          : ParticipantRole.merchant,
      createdAt: _date(json, 'created_at'),
      updatedAt: _date(json, 'updated_at'),
      debtStatus: json['debt_status'] as String?,
    );
  }
}

class BookingPage {
  const BookingPage(this.items, this.nextCursor);
  final List<BookingRecord> items;
  final String? nextCursor;
  bool get hasMore => nextCursor != null;
}

/// Minimal role-scoped snapshot used only for foreground booking arrivals.
class BookingArrival {
  const BookingArrival({
    required this.id,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.createdBy,
    this.updatedBy,
  });

  final String id, status;
  final DateTime createdAt, updatedAt;
  final ParticipantRole createdBy;
  final ParticipantRole? updatedBy;

  factory BookingArrival.fromJson(Map<String, dynamic> data) {
    ParticipantRole parseRole(String role) => switch (role) {
          'merchant' => ParticipantRole.merchant,
          'customer' => ParticipantRole.customer,
          _ => throw const FormatException('Invalid booking actor'),
        };
    final status = _str(data, 'status');
    if (!_bookingStatuses.contains(status)) {
      throw const FormatException('Invalid booking status');
    }
    return BookingArrival(
      id: _str(data, 'id'),
      status: status,
      createdAt: _date(data, 'created_at'),
      updatedAt: _date(data, 'updated_at'),
      createdBy: parseRole(_str(data, 'created_by_role')),
      updatedBy: data['updated_by_role'] == null
          ? null
          : parseRole(_str(data, 'updated_by_role')),
    );
  }
}

abstract interface class BookingArrivalsGateway {
  Future<List<BookingArrival>> bookingArrivals(ParticipantRole role);
}

enum MerchantBookingAction { approve, deliver, debt }

abstract interface class BookingFulfillmentGateway {
  Future<List<BookingRecord>> modifyBookings(
    MerchantBookingAction action,
    List<String> bookingIds, {
    Map<String,String> unitPrices = const {},
  });
  Future<BookingRecord> confirmCustomerBooking(String bookingId, int bundles);
}

abstract class BookingGateway {
  Future<BookingSettingsRecord> merchantBookingSettings();
  Future<BookingSettingsRecord> customerMerchantBookingSettings(
      String merchantId);
  Future<BookingSettingsRecord> updateMerchantBookingSettings({
    required bool enabled,
    required bool allDay,
    required int opensAtMinute,
    required int closesAtMinute,
  });
  Future<BookingPage> merchantBookings({
    required String day,
    String? status,
    String? cursor,
    int limit = 50,
  });
  Future<BookingRecord> createMerchantBooking({
    required String customerId,
    required String item,
    required int bundles,
    required String bookingDay,
    required String pickupTime,
    required String idempotencyKey,
    String? note,
    String? unitPrice,
    CurrencyCode currency = CurrencyCode.yer,
    String settlement = 'unknown',
  });
  Future<BookingRecord> updateMerchantBookingStatus(
      String bookingId, String status);
  Future<BookingPage> customerBookings(
      {String? status, String? cursor, int limit = 50});
  Future<BookingRecord> createCustomerBooking({
    required String merchantId,
    required String item,
    required int bundles,
    required String bookingDay,
    required String pickupTime,
    required String idempotencyKey,
    String? note,
    String? unitPrice,
    CurrencyCode currency = CurrencyCode.yer,
    String settlement = 'unknown',
  });
  Future<BookingRecord> cancelCustomerBooking(String bookingId);
  Future<StorefrontRecord> merchantStorefront();
  Future<StorefrontRecord> saveMerchantStorefront(StorefrontDraft draft);
  Future<StorefrontRecord> customerMerchantStorefront(String merchantId);
  Future<List<StorefrontSummary>> customerPublicStores({int limit = 50});
  Future<StorefrontRecord> customerPublicStorefront(String merchantId);
}

abstract class Fin08ClaimsGateway {
  Future<Fin08Page<Fin08MerchantContact>> merchantContacts(
      {String? cursor, int limit = 50, String? search});
  Future<Fin08Page<Fin08MerchantClaim>> merchantClaims(String contactId,
      {String? cursor,
      int limit = 50,
      String? search,
      MovementType? type,
      CurrencyCode? currency,
      String? from,
      String? to,
      String sort = 'newest'});
  Future<Fin08MerchantContact> createMerchantContact(
      {required String name, required String phone});
  Future<Fin08ClaimReceipt> createMerchantClaim(
      {required String contactId,
      required Decimal amount,
      required CurrencyCode currency,
      required String idempotencyKey,
      String? description,
      MovementType type = MovementType.debt});
  Future<List<Fin08CurrencyBuckets>> merchantClaimSummary();
  Future<String> requestMerchantRelationship(String contactId);
  Future<Fin08Page<Fin08CustomerRelationship>> customerRelationships(
      {String? cursor, int limit = 50});
  Future<Fin08RelationshipReceipt> decideRelationship(String relationshipId,
      {required bool accept});
  Future<Fin08Page<Fin08PreviousClaim>> customerPreviousClaims(
      {String? cursor, int limit = 50});
  Future<Fin08ClaimDecisionReceipt> decidePreviousClaim(String claimId,
      {required bool accept});
}

abstract class Fin08MerchantRelationshipsGateway {
  Future<Fin08Page<Fin08MerchantRelationship>> merchantRelationships(
      {String? cursor, int limit = 50});
}

class Fin08HttpClaimsGateway
    implements
        Fin08ClaimsGateway,
        Fin08MerchantRelationshipsGateway,
        BookingGateway,
        BookingArrivalsGateway,
        NotificationInboxGateway,
        BookingFulfillmentGateway {
  Fin08HttpClaimsGateway(
      {required this.baseUri,
      required this.client,
      required this.accessToken,
      this.onUnauthorized,
      this.workspaceId,
      this.vault,
      this.timeout = const Duration(seconds: 20)}) {
    if (workspaceId != null &&
        !RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(workspaceId!))
      throw ArgumentError('Invalid workspace identifier');
    final secure = baseUri.scheme == 'https';
    final loopback = baseUri.scheme == 'http' &&
        (baseUri.host == '127.0.0.1' ||
            baseUri.host == 'localhost' ||
            baseUri.host == '::1');
    if (!secure && !loopback)
      throw ArgumentError('HTTPS is required outside local testing');
    if (baseUri.userInfo.isNotEmpty ||
        baseUri.hasQuery ||
        baseUri.hasFragment) {
      throw ArgumentError('Use a clean service base URI');
    }
  }

  final Future<FinancialVault>? vault;
  Timer? _outboxTimer;
  bool _outboxStopped = false;
  bool _networkFailed = false;
  Object? lastOutboxError;
  Future<void>? _outboxWork;
  final StreamController<Map<String, dynamic>> _localEvents =
      StreamController.broadcast();
  Stream<Map<String, dynamic>> get localFinancialEvents => _localEvents.stream;
  void startOutbox() {
    if (vault == null || _outboxTimer != null) return;
    _outboxTimer = Timer.periodic(
        const Duration(seconds: 1), (_) => unawaited(flushOutbox()));
    unawaited(flushOutbox());
  }

  Future<void> queueDiagnostic(Map<String, dynamic> metadata) async {
    if (vault != null && !_outboxStopped)
      await (await vault!).stageDiagnostic(metadata);
  }

  Future<void> stopOutbox() async {
    _outboxStopped = true;
    _outboxTimer?.cancel();
    if (vault != null) await (await vault!).suspend();
    await _outboxWork;
  }

  Future<void> flushOutbox() async {
    if (vault == null || _outboxStopped) return;
    final active = _outboxWork;
    if (active != null) return active;
    final work = _flushOutbox();
    _outboxWork = work;
    try {
      await work;
    } finally {
      if (identical(_outboxWork, work)) _outboxWork = null;
    }
  }

  Future<void> _flushOutbox() async {
    try {
      final local = await vault!;
      if (_outboxStopped) return;
      await local.flush((route, body, key) async {
        try {
          final response = await _onlineRequest('POST', route,
              body: body, idempotencyKey: key);
          _localEvents.add({'uploaded': true});
          return response;
        } on Fin08ApiError catch (e) {
          if (e.statusCode != null &&
              e.statusCode! >= 400 &&
              e.statusCode! < 500 &&
              ![401, 408, 429].contains(e.statusCode)) {
            await local.markReview(key, e.message);
          }
          rethrow;
        }
      });
      await local.flushDiagnostics((metadata) async {
        await _onlineRequest('POST', 'v1/diagnostics/events', body: metadata);
      });
      lastOutboxError = null;
    } catch (e) {
      // Durable unacknowledged records remain queued; timer retries.
      lastOutboxError = e;
    }
  }

  bool _financialRead(String path) =>
      path.startsWith('v1/financial/') ||
      path.startsWith('v1/merchant/contacts') ||
      path.startsWith('v1/merchant/claims') ||
      path.startsWith('v1/merchant/relationships') ||
      path.startsWith('v1/customer/relationships') ||
      path.startsWith('v1/customer/previous-claims') ||
      path.startsWith('v1/relationships/');
  Future<Map<String, dynamic>?> _offlineRead(
      FinancialVault local, String path, Map<String, String>? query) async {
    final saved = await local.snapshot();
    final contacts = <String, Map<String, dynamic>>{
      for (final raw in (saved?['contacts']?['items'] as List? ?? []))
        (raw as Map)['contact_id'] as String: Map<String, dynamic>.from(raw)
    };
    final records = <String, Map<String, dynamic>>{
      for (final raw in (saved?['records']?['items'] as List? ?? []))
        '${(raw as Map)['source']}:${raw['id']}': Map<String, dynamic>.from(raw)
    };
    for (final row in await local.visibleEntries()) {
      final body = Map<String, dynamic>.from(row['body'] as Map),
          response = row['response'] as Map?;
      final id =
          (response?['id'] ?? response?['operation_id'] ?? row['id']) as String;
      if (row['route'] == 'v1/merchant/contacts') {
        contacts.putIfAbsent(
            id,
            () => {
                  'contact_id': id,
                  'name': body['name'],
                  'phone': body['phone'],
                  'created_at': row['created_at']
                });
      } else if (row['route'] == 'v1/merchant/claims') {
        final contactId =
            await local.resolveContact(body['contact_id'] as String);
        records.putIfAbsent(
            'claim:$id',
            () => {
                  ...body,
                  'id': id,
                  'source': 'claim',
                  'contact_id': contactId,
                  'status': 'pending',
                  'created_at': row['created_at']
                });
      }
    }
    if (path == 'v1/financial/snapshot' && saved != null)
      return {...saved, '_offline': true};
    if (path == 'v1/merchant/contacts' || path == 'v1/financial/contacts') {
      final search = query?['search']?.toLowerCase() ?? '';
      return {
        '_offline': true,
        'items': contacts.values
            .where((c) =>
                query?['contact_id'] == null ||
                query!['contact_id'] == c['contact_id'])
            .where((c) =>
                '${c['name']} ${c['phone']}'.toLowerCase().contains(search))
            .map((c) => {...c, 'id': c['contact_id']})
            .toList(),
        'next_cursor': null
      };
    }
    final relationship = RegExp(
            r'^v1/relationships/([a-fA-F0-9-]{36})/(balances|operations|auto-approval)$')
        .firstMatch(path);
    if (relationship != null) {
      final contact = contacts.values
          .where((c) => c['relationship_id'] == relationship[1])
          .firstOrNull;
      if (contact != null) {
        if (relationship[2] == 'balances')
          return {
            '_offline': true,
            'scope': 'approved_ledger_only',
            'relationship_id': relationship[1],
            'currencies': contact['currencies']
          };
        if (relationship[2] == 'auto-approval')
          return {
            '_offline': true,
            'enabled': contact['auto_approval_enabled'] == true,
            'version': contact['auto_approval_version'] ?? 0,
            'effective_at': contact['auto_approval_effective_at']
          };
        return {
          '_offline': true,
          'items': records.values
              .where((r) =>
                  r['source'] == 'operation' &&
                  r['contact_id'] == contact['contact_id'])
              .map((r) => {...r, 'operation_type': r['type']})
              .toList(),
          'next_cursor': null
        };
      }
    }
    final claims = RegExp(r'^v1/merchant/contacts/([a-fA-F0-9-]{36})/claims$')
        .firstMatch(path);
    if (claims != null) {
      final id = await local.resolveContact(claims[1]!);
      return {
        '_offline': true,
        'items': records.values
            .where((r) => r['contact_id'] == id && r['source'] == 'claim')
            .map((r) => {
                  ...r,
                  'stage': r['status'] == 'approved'
                      ? 'approved'
                      : r['status'] == 'rejected'
                          ? 'rejected'
                          : 'awaiting_review'
                })
            .toList(),
        'next_cursor': null
      };
    }
    if (path == 'v1/merchant/claims/summary')
      return {
        '_offline': true,
        'approved_scope': 'pre_registration_claims_only_not_full_ledger',
        'currencies': []
      };
    return null;
  }

  Future<Map<String, dynamic>> _request(String method, String path,
      {Map<String, String>? query,
      Object? body,
      String? idempotencyKey}) async {
    final local = vault == null ? null : await vault!;
    final create = method == 'POST' &&
        workspaceId == null &&
        (path == 'v1/merchant/contacts' ||
            path == 'v1/merchant/claims' ||
            RegExp(r'^v1/relationships/[a-fA-F0-9-]{36}/operations$')
                .hasMatch(path));
    if (local != null && create) {
      var row = await local.stage(path, Map<String, dynamic>.from(body as Map),
          idempotencyKey: idempotencyKey);
      startOutbox();
      final upload = flushOutbox();
      if (!_networkFailed)
        await Future.any(
            [upload, Future<void>.delayed(const Duration(milliseconds: 300))]);
      row = await local.entry(row['key'] as String) ?? row;
      _localEvents.add({'staged': true});
      final payload = row['body'] as Map;
      if (row['state'] == 'acknowledged')
        return Map<String, dynamic>.from(row['response'] as Map);
      return {
        'id': row['id'],
        'operation_id': row['id'],
        'status': 'pending',
        'local_queued': true,
        'replayed': false,
        'ledger_posted': false,
        'approval_method': 'manual',
        'created_at': row['created_at'],
        if (path == 'v1/merchant/contacts') ...{
          'name': payload['name'],
          'phone': payload['phone']
        },
      };
    }
    final keys = query?.keys.toList()?..sort();
    final cacheKey = jsonEncode([
      path,
      {for (final key in keys ?? <String>[]) key: query![key]}
    ]);
    if (local != null &&
        _networkFailed &&
        method == 'GET' &&
        path != 'v1/financial/snapshot' &&
        path != 'v1/financial/changes') {
      final offline = await _offlineRead(local, path, query);
      if (offline != null) return offline;
    }
    try {
      final response = await _onlineRequest(method, path,
          query: query, body: body, idempotencyKey: idempotencyKey);
      if (local != null &&
          method == 'GET' &&
          _financialRead(path) &&
          path != 'v1/financial/changes')
        await local.saveRead(cacheKey, response);
      return response;
    } on Fin08ApiError catch (e) {
      if (local != null &&
          method == 'GET' &&
          _financialRead(path) &&
          ['network', 'timeout'].contains(e.code) &&
          path != 'v1/financial/changes') {
        final offline = await _offlineRead(local, path, query);
        if (offline != null) return offline;
        final cached = await local.cachedRead(cacheKey);
        if (cached != null) return {...cached, '_offline': true};
        if (path == 'v1/financial/snapshot')
          return {
            '_offline': true,
            '_unknown_balances': true,
            'currencies': [],
            'contacts': {'items': []},
            'records': {'items': []},
            'needs_action': {'items': []},
            'waiting': {'items': []},
            'queue_counts': {'needs_action': '0', 'waiting': '0'}
          };
      }
      rethrow;
    }
  }

  final String? workspaceId;
  final Uri baseUri;
  final http.Client client;
  final Future<String> Function() accessToken;
  final Duration timeout;
  final Future<String> Function(String rejectedToken)? onUnauthorized;

  Future<Map<String, dynamic>> _onlineRequest(String method, String path,
      {Map<String, String>? query,
      Object? body,
      String? idempotencyKey,
      bool trackFinancialNetwork = true}) async {
    final token = await accessToken();
    if (token.trim().isEmpty)
      throw const Fin08ApiError('يجب تسجيل الدخول بحساب موثق قبل المتابعة.',
          code: 'no_session');
    final uri = baseUri.resolve(path).replace(queryParameters: query);
    final headers = <String, String>{
      'authorization': 'Bearer $token',
      'accept': 'application/json',
      if (workspaceId != null) 'x-merchant-workspace': workspaceId!
    };
    if (body != null) headers['content-type'] = 'application/json';
    if (idempotencyKey != null) headers['Idempotency-Key'] = idempotencyKey;
    try {
      Future<http.Response> send() => (method == 'GET'
              ? client.get(uri, headers: headers)
              : client.post(uri, headers: headers, body: jsonEncode(body)))
          .timeout(path == 'v1/financial/changes'
              ? timeout
              : const Duration(seconds: 4));
      var response = await send();
      // Retry only an explicit authentication rejection, at most once. Keep
      // the same payload and idempotency key; never retry network ambiguity.
      if (response.statusCode == 401 && onUnauthorized != null) {
        final renewed = await onUnauthorized!(token);
        headers['authorization'] = 'Bearer $renewed';
        response = await send();
      }
      if (trackFinancialNetwork) _networkFailed = false;
      Map<String, dynamic> decoded;
      try {
        final value = jsonDecode(response.body);
        if (value is! Map<String, dynamic>)
          throw const FormatException('Unexpected response');
        decoded = value;
      } on FormatException {
        throw const Fin08ApiError('رد غير مفهوم من الخادم.',
            code: 'invalid_response');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 && trackFinancialNetwork && vault != null)
          await (await vault!).suspend();
        throw Fin08ApiError(
          response.statusCode == 401
              ? 'انتهت جلسة الدخول. أعد تسجيل الدخول.'
              : response.statusCode == 403
                  ? decoded['error'] == 'subscription_limit'
                      ? 'بلغت الحد المسموح في باقتك. يمكنك طلب الترقية.'
                      : decoded['error'] == 'subscription_expired'
                          ? 'انتهى الاشتراك أو أوقف. تبقى السجلات السابقة والقرارات العالقة متاحة.'
                          : decoded['error'] == 'service_unavailable'
                              ? 'هذه الخدمة غير متاحة حاليًا. راجع حالة الخدمة أو الباقة.'
                              : 'ليس لديك صلاحية تنفيذ هذا الإجراء.'
                  : response.statusCode == 409
                      ? decoded['error'] == 'credit_limit_exceeded'
                          ? 'تجاوز القيد حد الائتمان المحدد لهذه العملة. بقي محفوظًا للمراجعة ولم يعتمده الخادم.'
                          : 'يوجد تعارض في الطلب أو سبق اتخاذ قرار مختلف.'
                      : response.statusCode >= 500
                          ? 'الخادم غير متاح حالياً. لم نؤكد حفظ العملية.'
                          : (decoded['message'] is String
                              ? decoded['message'] as String
                              : 'فشل الطلب.'),
          statusCode: response.statusCode,
          code: decoded['error'] is String ? decoded['error'] as String : null,
        );
      }
      return decoded;
    } on Fin08ApiError {
      rethrow;
    } on IdentitySessionException catch (e) {
      if (e.networkUnavailable) {
        if (trackFinancialNetwork) _networkFailed = true;
        throw const Fin08ApiError('تعذر الاتصال بخدمة الهوية.',
            code: 'network');
      }
      if (trackFinancialNetwork && vault != null) {
        await (await vault!).suspend();
      }
      throw const Fin08ApiError('انتهت جلسة الدخول. أعد تسجيل الدخول.',
          statusCode: 401, code: 'session_expired');
    } on TimeoutException {
      if (trackFinancialNetwork) _networkFailed = true;
      throw const Fin08ApiError(
          'انتهت مهلة الاتصال. تحقق من حالة الطلب قبل إعادة الإرسال.',
          code: 'timeout');
    } on http.ClientException {
      if (trackFinancialNetwork) _networkFailed = true;
      throw const Fin08ApiError('تعذر الاتصال بالخادم. لم نؤكد تسجيل العملية.',
          code: 'network');
    } on Exception {
      if (trackFinancialNetwork && path != 'v1/diagnostics/events')
        ClientDiagnostics.instance.record('client_error');
      throw const Fin08ApiError('تعذر الاتصال بالخادم. لم نؤكد تسجيل العملية.',
          code: 'network');
    }
  }

  /// Reuses the verified session and HTTPS policy for FIN-13 financial endpoints.
  /// This is transport only: every authorization decision remains on the server.
  Future<Map<String, dynamic>> sendFinancial(String method, String path,
      {Map<String, String>? query, Object? body, String? idempotencyKey}) {
    if ((method != 'GET' && method != 'POST') ||
        !(path.startsWith('v1/relationships/') ||
            path.startsWith('v1/customer/relationships/') ||
            path == 'v1/customer/previous-claims/batch-decisions' ||
            path.startsWith('v1/customer/previous-claims/') ||
            path.startsWith('v1/merchant/amendments') ||
            path.startsWith('v1/customer/amendments')) ||
        path.contains('..') ||
        path.startsWith('/')) {
      throw ArgumentError('Invalid financial request route');
    }
    return _request(method, path,
        query: query, body: body, idempotencyKey: idempotencyKey);
  }

  /// Platform homepage ads use the verified session, but never the ledger
  /// cache or encrypted transaction outbox.
  Future<Map<String, dynamic>> homeBanners(int? version) =>
      _onlineRequest('GET', 'v1/home/banners',
          query: {if (version != null) 'version': version.toString()},
          trackFinancialNetwork: false);

  Future<Map<String, dynamic>> staffReport(
          {bool own = false, String? from, String? to}) =>
      _request('GET', 'v1/merchant/reports/${own ? 'staff-self' : 'ledger'}',
          query: {if (from != null) 'from': from, if (to != null) 'to': to});
  Fin08HttpClaimsGateway forWorkspace(String merchantId) =>
      Fin08HttpClaimsGateway(
          baseUri: baseUri,
          client: client,
          accessToken: accessToken,
          onUnauthorized: onUnauthorized,
          timeout: timeout,
          workspaceId: merchantId);
  Future<Map<String, dynamic>> sendStaff(String method, String route,
      {Object? body}) {
    if (!['GET', 'POST'].contains(method) ||
        !RegExp(r'^(mine|[a-fA-F0-9-]{36}/accept|members|members/[a-fA-F0-9-]{36}|roles|roles/[a-fA-F0-9-]{36}|activity)$')
            .hasMatch(route)) throw ArgumentError('Invalid staff route');
    final path = route == 'mine' || route.endsWith('/accept')
        ? 'v1/staff/$route'
        : route == 'members'
            ? 'v1/merchant/staff'
            : route.startsWith('members/')
                ? 'v1/merchant/staff/${route.substring(8)}'
                : 'v1/merchant/staff/$route';
    return _request(method, path, body: body);
  }

  Future<Map<String, dynamic>> editStaffContact(String id, String name) {
    if (!RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(id))
      throw ArgumentError('Invalid contact');
    return _request('POST', 'v1/merchant/contacts/$id', body: {'name': name});
  }

  Future<Map<String, dynamic>> sendSubscription(String method, String route,
      {Object? body, String? idempotencyKey}) {
    if (!['GET', 'POST'].contains(method) ||
        !RegExp(r'^(catalog|mine|trial|notifications|notifications/[a-fA-F0-9-]{36}/read|requests|requests/[a-fA-F0-9-]{36}/(proof|cancel))$')
            .hasMatch(route)) throw ArgumentError('Invalid subscription route');
    return _request(method, 'v1/subscriptions/$route',
        body: body, idempotencyKey: idempotencyKey);
  }

  final StreamController<Map<String, dynamic>> _financialEvents =
      StreamController.broadcast();
  Stream<Map<String, dynamic>> get financialEvents => _financialEvents.stream;
  void publishFinancialChanges(Map<String, dynamic> data) =>
      _financialEvents.add(data);
  Future<Map<String, dynamic>> sendCycleAction(
      String route, Map<String, dynamic> body) {
    if (!RegExp(
            r'^(relationships/request|relationships/[a-fA-F0-9-]{36}/decision)$')
        .hasMatch(route)) throw ArgumentError('Invalid financial action');
    return _request('POST', 'v1/financial/$route', body: body);
  }

  Future<Map<String, dynamic>> sendCycle(String route,
      {Map<String, String>? query}) {
    if (!['snapshot', 'records', 'contacts', 'changes', 'queue', 'statement']
        .contains(route)) throw ArgumentError('Invalid cycle route');
    return _request('GET', 'v1/financial/$route', query: query);
  }

  Future<Map<String, dynamic>> sendEngagement(String method, String route,
      {Object? body, int? offset}) {
    final get = RegExp(
        r'^(settings|surveys|surveys/[a-fA-F0-9-]{36}|tickets|tickets/[a-fA-F0-9-]{36}|attachments/[a-fA-F0-9-]{36}|notifications)$');
    final post = RegExp(
        r'^(tickets|tickets/[a-fA-F0-9-]{36}/reply|surveys/[a-fA-F0-9-]{36}/(draft|grant|respond|response-access)|notifications/[a-fA-F0-9-]{36}/read)$');
    if (!(method == 'GET'
            ? get.hasMatch(route)
            : method == 'POST' && post.hasMatch(route)) ||
        (offset != null &&
            (offset < 0 ||
                offset > 100000 ||
                !['surveys', 'tickets'].contains(route)))) {
      throw ArgumentError('Invalid engagement route');
    }
    return _request(method, 'v1/engagement/$route',
        body: body, query: offset == null ? null : {'offset': '$offset'});
  }

  Fin08Page<T> _parsePage<T>(
      Map<String, dynamic> result, T Function(Map<String, dynamic>) parse) {
    final raw = result['items'];
    if (raw is! List)
      throw const Fin08ApiError('قائمة غير صالحة من الخادم.',
          code: 'invalid_response');
    try {
      final values = raw
          .map((item) => parse(Map<String, dynamic>.from(item as Map)))
          .toList(growable: false);
      final cursor = result['next_cursor'];
      if (cursor != null && cursor is! String)
        throw const FormatException('cursor');
      return Fin08Page<T>(values, cursor as String?);
    } on FormatException {
      throw const Fin08ApiError('بيانات غير صالحة من الخادم.',
          code: 'invalid_response');
    } on TypeError {
      throw const Fin08ApiError('بيانات غير صالحة من الخادم.',
          code: 'invalid_response');
    }
  }

  Map<String, String> _pagination(String? cursor, int limit) => {
        'limit': '$limit',
        if (cursor != null) 'cursor': cursor,
      };

  @override
  Future<Fin08Page<Fin08MerchantContact>> merchantContacts(
          {String? cursor, int limit = 50, String? search}) async =>
      _parsePage(
          await _request('GET', 'v1/merchant/contacts', query: {
            ..._pagination(cursor, limit),
            if ((search ?? '').trim().isNotEmpty) 'q': search!.trim()
          }),
          Fin08MerchantContact.fromJson);

  @override
  Future<Fin08Page<Fin08MerchantRelationship>> merchantRelationships(
          {String? cursor, int limit = 50}) async =>
      _parsePage(
          await _request('GET', 'v1/merchant/relationships',
              query: _pagination(cursor, limit)),
          Fin08MerchantRelationship.fromJson);

  @override
  Future<Fin08Page<Fin08MerchantClaim>> merchantClaims(String contactId,
          {String? cursor,
          int limit = 50,
          String? search,
          MovementType? type,
          CurrencyCode? currency,
          String? from,
          String? to,
          String sort = 'newest'}) async =>
      _parsePage(
          await _request('GET',
              'v1/merchant/contacts/${Uri.encodeComponent(contactId)}/claims',
              query: {
                ..._pagination(cursor, limit),
                if ((search ?? '').trim().isNotEmpty) 'q': search!.trim(),
                if (type != null) 'type': type.name,
                if (currency != null) 'currency': currency.name.toUpperCase(),
                if (from != null && from.isNotEmpty) 'from': from,
                if (to != null && to.isNotEmpty) 'to': to,
                if (sort != 'newest') 'sort': sort
              }),
          Fin08MerchantClaim.fromJson);

  @override
  Future<Fin08MerchantContact> createMerchantContact(
          {required String name, required String phone}) async =>
      Fin08MerchantContact.fromJson(await _request(
          'POST', 'v1/merchant/contacts',
          body: {
            'name': name,
            'phone': vault != null && workspaceId == null
                ? _offlineContactPhone(phone)
                : phone,
          }));

  // Match FIN08's phone contract before committing an offline dependency.
  // An invalid parent must not appear ready for recording dependent debts.
  static String _offlineContactPhone(String input) {
    final stripped = input.replaceAll(RegExp(r'[\s\-()]'), '');
    final phone = RegExp(r'^7[0-9]{8}$').hasMatch(stripped)
        ? '+967$stripped'
        : RegExp(r'^00967[0-9]{9}$').hasMatch(stripped)
            ? '+${stripped.substring(2)}'
            : stripped;
    if (!RegExp(r'^\+[1-9][0-9]{8,14}$').hasMatch(phone)) {
      throw const Fin08ApiError(
          'أدخل رقم جوال يمني من 9 أرقام أو رقماً دولياً صالحاً.',
          code: 'invalid_contact_phone');
    }
    return phone;
  }

  @override
  Future<Fin08ClaimReceipt> createMerchantClaim(
      {required String contactId,
      required Decimal amount,
      required CurrencyCode currency,
      required String idempotencyKey,
      String? description,
      MovementType type = MovementType.debt}) async {
    if (amount <= Decimal.zero)
      throw ArgumentError.value(amount, 'amount', 'Must be positive');
    final value = await _request('POST', 'v1/merchant/claims',
        idempotencyKey: idempotencyKey,
        body: {
          'contact_id': contactId,
          'amount': amount.toString(),
          'currency': currency.name.toUpperCase(),
          'type': type.name,
          if (description != null) 'description': description
        });
    return Fin08ClaimReceipt(
        claimId: _str(value, 'id'),
        replayed: value['replayed'] == true,
        localQueued: value['local_queued'] == true,
        ledgerPosted: value['ledger_posted'] == true,
        creditWarning: value['credit_warning'] is Map
            ? Fin08ClaimCreditWarning.fromJson(
                Map<String, dynamic>.from(value['credit_warning'] as Map))
            : null);
  }

  @override
  Future<List<Fin08CurrencyBuckets>> merchantClaimSummary() async {
    final response = await _request('GET', 'v1/merchant/claims/summary');
    if (response['approved_scope'] !=
        'pre_registration_claims_only_not_full_ledger') {
      throw const Fin08ApiError('نطاق الرصيد غير موثق.',
          code: 'invalid_response');
    }
    final raw = response['currencies'];
    if (raw is! List)
      throw const Fin08ApiError('ملخص غير صالح من الخادم.',
          code: 'invalid_response');
    return raw
        .map((v) =>
            Fin08CurrencyBuckets.fromJson(Map<String, dynamic>.from(v as Map)))
        .toList(growable: false);
  }

  @override
  Future<String> requestMerchantRelationship(String contactId) async {
    final data = await _request('POST', 'v1/merchant/relationship-requests',
        body: {'contact_id': contactId});
    final status = _str(data, 'status');
    if (status != 'pending')
      throw const Fin08ApiError('حالة الارتباط غير مؤكدة.',
          code: 'invalid_response');
    return _str(data, 'relationship_id');
  }

  @override
  Future<Fin08Page<Fin08CustomerRelationship>> customerRelationships(
          {String? cursor, int limit = 50}) async =>
      _parsePage(
          await _request('GET', 'v1/customer/relationships',
              query: _pagination(cursor, limit)),
          Fin08CustomerRelationship.fromJson);

  @override
  Future<Fin08RelationshipReceipt> decideRelationship(String relationshipId,
      {required bool accept}) async {
    final result = await _request('POST',
        'v1/customer/relationships/${Uri.encodeComponent(relationshipId)}/decision',
        body: {'decision': accept ? 'accept' : 'reject'});
    final status = _str(result, 'status');
    if (status != (accept ? 'approved' : 'rejected')) {
      throw const Fin08ApiError('قرار العلاقة غير مؤكد.',
          code: 'invalid_response');
    }
    return Fin08RelationshipReceipt(
        relationshipId: _str(result, 'relationship_id'),
        status: status,
        newlyPostedDebts: result['newly_posted_debts'] is int
            ? result['newly_posted_debts'] as int
            : 0);
  }

  @override
  Future<Fin08Page<Fin08PreviousClaim>> customerPreviousClaims(
          {String? cursor, int limit = 50}) async =>
      _parsePage(
          await _request('GET', 'v1/customer/previous-claims',
              query: _pagination(cursor, limit)),
          Fin08PreviousClaim.fromJson);

  @override
  Future<Fin08ClaimDecisionReceipt> decidePreviousClaim(String claimId,
      {required bool accept}) async {
    final result = await _request('POST',
        'v1/customer/previous-claims/${Uri.encodeComponent(claimId)}/decision',
        body: {'decision': accept ? 'accept' : 'reject'});
    final decision = _str(result, 'decision');
    if (decision != (accept ? 'accept' : 'reject'))
      throw const Fin08ApiError('القرار غير مؤكد من الخادم.',
          code: 'invalid_response');
    return Fin08ClaimDecisionReceipt(
        claimId: _str(result, 'claim_id'),
        decision: decision,
        recorded: result['recorded'] == true,
        ledgerPosted: result['ledger_posted'] == true);
  }

  BookingRecord _parseBooking(Map<String, dynamic> json) {
    try {
      return BookingRecord.fromJson(json);
    } on FormatException {
      throw const Fin08ApiError('بيانات حجز غير صالحة من الخادم.',
          code: 'invalid_response');
    } on TypeError {
      throw const Fin08ApiError('بيانات حجز غير صالحة من الخادم.',
          code: 'invalid_response');
    }
  }

  BookingPage _parseBookingPage(Map<String, dynamic> result) {
    final raw = result['items'];
    final cursor = result['next_cursor'];
    if (raw is! List || (cursor != null && cursor is! String)) {
      throw const Fin08ApiError('قائمة حجوزات غير صالحة من الخادم.',
          code: 'invalid_response');
    }
    return BookingPage(
      raw
          .map((item) => _parseBooking(Map<String, dynamic>.from(item as Map)))
          .toList(growable: false),
      cursor as String?,
    );
  }

  StorefrontRecord _parseStorefront(Map<String, dynamic> data) {
    try {
      return StorefrontRecord.fromJson(data);
    } on FormatException {
      throw const Fin08ApiError('بيانات متجر غير صالحة من الخادم.',
          code: 'invalid_response');
    } on TypeError {
      throw const Fin08ApiError('بيانات متجر غير صالحة من الخادم.',
          code: 'invalid_response');
    }
  }

  @override
  Future<StorefrontRecord> merchantStorefront() async =>
      _parseStorefront(await _request('GET', 'v1/merchant/storefront'));

  @override
  Future<StorefrontRecord> saveMerchantStorefront(
          StorefrontDraft draft) async =>
      _parseStorefront(await _request('POST', 'v1/merchant/storefront',
          body: draft.toJson()));

  @override
  Future<StorefrontRecord> customerMerchantStorefront(
          String merchantId) async =>
      _parseStorefront(await _request('GET',
          'v1/customer/merchants/${Uri.encodeComponent(merchantId)}/storefront'));

  @override
  Future<List<StorefrontSummary>> customerPublicStores({int limit = 50}) async {
    final data =
        await _request('GET', 'v1/customer/stores', query: {'limit': '$limit'});
    final raw = data['items'];
    if (raw is! List) {
      throw const Fin08ApiError('قائمة متاجر غير صالحة من الخادم.',
          code: 'invalid_response');
    }
    try {
      return raw
          .map((item) => StorefrontSummary.fromJson(
              Map<String, dynamic>.from(item as Map)))
          .toList(growable: false);
    } on FormatException {
      throw const Fin08ApiError('قائمة متاجر غير صالحة من الخادم.',
          code: 'invalid_response');
    } on TypeError {
      throw const Fin08ApiError('قائمة متاجر غير صالحة من الخادم.',
          code: 'invalid_response');
    }
  }

  @override
  Future<StorefrontRecord> customerPublicStorefront(String merchantId) async =>
      _parseStorefront(await _request(
          'GET', 'v1/customer/stores/${Uri.encodeComponent(merchantId)}'));

  @override
  Future<BookingSettingsRecord> merchantBookingSettings() async {
    final data = await _request('GET', 'v1/merchant/booking-settings');
    try {
      return BookingSettingsRecord.fromJson(data);
    } on FormatException {
      throw const Fin08ApiError('إعدادات حجز غير صالحة من الخادم.',
          code: 'invalid_response');
    }
  }

  @override
  Future<BookingSettingsRecord> customerMerchantBookingSettings(
      String merchantId) async {
    final data = await _request('GET',
        'v1/customer/merchants/${Uri.encodeComponent(merchantId)}/booking-settings');
    try {
      return BookingSettingsRecord.fromJson(data);
    } on FormatException {
      throw const Fin08ApiError('إعدادات حجز غير صالحة من الخادم.',
          code: 'invalid_response');
    }
  }

  @override
  Future<BookingSettingsRecord> updateMerchantBookingSettings({
    required bool enabled,
    required bool allDay,
    required int opensAtMinute,
    required int closesAtMinute,
  }) async {
    final data = await _request('POST', 'v1/merchant/booking-settings', body: {
      'enabled': enabled,
      'all_day': allDay,
      'opens_at_minute': opensAtMinute,
      'closes_at_minute': closesAtMinute,
    });
    try {
      return BookingSettingsRecord.fromJson(data);
    } on FormatException {
      throw const Fin08ApiError('إعدادات حجز غير صالحة من الخادم.',
          code: 'invalid_response');
    }
  }

  @override
  Future<Fin08Page<InboxNotice>> notificationInbox({String? cursor}) async {
    final data = await _request('GET', 'v1/notifications/inbox',
        query: _pagination(cursor, 30));
    final items = data['items'];
    final next = data['next_cursor'];
    if (data['scope'] != 'notification_inbox' ||
        items is! List || items.length > 30 ||
        (next != null && (next is! String || next.isEmpty || next == cursor))) {
      throw const Fin08ApiError('رد التنبيهات غير صالح من الخادم.',
          code: 'invalid_response');
    }
    try {
      final notices = items.map((row) {
        if (row is! Map<String, dynamic>) {
          throw const FormatException('Invalid inbox notice');
        }
        return InboxNotice.fromJson(row);
      }).toList(growable: false);
      return Fin08Page(notices, next as String?);
    } on FormatException {
      throw const Fin08ApiError('رد التنبيهات غير صالح من الخادم.',
          code: 'invalid_response');
    }
  }

  @override
  Future<List<BookingArrival>> bookingArrivals(ParticipantRole role) async {
    final data = await _request('GET', 'v1/${role.name}/booking-arrivals');
    final items = data['items'];
    if (data['scope'] != 'booking_arrivals' || items is! List || items.length > 50) {
      throw const Fin08ApiError('رد حجوزات غير صالح من الخادم.',
          code: 'invalid_response');
    }
    try {
      return items.map((row) {
        if (row is! Map<String, dynamic>) {
          throw const FormatException('Invalid booking arrival');
        }
        return BookingArrival.fromJson(row);
      }).toList(growable: false);
    } on FormatException {
      throw const Fin08ApiError('رد حجوزات غير صالح من الخادم.',
          code: 'invalid_response');
    }
  }

  @override
  Future<BookingPage> merchantBookings({
    required String day,
    String? status,
    String? cursor,
    int limit = 50,
  }) async =>
      _parseBookingPage(await _request('GET', 'v1/merchant/bookings', query: {
        'day': day,
        ..._pagination(cursor, limit),
        if (status != null && status.isNotEmpty) 'status': status,
      }));

  @override
  Future<BookingRecord> createMerchantBooking({
    required String customerId,
    required String item,
    required int bundles,
    required String bookingDay,
    required String pickupTime,
    required String idempotencyKey,
    String? note,
    String? unitPrice,
    CurrencyCode currency = CurrencyCode.yer,
    String settlement = 'unknown',
  }) async =>
      _parseBooking(await _request('POST', 'v1/merchant/bookings',
          idempotencyKey: idempotencyKey,
          body: {
            'customer_id': customerId,
            'item': item,
            'bundles': bundles,
            'booking_day': bookingDay,
            'pickup_time': pickupTime,
            'currency': currency.name.toUpperCase(),
            'settlement': settlement,
            if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
            if (unitPrice != null && unitPrice.trim().isNotEmpty)
              'unit_price': unitPrice.trim(),
          }));

  @override
  Future<BookingRecord> updateMerchantBookingStatus(
          String bookingId, String status) async =>
      _parseBooking(await _request('POST',
          'v1/merchant/bookings/${Uri.encodeComponent(bookingId)}/status',
          body: {'status': status}));

  @override
  Future<BookingPage> customerBookings(
          {String? status, String? cursor, int limit = 50}) async =>
      _parseBookingPage(await _request('GET', 'v1/customer/bookings', query: {
        ..._pagination(cursor, limit),
        if (status != null && status.isNotEmpty) 'status': status,
      }));

  @override
  Future<BookingRecord> createCustomerBooking({
    required String merchantId,
    required String item,
    required int bundles,
    required String bookingDay,
    required String pickupTime,
    required String idempotencyKey,
    String? note,
    String? unitPrice,
    CurrencyCode currency = CurrencyCode.yer,
    String settlement = 'unknown',
  }) async =>
      _parseBooking(await _request('POST', 'v1/customer/bookings',
          idempotencyKey: idempotencyKey,
          body: {
            'merchant_id': merchantId,
            'item': item,
            'bundles': bundles,
            'booking_day': bookingDay,
            'pickup_time': pickupTime,
            'currency': currency.name.toUpperCase(),
            'settlement': settlement,
            if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
            if (unitPrice != null && unitPrice.trim().isNotEmpty)
              'unit_price': unitPrice.trim(),
          }));

  @override
  Future<List<BookingRecord>> modifyBookings(
    MerchantBookingAction action,
    List<String> bookingIds, {
    Map<String,String> unitPrices = const {},
  }) async {
    final result = _parseBookingPage(await _request(
      'POST', 'v1/merchant/bookings/batch', body: {
        'action': action.name,
        'booking_ids': bookingIds,
        if (action == MerchantBookingAction.debt) 'confirm_unpaid': true,
        if (unitPrices.isNotEmpty) 'unit_prices': unitPrices,
      },
    ));
    final ids = result.items.map((b) => b.id).toSet();
    if (result.items.length != bookingIds.length ||
        ids.length != bookingIds.length || !ids.containsAll(bookingIds) ||
        result.items.any((b) => switch (action) {
          MerchantBookingAction.approve => b.status != 'confirmed',
          MerchantBookingAction.deliver => b.status != 'collected',
          MerchantBookingAction.debt => b.debtStatus == null,
        })) {
      throw const Fin08ApiError('لم يؤكد الخادم الإجراء لكل الحجوزات المحددة.',
        code: 'invalid_response');
    }
    return result.items;
  }

  @override
  Future<BookingRecord> confirmCustomerBooking(String bookingId, int bundles) async {
    final row = _parseBooking(await _request('POST',
      'v1/customer/bookings/${Uri.encodeComponent(bookingId)}/confirm',
      body: {'bundles': bundles}));
    if (row.id != bookingId || row.bundles != bundles || row.status != 'confirmed') {
      throw const Fin08ApiError('لم يؤكد الخادم اعتماد الحجز.',code:'invalid_response');
    }
    return row;
  }

  @override
  Future<BookingRecord> cancelCustomerBooking(String bookingId) async =>
      _parseBooking(await _request('POST',
          'v1/customer/bookings/${Uri.encodeComponent(bookingId)}/cancel',
          body: {}));
}
