import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/fin08_merchant_projection.dart';
import 'package:qat_link/services/fin13_ledger_gateway.dart';
import 'package:qat_link/services/movement_calculator.dart';

class _FakeClaimsGateway
    implements Fin08ClaimsGateway, Fin08MerchantRelationshipsGateway {
  _FakeClaimsGateway({
    required this.contacts,
    this.relationships = const [],
    this.claims = const {},
  });

  final List<Fin08MerchantContact> contacts;
  final List<Fin08MerchantRelationship> relationships;
  final Map<String, List<Fin08MerchantClaim>> claims;
  final List<String> requestedClaimContacts = [];

  @override
  Future<Fin08Page<Fin08MerchantContact>> merchantContacts({
    String? cursor,
    int limit = 50,
    String? search,
  }) async =>
      Fin08Page(contacts, null);

  @override
  Future<Fin08Page<Fin08MerchantRelationship>> merchantRelationships({
    String? cursor,
    int limit = 50,
  }) async =>
      Fin08Page(relationships, null);

  @override
  Future<Fin08Page<Fin08MerchantClaim>> merchantClaims(
    String contactId, {
    String? cursor,
    int limit = 50,
    String? search,
    MovementType? type,
    CurrencyCode? currency,
    String? from,
    String? to,
    String sort = 'newest',
  }) async {
    requestedClaimContacts.add(contactId);
    return Fin08Page(claims[contactId] ?? const [], null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeLedger implements Fin13LedgerGateway {
  _FakeLedger(this.operationsByRelationship);

  final Map<String, List<Fin13Operation>> operationsByRelationship;
  final List<String> requestedRelationships = [];

  @override
  Future<Fin13Page> operations(
    String relationship, {
    String? cursor,
    int limit = 50,
  }) async {
    requestedRelationships.add(relationship);
    return Fin13Page(
      operationsByRelationship[relationship] ?? const [],
      null,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Fin08MerchantContact _contact(String id, String name, {String? phone}) =>
    Fin08MerchantContact(
      id: id,
      name: name,
      phone: phone ?? '+967777000000',
      createdAt: DateTime.utc(2026, 11, 1),
    );

Fin08MerchantClaim _claim(
  String id,
  String contactId,
  String amount, {
  MovementType type = MovementType.debt,
  Fin08Stage stage = Fin08Stage.outsideApp,
  CurrencyCode currency = CurrencyCode.yer,
}) =>
    Fin08MerchantClaim(
      id: id,
      contactId: contactId,
      amount: Decimal.parse(amount),
      currency: currency,
      createdAt: DateTime.utc(2026, 11, 10),
      stage: stage,
      type: type,
    );

Fin13Operation _operation(
  String id,
  String amount, {
  MovementType type = MovementType.debt,
  String status = 'approved',
  CurrencyCode currency = CurrencyCode.yer,
  String createdByRole = 'merchant',
  bool amendmentPending = false,
}) =>
    Fin13Operation(
      id,
      type,
      Decimal.parse(amount),
      currency,
      status,
      'account-one',
      createdByRole,
      DateTime.utc(2026, 11, 12),
      'manual',
      null,
      null,
      amendmentPending: amendmentPending,
    );

void main() {
  test('unlinked contacts and private claims never become approved money',
      () async {
    final gateway = _FakeClaimsGateway(
      contacts: [_contact('c1', 'علي')],
      claims: {
        'c1': [
          _claim('d1', 'c1', '500', currency: CurrencyCode.sar),
          _claim('p1', 'c1', '100',
              type: MovementType.payment, currency: CurrencyCode.sar),
        ],
      },
    );
    final projection = await Fin08MerchantProjectionLoader(
      merchantId: 'm1',
      claimsGateway: gateway,
      relationshipsGateway: gateway,
    ).load();

    expect(projection.customers.single.name, 'علي');
    expect(projection.relationships, isEmpty);
    expect(projection.movements, hasLength(2));
    expect(
      projection.movements.every((m) => m.status == MovementStatus.pending),
      true,
    );
    expect(projection.contacts.single.id, 'c1');
    expect(projection.pendingDebts.single.amount, Decimal.parse('500'));
    expect(projection.pendingPayments.single.amount, Decimal.parse('100'));
    expect(projection.verifiedCustomerMatches, isEmpty);
  });

  test(
      'pending relationship keeps its claims private and marks a verified link',
      () async {
    final gateway = _FakeClaimsGateway(
      contacts: [_contact('c1', 'سالم')],
      relationships: [
        Fin08MerchantRelationship(
          id: 'r1',
          contactId: 'c1',
          contactName: 'سالم',
          status: 'pending',
          createdAt: DateTime.utc(2026, 11, 2),
        ),
      ],
      claims: {
        'c1': [_claim('d1', 'c1', '250', stage: Fin08Stage.awaitingReview)],
      },
    );
    final projection = await Fin08MerchantProjectionLoader(
      merchantId: 'm1',
      claimsGateway: gateway,
      relationshipsGateway: gateway,
    ).load();

    expect(projection.relationships.single.status, RelationshipStatus.pending);
    expect(projection.pendingDebts.single.id, 'd1');
    expect(projection.verifiedCustomerMatches.single.contactId, 'c1');
    expect(projection.verifiedCustomerMatches.single.customerId, 'c1');
    expect(projection.movements.single.status, MovementStatus.pending);
    expect(projection.movements.single.id, 'fin08-claim:d1');
  });

  test('customer-requested pending relationship keeps its requester role',
      () async {
    final gateway = _FakeClaimsGateway(
      contacts: [_contact('c1', 'سالم')],
      relationships: [
        Fin08MerchantRelationship(
          id: 'r1',
          contactId: 'c1',
          contactName: 'سالم',
          status: 'pending',
          createdAt: DateTime.utc(2026, 11, 2),
          createdByRole: ParticipantRole.customer,
        ),
      ],
    );
    final projection = await Fin08MerchantProjectionLoader(
      merchantId: 'm1',
      claimsGateway: gateway,
      relationshipsGateway: gateway,
    ).load();

    expect(projection.relationships.single.createdByRole,
        ParticipantRole.customer);
    expect(projection.relationships.single.createdBy, 'c1');
    expect(projection.relationships.single.status, RelationshipStatus.pending);
  });

  test('approved relationship uses FIN13 ledger and never reloads its claims',
      () async {
    final gateway = _FakeClaimsGateway(
      contacts: [_contact('c1', 'أحمد')],
      relationships: [
        Fin08MerchantRelationship(
          id: 'r1',
          contactId: 'c1',
          contactName: 'أحمد',
          status: 'approved',
          createdAt: DateTime.utc(2026, 11, 2),
        ),
      ],
      claims: {
        'c1': [_claim('d1', 'c1', '999')],
      },
    );
    final ledger = _FakeLedger({
      'r1': [
        _operation('op-debt', '500',
            currency: CurrencyCode.sar, createdByRole: 'customer'),
        _operation('op-payment', '50',
            type: MovementType.payment,
            status: 'pending',
            currency: CurrencyCode.sar),
      ],
    });
    final projection = await Fin08MerchantProjectionLoader(
      merchantId: 'm1',
      claimsGateway: gateway,
      relationshipsGateway: gateway,
      ledgerGateway: ledger,
    ).load();

    expect(gateway.requestedClaimContacts, isEmpty);
    expect(ledger.requestedRelationships, ['r1']);
    expect(projection.relationships.single.status, RelationshipStatus.approved);
    expect(projection.pendingDebts, isEmpty);
    expect(projection.pendingPayments, isEmpty);
    expect(
      MovementCalculator.approvedDebts(
        projection.movements,
        currency: CurrencyCode.sar,
      ),
      Decimal.parse('500'),
    );
    expect(
      MovementCalculator.pendingTotal(
        projection.movements,
        currency: CurrencyCode.sar,
      ),
      Decimal.parse('50'),
    );
  });

  test('approved pre-registration claim becomes an approved projection row',
      () async {
    final gateway = _FakeClaimsGateway(
      contacts: [_contact('c1', 'ناصر')],
      claims: {
        'c1': [
          _claim('d1', 'c1', '700',
              stage: Fin08Stage.approved, currency: CurrencyCode.sar),
        ],
      },
    );
    final projection = await Fin08MerchantProjectionLoader(
      merchantId: 'm1',
      claimsGateway: gateway,
      relationshipsGateway: gateway,
    ).load();

    expect(projection.pendingDebts, isEmpty);
    expect(projection.contacts, isEmpty);
    expect(projection.movements.single.status, MovementStatus.approved);
    expect(
      projection.relationships.single.status,
      RelationshipStatus.approved,
    );
    expect(
      MovementCalculator.approvedDebts(
        projection.movements,
        currency: CurrencyCode.sar,
      ),
      Decimal.parse('700'),
    );
  });

  test('amendment-pending claim appears as a pending movement', () async {
    final gateway = _FakeClaimsGateway(
      contacts: [_contact('c1', 'هدى')],
      claims: {
        'c1': [
          _claim('d1', 'c1', '150', stage: Fin08Stage.amendmentPending),
        ],
      },
    );
    final projection = await Fin08MerchantProjectionLoader(
      merchantId: 'm1',
      claimsGateway: gateway,
      relationshipsGateway: gateway,
    ).load();

    expect(projection.movements.single.status, MovementStatus.pending);
    expect(projection.movements.single.id, 'fin08-claim:d1');
    expect(projection.pendingDebts, isEmpty);
  });

  test('rejected and superseded claims stay visible without private totals',
      () async {
    final gateway = _FakeClaimsGateway(
      contacts: [_contact('c1', 'هدى')],
      claims: {
        'c1': [
          _claim('d1', 'c1', '100', stage: Fin08Stage.rejected),
          _claim('d2', 'c1', '200', stage: Fin08Stage.superseded),
          _claim('d3', 'c1', '300', stage: Fin08Stage.acceptedAwaitingPosting),
        ],
      },
    );
    final projection = await Fin08MerchantProjectionLoader(
      merchantId: 'm1',
      claimsGateway: gateway,
      relationshipsGateway: gateway,
    ).load();

    expect(
      projection.movements.map((m) => m.status),
      [
        MovementStatus.rejected,
        MovementStatus.cancelled,
        MovementStatus.pending,
      ],
    );
    expect(projection.pendingDebts.single.id, 'd3');
    expect(projection.pendingDebts.single.amount, Decimal.parse('300'));
    expect(
      MovementCalculator.pendingTotal(
        projection.movements,
        currency: CurrencyCode.yer,
      ),
      Decimal.parse('300'),
    );
    expect(
      MovementCalculator.approvedDebts(
        projection.movements,
        currency: CurrencyCode.yer,
      ),
      Decimal.zero,
    );
  });
}
