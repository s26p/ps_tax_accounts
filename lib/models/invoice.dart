class Invoice {
  final int? id;
  final String invoiceNumber;
  final String invoiceDate;
  final int customerId;
  final String service;
  final num quantity;
  final num rate;
  final num gstPercent;
  final num subtotal;
  final num gstAmount;
  final num total;

  Invoice({
    this.id,
    required this.invoiceNumber,
    required this.invoiceDate,
    required this.customerId,
    required this.service,
    required this.quantity,
    required this.rate,
    required this.gstPercent,
    required this.subtotal,
    required this.gstAmount,
    required this.total,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'invoice_number': invoiceNumber,
      'invoice_date': invoiceDate,
      'customer_id': customerId,
      'service': service,
      'quantity': quantity,
      'rate': rate,
      'gst_percent': gstPercent,
      'subtotal': subtotal,
      'gst_amount': gstAmount,
      'total': total,
    };
  }

  factory Invoice.fromMap(Map<String, dynamic> map) {
    int? asInt(dynamic v) =>
        v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim());
    num asNum(dynamic v) =>
        v is num ? v : num.tryParse('${v ?? ''}'.trim()) ?? 0;
    return Invoice(
      id: asInt(map['id']),
      invoiceNumber: (map['invoice_number'] ?? '').toString(),
      invoiceDate: (map['invoice_date'] ?? '').toString(),
      customerId: asInt(map['customer_id']) ?? 0,
      service: (map['service'] ?? '').toString(),
      quantity: asNum(map['quantity']),
      rate: asNum(map['rate']),
      gstPercent: asNum(map['gst_percent']),
      subtotal: asNum(map['subtotal']),
      gstAmount: asNum(map['gst_amount']),
      total: asNum(map['total']),
    );
  }
}