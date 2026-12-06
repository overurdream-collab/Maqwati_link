import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/fin08_customer_projection.dart';
import 'package:qat_link/services/fin13_ledger_gateway.dart';

class _FakeClaimsGateway implements Fin08ClaimsGateway {
  _FakeClaimsGateway({
    this.relationships = const [],
    this.claims = const [],
  });

  final List<Fin08CustomerRelationship> relationships;
  final List<Fin08PreviousClaim> claims;
  final List<String?> relationshipCursors = [];
  final List<String?> claimCursors = [];

  @override
  Future<Fin08Page<Fin08CustomerRelationship>> customerRelationships({
    String? cursor,
    int limit = 50,
  }) async {
    relationshipCursors.add(cursor);
    return Fin08Page(relationships, null);
  }

  @override
  Future<Fin08Page<Fin08PreviousClaim>> customerPreviousClaims({
    String? cursor,
    int limit = 50,
  }) async {
    claimCursors.add(cursor);
    return Fin08Page(claims, null);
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

Fin08CustomerRelationship _relationship(
  String id,
  String merchantId,
  String merchantName,
  String status,
) =>
    Fin08CustomerRelationship(
      id: id,
      merchantId: merchantId,
      merchantName: merchantName,
      status: status,
      createdAt: DateTime.utc(2026, 11, 20),
    );

Fin08PreviousClaim _claim(
  String id,
  String merchantId,
  String merchantName,
  String amount, {
  Fin08Stage stage = Fin08Stage.awaitingReview,
  MovementType type = MovementType.debt,
}) =>
    Fin08PreviousClaim(
      id: id,
      merchantId: merchantId,
      merchantName: merchantName,
      amount: Decimal.parse(amount),
      currency: CurrencyCode.yer,
      createdAt: DateTime.utc(2026, 11, 21),
      stage: stage,
      type: type,
    );

Fin13Operation _operation(
  String id,
  String amount, {
  MovementType type = MovementType.debt,
  String status = 'approved',
  String createdByRole = 'merchant',
  bool amendmentPending = false,
}) =>
    Fin13Operation(
      id,
      type,
      Decimal.parse(amount),
      CurrencyCode.yer,
      status,
      'account-one',
      createdByRole,
      DateTime.utc(2026, 11, 22),
      'manual',
      null,
      null,
      amendmentPending: amendmentPending,
    );

void main() {
  test('customer projection keeps every lifecycle state and both money sources',
      () async {
    final gateway = _FakeClaimsGateway(
      relationships: [
        _relationship('r1', 'm1', 'تاجر أ', 'approved'),
        _relationship('r2', 'm2', 'تاجر ب', 'pending'),
      ],
      claims: [
        _claim('c1', 'm1', 'تاجر أ', '120'),
        _claim('c2', 'm3', 'تاجر ج', '70',
            stage: Fin08Stage.acceptedAwaitingRelationship),
        _claim('c3', 'm1', 'تاجر أ', '30', stage: Fin08Stage.approved),
      ],
    );
    final ledger = _FakeLedger({
      'r1': [
        _operation('op-pending', '400', status: 'pending'),
        _operation('op-approved', '100',
            type: MovementType.payment, status: 'approved'),
        _operation('op-rejected', '50', status: 'rejected'),
        _operation('op-superseded', '30', status: 'superseded'),
        _operation('op-amendment', '20', amendmentPending: true),
      ],
      'r2': const [],
    });

    final projection = await Fin08CustomerProjectionLoader(
      customerId: 'customer-1',
      claimsGateway: gateway,
      ledgerGateway: ledger,
    ).load();

    expect(projection.relationshipCount, 2);
    expect(projection.operationCount, 5);
    expect(projection.previousClaimCount, 3);
    expect(projection.relationships.map((r) => r.status), [
      RelationshipStatus.approved,
      RelationshipStatus.pending,
    ]);
    expect(projection.merchantNames, {
      'm1': 'تاجر أ',
      'm2': 'تاجر ب',
      'm3': 'تاجر ج',
    });
    expect(ledger.requestedRelationships, ['r1', 'r2']);

    final byId = {
      for (final movement in projection.movements) movement.id: movement
    };
    expect(byId['fin13:r1:op-pending']!.status, MovementStatus.pending);
    expect(byId['fin13:r1:op-approved']!.status, MovementStatus.approved);
    expect(byId['fin13:r1:op-rejected']!.status, MovementStatus.rejected);
    expect(byId['fin13:r1:op-superseded']!.status, MovementStatus.cancelled);
    expect(byId['fin13:r1:op-amendment']!.status, MovementStatus.pending);
    expect(
        byId['fin13:r1:op-pending']!.createdByRole, ParticipantRole.merchant);

    final awaitingReview = byId['fin08-claim:c1']!;
    expect(awaitingReview.status, MovementStatus.pending);
    expect(awaitingReview.createdByRole, ParticipantRole.merchant,
        reason: 'Only the first untouched claim stage waits for the customer.');

    final accepted = byId['fin08-claim:c2']!;
    expect(accepted.status, MovementStatus.pending);
    expect(accepted.createdByRole, ParticipantRole.customer,
        reason:
            'An accepted claim is waiting for the relationship/posting, not the customer.');

    final approvedClaim = byId['fin08-claim:c3']!;
    expect(approvedClaim.status, MovementStatus.approved);
    expect(approvedClaim.createdByRole, ParticipantRole.merchant);
  });

  test('fails closed when relationships exist without a ledger gateway',
      () async {
    final gateway = _FakeClaimsGateway(
      relationships: [_relationship('r1', 'm1', 'تاجر أ', 'approved')],
    );

    await expectLater(
      Fin08CustomerProjectionLoader(
        customerId: 'customer-1',
        claimsGateway: gateway,
      ).load(),
      throwsA(isA<Fin08ApiError>()),
    );
  });

  test('rejects a blank customer identity before reading anything', () async {
    final gateway = _FakeClaimsGateway();

    await expectLater(
      Fin08CustomerProjectionLoader(
        customerId: '  ',
        claimsGateway: gateway,
      ).load(),
      throwsA(isA<Fin08ApiError>()),
    );
    expect(gateway.relationshipCursors, isEmpty);
    expect(gateway.claimCursors, isEmpty);
  });
}
