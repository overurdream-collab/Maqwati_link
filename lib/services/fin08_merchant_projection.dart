import '../models/app_models.dart';
import '../models/merchant_pending_models.dart';
import 'fin08_api_client.dart';
import 'fin13_ledger_gateway.dart';

/// A complete, read-only snapshot assembled from authenticated FIN-08 and
/// FIN-13 reads. No local or demo financial data is mixed in.
class Fin08MerchantProjection {
  const Fin08MerchantProjection({
    required this.customers,
    required this.relationships,
    required this.movements,
    required this.contacts,
    required this.pendingDebts,
    required this.pendingPayments,
    required this.verifiedCustomerMatches,
    required this.verifiedTransferredClaimIds,
    required this.loadedAt,
    required this.contactCount,
    required this.claimCount,
    required this.ledgerOperationCount,
  });

  final List<CustomerModel> customers;
  final List<RelationshipModel> relationships;
  final List<MovementModel> movements;
  final List<MerchantPendingContact> contacts;
  final List<MerchantPendingDebt> pendingDebts;
  final List<MerchantPendingPayment> pendingPayments;
  final List<VerifiedCustomerContactMatch> verifiedCustomerMatches;
  final Set<String> verifiedTransferredClaimIds;
  final DateTime loadedAt;
  final int contactCount;
  final int claimCount;
  final int ledgerOperationCount;
}

/// Builds the premium merchant read model without issuing any write.
///
/// Approved merchant/customer relationships are read from the FIN-13 ledger.
/// FIN-08 claims remain visible in the movement history with their own stage
/// (pending/rejected/cancelled); approved claims are projected as money only
/// where no approved ledger relationship exists, so approved money is never
/// counted twice.
class Fin08MerchantProjectionLoader {
  Fin08MerchantProjectionLoader({
    required this.merchantId,
    required this.claimsGateway,
    this.relationshipsGateway,
    this.ledgerGateway,
    this.pageSize = 50,
    this.maxPages = 1000,
  });

  final String merchantId;
  final Fin08ClaimsGateway claimsGateway;
  final Fin08MerchantRelationshipsGateway? relationshipsGateway;
  final Fin13LedgerGateway? ledgerGateway;
  final int pageSize;
  final int maxPages;

  Future<Fin08MerchantProjection> load() async {
    if (merchantId.trim().isEmpty) {
      throw const Fin08ApiError('هوية التاجر غير مؤكدة. لم تُعرض أي بيانات.');
    }

    final contacts = await _collect(
      (cursor) => claimsGateway.merchantContacts(
        cursor: cursor,
        limit: pageSize,
      ),
    );
    final remoteRelationships = relationshipsGateway == null
        ? const <Fin08MerchantRelationship>[]
        : await _collect(
            (cursor) => relationshipsGateway!.merchantRelationships(
              cursor: cursor,
              limit: pageSize,
            ),
          );

    final contactById = {
      for (final contact in contacts) contact.id: contact,
    };
    final relationshipByContact = <String, Fin08MerchantRelationship>{};
    for (final relationship in remoteRelationships) {
      final current = relationshipByContact[relationship.contactId];
      if (current == null ||
          _relationshipRank(relationship.status) >
              _relationshipRank(current.status) ||
          (relationship.status == current.status &&
              relationship.createdAt.isAfter(current.createdAt))) {
        relationshipByContact[relationship.contactId] = relationship;
      }
    }

    final ledgerOperations = <String, List<Fin13Operation>>{};
    final approvedRelationships = relationshipByContact.values
        .where((relationship) => relationship.status == 'approved')
        .toList(growable: false);
    if (approvedRelationships.isNotEmpty && ledgerGateway == null) {
      throw const Fin08ApiError(
        'قراءة القيود المالية غير مهيأة. لم تُعرض بيانات جزئية.',
        code: 'no_session',
      );
    }
    if (ledgerGateway != null) {
      for (final relationship in approvedRelationships) {
        ledgerOperations[relationship.id] =
            await _collectOperations(relationship.id);
      }
    }

    final claimContacts = <String>{
      for (final contact in contacts)
        if (relationshipByContact[contact.id]?.status != 'approved') contact.id,
      for (final relationship in relationshipByContact.values)
        if (relationship.status != 'approved') relationship.contactId,
    };
    final claimsByContact = <String, List<Fin08MerchantClaim>>{};
    for (final contactId in claimContacts) {
      claimsByContact[contactId] = await _collect(
        (cursor) => claimsGateway.merchantClaims(
          contactId,
          cursor: cursor,
          limit: pageSize,
        ),
      );
    }

    final customers = <CustomerModel>[];
    final relationships = <RelationshipModel>[];
    final movements = <MovementModel>[];
    final privateContacts = <MerchantPendingContact>[];
    final pendingDebts = <MerchantPendingDebt>[];
    final pendingPayments = <MerchantPendingPayment>[];
    final verifiedMatches = <VerifiedCustomerContactMatch>[];

    final relationshipContacts = <String>{
      ...contactById.keys,
      ...relationshipByContact.keys,
    };

    for (final contactId in relationshipContacts) {
      final contact = contactById[contactId];
      final remoteRelationship = relationshipByContact[contactId];
      final claims = claimsByContact[contactId] ?? const <Fin08MerchantClaim>[];
      final operations = remoteRelationship == null
          ? const <Fin13Operation>[]
          : ledgerOperations[remoteRelationship.id] ?? const <Fin13Operation>[];

      if (remoteRelationship != null) {
        relationships.add(
          RelationshipModel(
            id: remoteRelationship.id,
            merchantId: merchantId,
            customerId: contactId,
            createdBy:
                remoteRelationship.createdByRole == ParticipantRole.customer
                    ? contactId
                    : merchantId,
            createdByRole: remoteRelationship.createdByRole,
            createdAt: remoteRelationship.createdAt,
            approvals: const [],
            statusOverride: _relationshipStatus(remoteRelationship.status),
            updatedAt: remoteRelationship.decidedAt,
          ),
        );
      }

      final approvedClaims = claims
          .where((claim) => claim.stage == Fin08Stage.approved)
          .toList(growable: false);
      final hasApprovedLedger = remoteRelationship?.status == 'approved';
      final syntheticApprovedId =
          !hasApprovedLedger && approvedClaims.isNotEmpty
              ? 'fin08-approved-claims:$contactId'
              : null;
      if (syntheticApprovedId != null) {
        relationships.add(
          RelationshipModel(
            id: syntheticApprovedId,
            merchantId: merchantId,
            customerId: contactId,
            createdBy: merchantId,
            createdByRole: ParticipantRole.merchant,
            createdAt: approvedClaims
                .map((claim) => claim.createdAt)
                .reduce((a, b) => a.isBefore(b) ? a : b),
            approvals: const [],
            statusOverride: RelationshipStatus.approved,
          ),
        );
      }

      for (final claim in claims) {
        final status = _claimMovementStatus(claim.stage);
        if (status == MovementStatus.approved && hasApprovedLedger) continue;
        final relationshipId = status == MovementStatus.approved
            ? syntheticApprovedId!
            : claim.relationshipId ??
                remoteRelationship?.id ??
                'fin08-claim:${claim.id}';
        movements.add(
          MovementModel(
            id: 'fin08-claim:${claim.id}',
            relationshipId: relationshipId,
            customerId: contactId,
            merchantId: merchantId,
            amount: claim.amount,
            currency: claim.currency,
            type: claim.type,
            createdBy: merchantId,
            createdByRole: ParticipantRole.merchant,
            createdAt: claim.createdAt,
            approvals: const [],
            description: claim.description,
            statusOverride: status,
          ),
        );
      }

      if (!hasApprovedLedger) {
        final privateClaims = claims
            .where((claim) => _isPrivateClaim(claim.stage))
            .toList(growable: false);
        for (final claim in privateClaims) {
          if (claim.type == MovementType.payment) {
            pendingPayments.add(
              MerchantPendingPayment(
                id: claim.id,
                merchantId: merchantId,
                contactId: contactId,
                amount: claim.amount,
                currency: claim.currency,
                createdAt: claim.createdAt,
                description: claim.description,
              ),
            );
          } else {
            pendingDebts.add(
              MerchantPendingDebt(
                id: claim.id,
                merchantId: merchantId,
                contactId: contactId,
                amount: claim.amount,
                currency: claim.currency,
                createdAt: claim.createdAt,
                description: claim.description,
              ),
            );
          }
        }

        if (privateClaims.isNotEmpty &&
            remoteRelationship != null &&
            remoteRelationship.status != 'rejected') {
          verifiedMatches.add(
            VerifiedCustomerContactMatch(
              merchantId: merchantId,
              contactId: contactId,
              customerId: contactId,
              verifiedAt: remoteRelationship.createdAt,
            ),
          );
        }

        final shouldShowPrivateContact = contact != null &&
            (privateClaims.isNotEmpty ||
                (remoteRelationship == null && approvedClaims.isEmpty));
        if (shouldShowPrivateContact) {
          privateContacts.add(
            MerchantPendingContact(
              id: contact.id,
              merchantId: merchantId,
              name: contact.name,
              phone: contact.phone,
              createdAt: contact.createdAt,
            ),
          );
        }
      }

      for (final operation in operations) {
        final statusOverride = _movementStatus(operation);
        if (statusOverride == null) continue;
        movements.add(
          MovementModel(
            id: 'fin13:${remoteRelationship!.id}:${operation.id}',
            relationshipId: remoteRelationship.id,
            customerId: contactId,
            merchantId: merchantId,
            amount: operation.amount,
            currency: operation.currency,
            type: operation.type,
            createdBy: operation.createdBy,
            createdByRole: _participantRole(operation.createdByRole),
            createdAt: operation.createdAt,
            approvals: const [],
            description: operation.description,
            statusOverride: statusOverride,
          ),
        );
      }

      final allClaimCurrencies = claims.map((claim) => claim.currency).toList();
      final operationCurrencies =
          operations.map((operation) => operation.currency).toList();
      final primaryCurrency = allClaimCurrencies.isNotEmpty
          ? allClaimCurrencies.first
          : operationCurrencies.isNotEmpty
              ? operationCurrencies.first
              : CurrencyCode.yer;

      final decidedAt = remoteRelationship?.decidedAt;
      final dates = <DateTime>[
        if (contact != null) contact.createdAt,
        if (remoteRelationship != null) remoteRelationship.createdAt,
        if (decidedAt != null) decidedAt,
        ...claims.map((claim) => claim.createdAt),
        ...operations.map((operation) => operation.createdAt),
      ];
      final createdAt = dates.isEmpty
          ? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)
          : dates.reduce((a, b) => a.isBefore(b) ? a : b);
      final updatedAt = dates.isEmpty
          ? createdAt
          : dates.reduce((a, b) => a.isAfter(b) ? a : b);

      customers.add(
        CustomerModel(
          id: contactId,
          name: contact?.name ?? remoteRelationship?.contactName ?? 'عميل',
          phone: contact?.phone ?? '',
          primaryCurrency: primaryCurrency,
          createdAt: createdAt,
          updatedAt: updatedAt,
          profileData: const {'source': 'fin08_server'},
        ),
      );
    }

    return Fin08MerchantProjection(
      customers: List.unmodifiable(customers),
      relationships: List.unmodifiable(relationships),
      movements: List.unmodifiable(movements),
      contacts: List.unmodifiable(privateContacts),
      pendingDebts: List.unmodifiable(pendingDebts),
      pendingPayments: List.unmodifiable(pendingPayments),
      verifiedCustomerMatches: List.unmodifiable(verifiedMatches),
      verifiedTransferredClaimIds: const <String>{},
      loadedAt: DateTime.now(),
      contactCount: contacts.length,
      claimCount: claimsByContact.values.fold<int>(
        0,
        (total, rows) => total + rows.length,
      ),
      ledgerOperationCount: ledgerOperations.values.fold<int>(
        0,
        (total, rows) => total + rows.length,
      ),
    );
  }

  Future<List<T>> _collect<T>(
    Future<Fin08Page<T>> Function(String? cursor) fetch,
  ) async {
    final rows = <T>[];
    final seenCursors = <String>{};
    String? cursor;
    for (var page = 0; page < maxPages; page++) {
      final result = await fetch(cursor);
      rows.addAll(result.items);
      final next = result.nextCursor;
      if (next == null) return List.unmodifiable(rows);
      if (next.isEmpty || !seenCursors.add(next)) {
        throw const Fin08ApiError(
          'توقفت قراءة البيانات لأن الخادم أعاد مؤشر صفحات غير صالح.',
          code: 'invalid_response',
        );
      }
      cursor = next;
    }
    throw const Fin08ApiError(
      'تعذر إكمال قراءة البيانات من الخادم. لم تُعرض نتيجة جزئية.',
      code: 'invalid_response',
    );
  }

  Future<List<Fin13Operation>> _collectOperations(String relationshipId) async {
    final gateway = ledgerGateway;
    if (gateway == null) return const [];
    final rows = <Fin13Operation>[];
    final seenCursors = <String>{};
    String? cursor;
    for (var page = 0; page < maxPages; page++) {
      final result = await gateway.operations(
        relationshipId,
        cursor: cursor,
        limit: pageSize,
      );
      rows.addAll(result.items);
      final next = result.nextCursor;
      if (next == null) return List.unmodifiable(rows);
      if (next.isEmpty || !seenCursors.add(next)) {
        throw const Fin08ApiError(
          'توقفت قراءة القيود المالية لأن الخادم أعاد مؤشر صفحات غير صالح.',
          code: 'invalid_response',
        );
      }
      cursor = next;
    }
    throw const Fin08ApiError(
      'تعذر إكمال قراءة القيود المالية من الخادم. لم تُعرض نتيجة جزئية.',
      code: 'invalid_response',
    );
  }

  static int _relationshipRank(String status) => switch (status) {
        'approved' => 3,
        'pending' => 2,
        'rejected' => 1,
        _ => 0,
      };

  static RelationshipStatus _relationshipStatus(String status) =>
      switch (status) {
        'approved' => RelationshipStatus.approved,
        'pending' => RelationshipStatus.pending,
        'rejected' => RelationshipStatus.rejected,
        _ => throw const Fin08ApiError(
            'حالة علاقة غير معروفة من الخادم.',
            code: 'invalid_response',
          ),
      };

  static bool _isPrivateClaim(Fin08Stage stage) => switch (stage) {
        Fin08Stage.outsideApp ||
        Fin08Stage.awaitingReview ||
        Fin08Stage.acceptedAwaitingRelationship ||
        Fin08Stage.acceptedAwaitingPosting =>
          true,
        Fin08Stage.rejected ||
        Fin08Stage.approved ||
        Fin08Stage.amendmentPending ||
        Fin08Stage.superseded =>
          false,
      };

  static MovementStatus _claimMovementStatus(Fin08Stage stage) =>
      switch (stage) {
        Fin08Stage.outsideApp ||
        Fin08Stage.awaitingReview ||
        Fin08Stage.acceptedAwaitingRelationship ||
        Fin08Stage.acceptedAwaitingPosting ||
        Fin08Stage.amendmentPending =>
          MovementStatus.pending,
        Fin08Stage.approved => MovementStatus.approved,
        Fin08Stage.rejected => MovementStatus.rejected,
        Fin08Stage.superseded => MovementStatus.cancelled,
      };

  static MovementStatus? _movementStatus(Fin13Operation operation) {
    if (operation.amendmentPending) return MovementStatus.pending;
    return switch (operation.status) {
      'pending' => MovementStatus.pending,
      'approved' => MovementStatus.approved,
      'rejected' => MovementStatus.rejected,
      'superseded' => null,
      _ => throw const Fin08ApiError(
          'حالة عملية مالية غير معروفة من الخادم.',
          code: 'invalid_response',
        ),
    };
  }

  static ParticipantRole _participantRole(String value) => switch (value) {
        'merchant' => ParticipantRole.merchant,
        'customer' => ParticipantRole.customer,
        _ => throw const Fin08ApiError(
            'دور منشئ عملية مالية غير معروف من الخادم.',
            code: 'invalid_response',
          ),
      };
}
