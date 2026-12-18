class Invoice {
  final int? id;
  final String invoiceNumber;
  final String invoiceDate;
  final int customerId;
  final String service;
  final num quantity;
  final num rate;
  final num gstPercent;
  final String gstType;
  final num subtotal;
  final num cgst;
  final num sgst;
  final num igst;
  final num gstAmount;
  final num discountAmount;
  final num discountPercent;
  final num roundOff;
  final bool taxInclusive;
  final String docType;
  final String paymentStatus;
  final num paidAmount;
  final String? dueDate;
  final String? notes;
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
    this.gstType = 'LOCAL',
    required this.subtotal,
    this.cgst = 0,
    this.sgst = 0,
    this.igst = 0,
    required this.gstAmount,
    this.discountAmount = 0,
    this.discountPercent = 0,
    this.roundOff = 0,
    this.taxInclusive = false,
    this.docType = 'INVOICE',
    this.paymentStatus = 'PENDING',
    this.paidAmount = 0,
    this.dueDate,
    this.notes,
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
      'gst_type': gstType,
      'subtotal': subtotal,
      'cgst': cgst,
      'sgst': sgst,
      'igst': igst,
      'gst_amount': gstAmount,
      'discount_amount': discountAmount,
      'discount_percent': discountPercent,
      'round_off': roundOff,
      'tax_inclusive': taxInclusive ? 1 : 0,
      'doc_type': docType,
      'payment_status': paymentStatus,
      'paid_amount': paidAmount,
      'due_date': dueDate,
      'notes': notes,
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
      gstType: (map['gst_type'] ?? 'LOCAL').toString(),
      subtotal: asNum(map['subtotal']),
      cgst: asNum(map['cgst']),
      sgst: asNum(map['sgst']),
      igst: asNum(map['igst']),
      gstAmount: asNum(map['gst_amount']),
      discountAmount: asNum(map['discount_amount']),
      discountPercent: asNum(map['discount_percent']),
      roundOff: asNum(map['round_off']),
      taxInclusive: (asInt(map['tax_inclusive']) ?? 0) == 1,
      docType: (map['doc_type'] ?? 'INVOICE').toString(),
      paymentStatus: (map['payment_status'] ?? 'PENDING').toString(),
      paidAmount: asNum(map['paid_amount']),
      dueDate: map['due_date']?.toString(),
      notes: map['notes']?.toString(),
      total: asNum(map['total']),
    );
  }
}