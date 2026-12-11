import '../core/constants/app_constants.dart';

class PaymentModel {
  final String id;
  final String userId;
  final String userName; // nom de l'utilisateur pour affichage admin
  final String orderId;
  final String operator; // 'mpesa' | 'orange_money' | 'airtel_money' | 'manual'
  final String phoneNumber;
  final double amount;
  final String currency; // USD
  final String status; // 'pending' | 'confirmed' | 'failed' | 'cancelled' | 'awaiting_manual'
  final String? transactionReference; // numéro de référence opérateur
  final String? manualNote; // note admin validation manuelle
  final String? validatedBy; // admin ID si validation manuelle
  final DateTime createdAt;
  final DateTime? confirmedAt;
  final String productType; // 'publication_unitaire' | 'souscription_mensuelle' | 'souscription_annuelle' | 'pack_3' | 'pack_5' | 'pack_10' | 'pack_50' | 'boost'
  final int creditsQty;     // nombre exact de crédits à attribuer lors de l'approbation
  final String? propertyId; // si boost d'annonce
  final String? refundStatus; // null | 'pending' | 'refunded' | 'failed' (remboursement Orange Money)
  final String? refundId;     // transactionId Orange du remboursement
  final double? refundAmount; // montant remboursé

  PaymentModel({
    required this.id,
    required this.userId,
    this.userName = '',
    required this.orderId,
    required this.operator,
    required this.phoneNumber,
    required this.amount,
    this.currency = 'USD',
    this.status = 'pending',
    this.transactionReference,
    this.manualNote,
    this.validatedBy,
    required this.createdAt,
    this.confirmedAt,
    required this.productType,
    this.creditsQty = 0,
    this.propertyId,
    this.refundStatus,
    this.refundId,
    this.refundAmount,
  });

  // Build App Store : le statut de validation manuelle n'existe pas (const →
  // la chaîne est éliminée du binaire).
  bool get isPending => AppConstants.appStoreBuild
      ? status == 'pending'
      : (status == 'pending' || status == 'awaiting_manual');
  bool get isConfirmed => status == 'confirmed';
  bool get isFailed => status == 'failed' || status == 'cancelled';
  bool get isRefunded => refundStatus == 'refunded';
  bool get isRefundPending => refundStatus == 'pending';

  String get refundStatusLabel {
    switch (refundStatus) {
      case 'pending':  return 'Remboursement en cours';
      case 'refunded': return 'Remboursé';
      case 'failed':   return 'Remboursement échoué';
      default:         return '';
    }
  }

  String get operatorLabel {
    // Build App Store : seul l'opérateur Apple est connu — const → les
    // libellés des autres opérateurs sont éliminés du binaire.
    if (AppConstants.appStoreBuild) {
      return operator == 'apple_iap' ? 'App Store (Apple)' : operator;
    }
    switch (operator) {
      case 'mpesa': return 'M-Pesa';
      case 'orange_money': return 'Orange Money';
      case 'airtel_money': return 'Airtel Money';
      case 'manual': return 'Paiement Manuel';
      case 'apple_iap': return 'App Store (Apple)';
      default: return operator;
    }
  }

  String get statusLabel {
    if (AppConstants.appStoreBuild) {
      switch (status) {
        case 'pending': return 'En attente';
        case 'confirmed': return 'Confirmé';
        case 'failed': return 'Échoué';
        case 'cancelled': return 'Annulé';
        default: return status;
      }
    }
    switch (status) {
      case 'pending': return 'En attente';
      case 'confirmed': return 'Confirmé';
      case 'failed': return 'Échoué';
      case 'cancelled': return 'Annulé';
      case 'awaiting_manual': return 'Vérif. manuelle';
      default: return status;
    }
  }

  String get productLabel {
    switch (productType) {
      case 'publication_unitaire': return 'Publication unitaire (2 USD)';
      case 'souscription_mensuelle': return 'Souscription mensuelle';
      case 'souscription_annuelle': return 'Souscription annuelle';
      case 'pack_3': return 'Pack 3 souscriptions';
      case 'pack_5': return 'Pack 5 souscriptions';
      case 'pack_10': return 'Pack 10 souscriptions';
      case 'pack_50': return 'Pack 50 souscriptions';
      case 'boost_semaine': return 'Boost annonce (1 semaine)';
      case 'boost_mois': return 'Boost annonce (1 mois)';
      default: return productType;
    }
  }

  PaymentModel copyWith({
    String? id, String? userId, String? userName, String? orderId, String? operator,
    String? phoneNumber, double? amount, String? currency, String? status,
    String? transactionReference, String? manualNote, String? validatedBy,
    DateTime? createdAt, DateTime? confirmedAt, String? productType,
    int? creditsQty, String? propertyId,
    String? refundStatus, String? refundId, double? refundAmount,
  }) => PaymentModel(
    id: id ?? this.id, userId: userId ?? this.userId,
    userName: userName ?? this.userName,
    orderId: orderId ?? this.orderId, operator: operator ?? this.operator,
    phoneNumber: phoneNumber ?? this.phoneNumber,
    amount: amount ?? this.amount, currency: currency ?? this.currency,
    status: status ?? this.status,
    transactionReference: transactionReference ?? this.transactionReference,
    manualNote: manualNote ?? this.manualNote,
    validatedBy: validatedBy ?? this.validatedBy,
    createdAt: createdAt ?? this.createdAt,
    confirmedAt: confirmedAt ?? this.confirmedAt,
    productType: productType ?? this.productType,
    creditsQty: creditsQty ?? this.creditsQty,
    propertyId: propertyId ?? this.propertyId,
    refundStatus: refundStatus ?? this.refundStatus,
    refundId: refundId ?? this.refundId,
    refundAmount: refundAmount ?? this.refundAmount,
  );

  Map<String, dynamic> toMap() => {
    'id': id, 'userId': userId, 'userName': userName, 'orderId': orderId, 'operator': operator,
    'phoneNumber': phoneNumber, 'amount': amount, 'currency': currency,
    'status': status, 'transactionReference': transactionReference,
    'manualNote': manualNote, 'validatedBy': validatedBy,
    'createdAt': createdAt.toIso8601String(),
    'confirmedAt': confirmedAt?.toIso8601String(),
    'productType': productType, 'creditsQty': creditsQty, 'propertyId': propertyId,
    'refundStatus': refundStatus, 'refundId': refundId, 'refundAmount': refundAmount,
  };

  factory PaymentModel.fromMap(Map<String, dynamic> m) => PaymentModel(
    id: m['id'] ?? '', userId: m['userId'] ?? '',
    userName: m['userName'] ?? '',
    orderId: m['orderId'] ?? '', operator: m['operator'] ?? 'mpesa',
    phoneNumber: m['phoneNumber'] ?? '',
    amount: (m['amount'] ?? 0).toDouble(),
    currency: m['currency'] ?? 'USD',
    status: m['status'] ?? 'pending',
    transactionReference: m['transactionReference'],
    manualNote: m['manualNote'],
    validatedBy: m['validatedBy'],
    createdAt: DateTime.tryParse(m['createdAt'] ?? '') ?? DateTime.now(),
    confirmedAt: m['confirmedAt'] != null ? DateTime.tryParse(m['confirmedAt']) : null,
    productType: m['productType'] ?? 'publication_unitaire',
    creditsQty: (m['creditsQty'] as num?)?.toInt() ?? 0,
    propertyId: m['propertyId'],
    refundStatus: m['refundStatus'],
    refundId: m['refundId'],
    refundAmount: (m['refundAmount'] as num?)?.toDouble(),
  );
}
