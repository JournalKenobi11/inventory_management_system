import 'dart:convert';
import 'labour_entry.dart';

enum BillingMode {
  newBill,
  convertJobCard,
  editInvoice,
}

enum ServiceStatus {
  pending('pending'),
  completed('completed'),
  cancelled('cancelled');

  final String wireValue;
  const ServiceStatus(this.wireValue);

  static ServiceStatus fromString(String? value) {
    return switch (value?.trim().toLowerCase()) {
      'pending' => ServiceStatus.pending,
      'cancelled' => ServiceStatus.cancelled,
      _ => ServiceStatus.completed,
    };
  }
}

class Service {
  final String id;
  final String customerId;
  final String? problemDesc;
  final double labourCharge;
  final String serviceDate;
  final String? invoiceId;
  final String? serviceReport;
  final String? labourEntriesJson;
  final ServiceStatus status;
  final double advanceAmount;
  final String? advancePaymentMode;
  final String? advanceNotes;

  const Service({
    required this.id,
    required this.customerId,
    this.problemDesc,
    required this.labourCharge,
    required this.serviceDate,
    this.invoiceId,
    this.serviceReport,
    this.labourEntriesJson,
    this.status = ServiceStatus.completed,
    this.advanceAmount = 0.0,
    this.advancePaymentMode,
    this.advanceNotes,
  });

  bool get isPending => status == ServiceStatus.pending;
  bool get isCompleted => status == ServiceStatus.completed;
  bool get isCancelled => status == ServiceStatus.cancelled;

  bool get canEditJobCard => status == ServiceStatus.pending && invoiceId == null;
  bool get canCancel => status == ServiceStatus.pending && invoiceId == null;
  bool get canBill => status == ServiceStatus.pending && invoiceId == null;
  bool get canEditBill => status == ServiceStatus.completed && invoiceId != null;

  List<LabourEntry> get labourEntries {
    if (labourEntriesJson != null && labourEntriesJson!.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(labourEntriesJson!) as List;
        return decoded
            .map((e) => LabourEntry.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }
    if (labourCharge > 0) {
      return [
        LabourEntry(
          description: 'Labour / Service Charges',
          charge: labourCharge,
        )
      ];
    }
    return const [];
  }

  List<LabourEntry> get inHouseLabourEntries =>
      labourEntries.where((e) => !e.isOutsourced).toList();

  List<LabourEntry> get outsourcedWorkEntries =>
      labourEntries.where((e) => e.isOutsourced).toList();

  double get inHouseLabourTotal =>
      inHouseLabourEntries.fold(0.0, (sum, e) => sum + e.charge);

  double get outsourcedChargeTotal =>
      outsourcedWorkEntries.fold(0.0, (sum, e) => sum + e.charge);

  double get outsourcedCost =>
      outsourcedWorkEntries.fold(0.0, (sum, e) => sum + e.cost);

  Service copyWith({
    String? id,
    String? customerId,
    String? problemDesc,
    double? labourCharge,
    String? serviceDate,
    String? invoiceId,
    String? serviceReport,
    String? labourEntriesJson,
    ServiceStatus? status,
    double? advanceAmount,
    String? advancePaymentMode,
    String? advanceNotes,
  }) {
    return Service(
      id: id ?? this.id,
      customerId: customerId ?? this.customerId,
      problemDesc: problemDesc ?? this.problemDesc,
      labourCharge: labourCharge ?? this.labourCharge,
      serviceDate: serviceDate ?? this.serviceDate,
      invoiceId: invoiceId ?? this.invoiceId,
      serviceReport: serviceReport ?? this.serviceReport,
      labourEntriesJson: labourEntriesJson ?? this.labourEntriesJson,
      status: status ?? this.status,
      advanceAmount: advanceAmount ?? this.advanceAmount,
      advancePaymentMode: advancePaymentMode ?? this.advancePaymentMode,
      advanceNotes: advanceNotes ?? this.advanceNotes,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'customerId': customerId,
      'problemDesc': problemDesc,
      'labourCharge': labourCharge,
      'serviceDate': serviceDate,
      'invoiceId': invoiceId,
      'serviceReport': serviceReport,
      'labourEntriesJson': labourEntriesJson,
      'status': status.wireValue,
      'advanceAmount': advanceAmount,
      'advancePaymentMode': advancePaymentMode,
      'advanceNotes': advanceNotes,
    };
  }

  factory Service.fromJson(Map<String, dynamic> json) {
    return Service(
      id: json['id'] as String,
      customerId: json['customerId'] as String,
      problemDesc: json['problemDesc'] as String?,
      labourCharge: (json['labourCharge'] as num).toDouble(),
      serviceDate: json['serviceDate'] as String,
      invoiceId: json['invoiceId'] as String?,
      serviceReport: json['serviceReport'] as String?,
      labourEntriesJson: json['labourEntriesJson'] as String?,
      status: ServiceStatus.fromString(json['status'] as String?),
      advanceAmount: (json['advanceAmount'] as num?)?.toDouble() ?? 0.0,
      advancePaymentMode: json['advancePaymentMode'] as String?,
      advanceNotes: json['advanceNotes'] as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Service &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            customerId == other.customerId &&
            problemDesc == other.problemDesc &&
            labourCharge == other.labourCharge &&
            serviceDate == other.serviceDate &&
            invoiceId == other.invoiceId &&
            serviceReport == other.serviceReport &&
            labourEntriesJson == other.labourEntriesJson &&
            status == other.status &&
            advanceAmount == other.advanceAmount &&
            advancePaymentMode == other.advancePaymentMode &&
            advanceNotes == other.advanceNotes;
  }

  @override
  int get hashCode {
    return Object.hash(
      id,
      customerId,
      problemDesc,
      labourCharge,
      serviceDate,
      invoiceId,
      serviceReport,
      labourEntriesJson,
      status,
      advanceAmount,
      advancePaymentMode,
      advanceNotes,
    );
  }

  @override
  String toString() {
    return 'Service('
        'id: $id, '
        'customerId: $customerId, '
        'problemDesc: $problemDesc, '
        'labourCharge: $labourCharge, '
        'serviceDate: $serviceDate, '
        'invoiceId: $invoiceId, '
        'serviceReport: $serviceReport, '
        'labourEntriesJson: $labourEntriesJson, '
        'status: $status, '
        'advanceAmount: $advanceAmount, '
        'advancePaymentMode: $advancePaymentMode, '
        'advanceNotes: $advanceNotes'
        ')';
  }
}