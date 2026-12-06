import '../models/app_models.dart';
import 'fin08_api_client.dart';
import 'fin13_ledger_gateway.dart';

/// A read-only customer snapshot assembled from the authenticated FIN-08
/// relationship/claim reads and the FIN-13 relationship operations.
class Fin08CustomerProjection {
  const Fin08CustomerProjection({
    required this.relationships,
    required this.movements,
    required this.merchantNames,
    required this.loadedAt,
    required this.relationshipCount,
    required this.operationCount,
    required this.previousClaimCount,
  });

  final List<RelationshipModel> relationships;
  final List<MovementModel> movements;
  final Map<String, String> merchantNames;
  final DateTime loadedAt;
  final int relationshipCount;
  final int operationCount;
  final int previousClaimCount;
}

/// Builds the premium customer read model without issuing any write.
///
/// Relationship operations include pending, approved, rejected and superseded
/// rows so the customer sees the same lifecycle as the merchant. Historical
/// claims remain a separate source because they are posted directly to the
/// approved ledger rather than represented as relationship operations.
class Fin08CustomerProjectionLoader {
  Fin08CustomerProjectionLoader({
    required this.customerId,
    required this.claimsGateway,
    this.ledgerGateway,
    this.pageSize = 50,
    this.maxPages = 1000,
  });

  final String customerId;
  final Fin08ClaimsGateway claimsGateway;
  final Fin13LedgerGateway? ledgerGateway;
  final int pageSize;
  final int maxPages;

  Future<Fin08CustomerProjection> load() async {
    if (customerId.trim().isEmpty) {
      throw const Fin08ApiError('هوية العميل غير مؤكدة. لم تُعرض أي بيانات.');
    }

    final remoteRelationships = await _collect(
      (cursor) => claimsGateway.customerRelationships(
        cursor: cursor,
        limit: pageSize,
      ),
    );
    final previousClaims = await _collect(
      (cursor) => claimsGateway.customerPreviousClaims(
        cursor: cursor,
        limit: pageSize,
      ),
    );

    final operationsByRelationship = <String, List<Fin13Operation>>{};
    if (remoteRelationships.isNotEmpty && ledgerGateway == null) {
      throw const Fin08ApiError(
        'قراءة حركات العلاقة غير مهيأة. لم تُعرض بيانات جزئية.',
        code: 'no_session',
      );
    }
    if (ledgerGateway != null) {
      for (final relationship in remoteRelationships) {
        operationsByRelationship[relationship.id] =
            await _collectOperations(relationship.id);
      }
    }

    final relationships = <RelationshipModel>[];
    final movements = <MovementModel>[];
    final merchantNames = <String, String>{};

    for (final remote in remoteRelationships) {
      merchantNames[remote.merchantId] = remote.merchantName;
      relationships.add(
        RelationshipModel(
          id: remote.id,
          merchantId: remote.merchantId,
          customerId: customerId,
          createdBy: remote.merchantId,
          createdByRole: ParticipantRole.merchant,
          createdAt: remote.createdAt,
          approvals: const [],
          statusOverride: _relationshipStatus(remote.status),
        ),
      );

      for (final operation
          in operationsByRelationship[remote.id] ?? const <Fin13Operation>[]) {
        movements.add(
          MovementModel(
            id: 'fin13:${remote.id}:${operation.id}',
            relationshipId: remote.id,
            customerId: customerId,
            merchantId: remote.merchantId,
            amount: operation.amount,
            currency: operation.currency,
            type: operation.type,
            createdBy: operation.createdBy,
            createdByRole: _participantRole(operation.createdByRole),
            createdAt: operation.createdAt,
            approvals: const [],
            description: operation.description,
            statusOverride: _operationStatus(operation),
          ),
        );
      }
    }

    for (final claim in previousClaims) {
      merchantNames[claim.merchantId] = claim.merchantName;
      movements.add(
        MovementModel(
          id: 'fin08-claim:${claim.id}',
          relationshipId: 'fin08-claim:${claim.id}',
          customerId: customerId,
          merchantId: claim.merchantId,
          amount: claim.amount,
          currency: claim.currency,
          type: claim.type,
          createdBy: claim.merchantId,
          createdByRole: _claimCreatorRole(claim.stage),
          createdAt: claim.createdAt,
          approvals: const [],
          description: claim.description,
          statusOverride: _claimStatus(claim.stage),
        ),
      );
    }

    return Fin08CustomerProjection(
      relationships: List.unmodifiable(relationships),
      movements: List.unmodifiable(movements),
      merchantNames: Map.unmodifiable(merchantNames),
      loadedAt: DateTime.now(),
      relationshipCount: remoteRelationships.length,
      operationCount: operationsByRelationship.values
          .fold<int>(0, (total, rows) => total + rows.length),
      previousClaimCount: previousClaims.length,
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

  static MovementStatus _claimStatus(Fin08Stage stage) => switch (stage) {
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

  /// Only an untouched historical claim is waiting for the customer's first
  /// decision. Later stages are waiting for the relationship or posting, so
  /// they must not be counted again in "تحتاج إلى مراجعتك".
  static ParticipantRole _claimCreatorRole(Fin08Stage stage) => switch (stage) {
        Fin08Stage.awaitingReview => ParticipantRole.merchant,
        Fin08Stage.outsideApp ||
        Fin08Stage.acceptedAwaitingRelationship ||
        Fin08Stage.acceptedAwaitingPosting ||
        Fin08Stage.amendmentPending =>
          ParticipantRole.customer,
        Fin08Stage.approved ||
        Fin08Stage.rejected ||
        Fin08Stage.superseded =>
          ParticipantRole.merchant,
      };

  static MovementStatus _operationStatus(Fin13Operation operation) {
    if (operation.amendmentPending) return MovementStatus.pending;
    return switch (operation.status) {
      'pending' => MovementStatus.pending,
      'approved' => MovementStatus.approved,
      'rejected' => MovementStatus.rejected,
      'superseded' => MovementStatus.cancelled,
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
