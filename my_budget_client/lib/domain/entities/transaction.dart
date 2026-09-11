import 'package:equatable/equatable.dart';

class Transaction extends Equatable {
  final String? id;
  final String description;
  final double amount;
  final DateTime date;
  final String accountId;
  final String categoryId;
  final String currencyCode;
  final double? exchangeRate;
  final int? exchangeRatePreset;
  final double fee; // Added: Commission/Fee paid
  final String?
  linkedTransactionId; // Added: ID of the linked transaction (e.g. Cash side of Asset Transfer)

  /// Whether this row still has to be looked at by a person.
  ///
  /// Set by the paths that write a transaction without being certain of it -
  /// today that is the SMS import - and cleared the moment the transaction is
  /// saved from the edit form. It changes nothing about the amount, so every
  /// total counts the row either way.
  final bool needsReview;

  const Transaction({
    this.id,
    required this.description,
    required this.amount,
    required this.date,
    required this.accountId,
    required this.categoryId,
    required this.currencyCode,
    this.exchangeRate,
    this.exchangeRatePreset,
    this.fee = 0.0,
    this.linkedTransactionId,
    this.needsReview = false,
  });

  /// Whether the description says anything worth showing.
  ///
  /// The column takes at least one character, so a transaction saved with an
  /// empty note carries `-`. That dash is storage, not text: printed under a
  /// row it reads as a value that failed to load.
  bool get hasDescription {
    final trimmed = description.trim();
    return trimmed.isNotEmpty && trimmed != '-';
  }

  Transaction copyWith({
    String? id,
    String? description,
    double? amount,
    DateTime? date,
    String? accountId,
    String? categoryId,
    String? currencyCode,
    double? exchangeRate,
    int? exchangeRatePreset,
    double? fee,
    String? linkedTransactionId,
    bool? needsReview,
  }) {
    return Transaction(
      id: id ?? this.id,
      description: description ?? this.description,
      amount: amount ?? this.amount,
      date: date ?? this.date,
      accountId: accountId ?? this.accountId,
      categoryId: categoryId ?? this.categoryId,
      currencyCode: currencyCode ?? this.currencyCode,
      exchangeRate: exchangeRate ?? this.exchangeRate,
      exchangeRatePreset: exchangeRatePreset ?? this.exchangeRatePreset,
      fee: fee ?? this.fee,
      linkedTransactionId: linkedTransactionId ?? this.linkedTransactionId,
      needsReview: needsReview ?? this.needsReview,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'description': description,
      'amount': amount,
      'date': date.toIso8601String(),
      'accountId': accountId,
      'categoryId': categoryId,
      'currencyCode': currencyCode,
      'exchangeRate': exchangeRate,
      'exchangeRatePreset': exchangeRatePreset,
      'fee': fee,
      'linkedTransactionId': linkedTransactionId,
      'needsReview': needsReview,
    };
  }

  @override
  List<Object?> get props => [
    id,
    description,
    amount,
    date,
    accountId,
    categoryId,
    currencyCode,
    exchangeRate,
    exchangeRatePreset,
    fee,
    linkedTransactionId,
    needsReview,
  ];
}
