enum SalaryPaymentStatus {
  pending('pending'),
  paid('paid');

  final String wireValue;
  const SalaryPaymentStatus(this.wireValue);

  static SalaryPaymentStatus fromString(String? value) {
    return switch (value?.trim().toLowerCase()) {
      'pending' => SalaryPaymentStatus.pending,
      _ => SalaryPaymentStatus.paid,
    };
  }
}

class SalaryPayment {
  final String id;
  final String employeeId;
  final double amount;
  final String paymentDate;
  final SalaryPaymentStatus status;

  const SalaryPayment({
    required this.id,
    required this.employeeId,
    required this.amount,
    required this.paymentDate,
    this.status = SalaryPaymentStatus.paid,
  });

  bool get isPaid => status == SalaryPaymentStatus.paid;
  bool get isPending => status == SalaryPaymentStatus.pending;

  SalaryPayment copyWith({
    String? id,
    String? employeeId,
    double? amount,
    String? paymentDate,
    SalaryPaymentStatus? status,
  }) {
    return SalaryPayment(
      id: id ?? this.id,
      employeeId: employeeId ?? this.employeeId,
      amount: amount ?? this.amount,
      paymentDate: paymentDate ?? this.paymentDate,
      status: status ?? this.status,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'employeeId': employeeId,
      'amount': amount,
      'paymentDate': paymentDate,
      'status': status.wireValue,
    };
  }

  factory SalaryPayment.fromJson(Map<String, dynamic> json) {
    return SalaryPayment(
      id: json['id'] as String,
      employeeId: json['employeeId'] as String,
      amount: (json['amount'] as num).toDouble(),
      paymentDate: json['paymentDate'] as String,
      status: SalaryPaymentStatus.fromString(json['status'] as String?),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SalaryPayment &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            employeeId == other.employeeId &&
            amount == other.amount &&
            paymentDate == other.paymentDate &&
            status == other.status;
  }

  @override
  int get hashCode {
    return Object.hash(
      id,
      employeeId,
      amount,
      paymentDate,
      status,
    );
  }

  @override
  String toString() {
    return 'SalaryPayment('
        'id: $id, '
        'employeeId: $employeeId, '
        'amount: $amount, '
        'paymentDate: $paymentDate, '
        'status: ${status.wireValue}'
        ')';
  }
}
