import 'transaction.dart';

/// Parses a `YYYY-MM-DD` (or ISO-8601) string into a local date-only [DateTime]
/// without timezone drift.
DateTime? parseDateOnly(dynamic raw) {
  if (raw == null) return null;
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
  if (match != null) {
    return DateTime(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    );
  }
  final dt = DateTime.tryParse(s)?.toLocal();
  return dt != null ? DateTime(dt.year, dt.month, dt.day) : null;
}

/// Formats a [DateTime] as `YYYY-MM-DD` for API payloads.
String formatDateOnly(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

double _roundQty(double value) => double.parse(value.toStringAsFixed(3));

class StockMovement {
  final int? id;
  final int userId;
  final int productId;
  final String? productName;
  final String? productUnit;
  final String? productCategory;
  final String type; // 'delivery' | 'adjustment'
  final double quantity; // signed delta (+ restock/add, - deduction)
  final double? stockBefore;
  final double? stockAfter;
  final double? unitCost;
  final String? supplierName;
  final DateTime deliveryDate;
  final String? notes;
  final DateTime createdAt;
  final String? updatedAt;

  StockMovement({
    this.id,
    required this.userId,
    required this.productId,
    this.productName,
    this.productUnit,
    this.productCategory,
    this.type = 'delivery',
    required this.quantity,
    this.stockBefore,
    this.stockAfter,
    this.unitCost,
    this.supplierName,
    required this.deliveryDate,
    this.notes,
    required this.createdAt,
    this.updatedAt,
  });

  bool get isDelivery => type == 'delivery';

  static double? _tryDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  factory StockMovement.fromJson(Map<String, dynamic> json) {
    final product = json['product'] is Map ? json['product'] as Map : null;
    final created =
        DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
        DateTime.now();
    final parsedDeliveryDate =
        parseDateOnly(json['delivery_date']) ??
        DateTime(created.year, created.month, created.day);

    return StockMovement(
      id: (json['id'] as num?)?.toInt(),
      userId: (json['user_id'] as num?)?.toInt() ?? 0,
      productId: (json['product_id'] as num?)?.toInt() ?? 0,
      productName:
          product?['name']?.toString() ?? json['product_name']?.toString(),
      productUnit:
          product?['unit']?.toString() ?? json['product_unit']?.toString(),
      productCategory:
          product?['category']?.toString() ??
          json['product_category']?.toString(),
      type: json['type']?.toString() ?? 'delivery',
      quantity: _tryDouble(json['quantity']) ?? 0.0,
      stockBefore: _tryDouble(json['stock_before']),
      stockAfter: _tryDouble(json['stock_after']),
      unitCost: _tryDouble(json['unit_cost']),
      supplierName: json['supplier_name']?.toString(),
      deliveryDate: parsedDeliveryDate,
      notes: json['notes']?.toString(),
      createdAt: created,
      updatedAt: json['updated_at']?.toString(),
    );
  }
}

/// Beginning, Delivered, Adjusted, Sold, and Ending stock snapshot for a single
/// product over a given reporting period.
class ProductStockFlow {
  final double beginningStock;
  final double deliveredQty;
  final double adjustmentQty;
  final double soldQty;
  final double endingStock;

  const ProductStockFlow({
    required this.beginningStock,
    required this.deliveredQty,
    required this.adjustmentQty,
    required this.soldQty,
    required this.endingStock,
  });
}

/// Computes exact Beginning & Ending stock for [productId] across
/// `[periodStartDay, periodEndDay]` (inclusive local dates, or `null` for All Time)
/// by working backwards from live [currentStock] using recorded sales and
/// [allMovements].
ProductStockFlow computeProductStockFlow({
  required int productId,
  required double currentStock,
  required double periodSoldQty,
  required List<SaleTransaction> allTransactions,
  required List<StockMovement> allMovements,
  DateTime? periodStartDay,
  DateTime? periodEndDay,
}) {
  final startDay = periodStartDay != null
      ? DateTime(periodStartDay.year, periodStartDay.month, periodStartDay.day)
      : null;
  final endDay = periodEndDay != null
      ? DateTime(periodEndDay.year, periodEndDay.month, periodEndDay.day)
      : null;

  double soldAfterPeriod = 0.0;
  if (endDay != null) {
    for (final tx in allTransactions) {
      final txDay = DateTime(tx.date.year, tx.date.month, tx.date.day);
      if (!txDay.isAfter(endDay)) continue;
      for (final item in tx.items) {
        final itemProductId = (item['product_id'] as num?)?.toInt() ?? 0;
        if (itemProductId != productId) continue;
        final qty = (item['quantity'] as num?)?.toDouble() ?? 0.0;
        if (qty > 0) soldAfterPeriod += qty;
      }
    }
  }

  double movementsAfterPeriod = 0.0;
  double deliveredInPeriod = 0.0;
  double adjustmentsInPeriod = 0.0;

  for (final movement in allMovements) {
    if (movement.productId != productId) continue;
    final mDay = DateTime(
      movement.deliveryDate.year,
      movement.deliveryDate.month,
      movement.deliveryDate.day,
    );

    if (endDay != null && mDay.isAfter(endDay)) {
      movementsAfterPeriod += movement.quantity;
    } else if (startDay == null || !mDay.isBefore(startDay)) {
      if (movement.isDelivery) {
        deliveredInPeriod += movement.quantity;
      } else {
        adjustmentsInPeriod += movement.quantity;
      }
    }
  }

  final rawEnding = currentStock + soldAfterPeriod - movementsAfterPeriod;
  final endingStock = _roundQty(rawEnding < 0 ? 0.0 : rawEnding);

  final rawBeginning =
      endingStock + periodSoldQty - deliveredInPeriod - adjustmentsInPeriod;
  final beginningStock = _roundQty(rawBeginning < 0 ? 0.0 : rawBeginning);

  return ProductStockFlow(
    beginningStock: beginningStock,
    deliveredQty: _roundQty(deliveredInPeriod),
    adjustmentQty: _roundQty(adjustmentsInPeriod),
    soldQty: _roundQty(periodSoldQty),
    endingStock: endingStock,
  );
}
