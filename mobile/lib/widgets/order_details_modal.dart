import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../core/app_theme.dart';
import '../models/transaction.dart';
import '../models/product.dart';
import '../providers/auth_provider.dart';
import '../providers/product_provider.dart';
import '../providers/transaction_provider.dart';
import 'receipt_dialog.dart';
import 'app_toast.dart';

/// Parses an order/receipt barcode or text string.
/// Returns the numeric order ID if it matches receipt patterns like:
/// - "ORDER-19", "ORDER #19", "ORDER19", "order-19", "order 19"
/// - "TX-19", "RECEIPT-19", "REC-19"
/// - "#19"
/// Returns null if the barcode does not match an order pattern (e.g. standard product barcode).
int? parseOrderBarcode(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  // Case 1: Prefixed with ORDER, TX, RECEIPT, or REC
  final prefixMatch = RegExp(
    r'^(?:ORDER|TX|RECEIPT|REC)[-\s#:]*(\d+)$',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (prefixMatch != null) {
    return int.tryParse(prefixMatch.group(1)!);
  }

  // Case 2: Starts with # followed by digits (e.g. #19)
  final hashMatch = RegExp(r'^#\s*(\d+)$').firstMatch(trimmed);
  if (hashMatch != null) {
    return int.tryParse(hashMatch.group(1)!);
  }

  return null;
}

/// Handles scanning an order receipt barcode.
/// If [rawBarcode] is an order barcode, looks up the transaction and opens the Order modal.
/// Returns true if the barcode was handled as an order barcode (preventing product-lookup fallback).
/// Returns false if the barcode is not an order barcode.
Future<bool> handleOrderBarcodeScan(
  BuildContext context,
  String rawBarcode, {
  bool showNotFoundMessage = true,
}) async {
  final orderId = parseOrderBarcode(rawBarcode);
  if (orderId == null) return false;

  final txProvider = context.read<TransactionProvider>();
  final transaction = await txProvider.findTransactionByOrderNumber(orderId);

  if (!context.mounted) return true;

  if (transaction == null) {
    HapticFeedback.vibrate();
    if (showNotFoundMessage) {
      AppToast.show(
        context,
        message: 'Order #$orderId was not found in records',
        isError: true,
      );
    }
    return true;
  }

  HapticFeedback.mediumImpact();
  await showOrderDetailsModal(context, transaction);
  return true;
}

/// Displays the authentic Order details bottom sheet with items, returns,
/// payment info, and thermal receipt view.
Future<void> showOrderDetailsModal(
  BuildContext context,
  SaleTransaction tx,
) async {
  List<Map<String, dynamic>> initialItems = tx.items;
  if (initialItems.isEmpty && tx.id != null) {
    initialItems = await context.read<TransactionProvider>().getTransactionItems(tx.id!);
  }
  if (!context.mounted) return;

  final theme = Theme.of(context);

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => Consumer<TransactionProvider>(
      builder: (consumerCtx, provider, _) {
        final currentTx = provider.transactions.firstWhere(
          (t) => t.id == tx.id,
          orElse: () => tx,
        );
        final items = currentTx.items.isNotEmpty ? currentTx.items : initialItems;
        final customerName = currentTx.customerName;
        final isPending =
            currentTx.paymentMethod.toLowerCase() == 'pending' ||
            currentTx.paymentMethod.toLowerCase() == 'debt';
        final remainingBalance = (currentTx.totalAmount - currentTx.cashReceived).clamp(
          0.0,
          currentTx.totalAmount,
        );

        return ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.85,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: theme.cardTheme.color,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border.all(color: AppTheme.borderColor(sheetCtx)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.borderColor(sheetCtx),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 16, 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      'Order #${currentTx.displayOrderNumber}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleLarge?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.3,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  PaymentBadge(method: currentTx.paymentMethod),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                DateFormat('EEE, MMM d, yyyy • h:mm a').format(currentTx.date),
                                style: TextStyle(
                                  color: AppTheme.mutedText(sheetCtx),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              if (customerName != null && customerName.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.person_outline_rounded,
                                      size: 14,
                                      color: AppTheme.accentOrange,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Customer: $customerName',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () {
                            final auth = context.read<AuthProvider>();
                            showReceiptDialog(
                              context,
                              transaction: currentTx,
                              items: items,
                              user: auth.currentUser,
                              customerName: customerName,
                            );
                          },
                          tooltip: 'View Receipt',
                          icon: const Icon(Icons.receipt_long_rounded),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetCtx),
                          tooltip: 'Close',
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'ITEMS PURCHASED',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: AppTheme.mutedText(sheetCtx),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            decoration: BoxDecoration(
                              color: AppTheme.subtleSurface(sheetCtx),
                              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                              border: Border.all(color: AppTheme.borderColor(sheetCtx)),
                            ),
                            child: items.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Center(
                                      child: Text(
                                        'No items recorded for this order',
                                        style: TextStyle(
                                          color: AppTheme.mutedText(sheetCtx),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    shrinkWrap: true,
                                    physics: const NeverScrollableScrollPhysics(),
                                    itemCount: items.length,
                                    separatorBuilder: (_, _) => Divider(
                                      height: 1,
                                      color: AppTheme.borderColor(sheetCtx),
                                    ),
                                    itemBuilder: (ctx, index) {
                                      final item = items[index];
                                      final netQty = (item['quantity'] as num?)?.toDouble() ?? 0.0;
                                      final originalQty = (item['original_quantity'] as num?)?.toDouble() ?? netQty;
                                      final returnedQty = (item['returned_quantity'] as num?)?.toDouble() ?? 0.0;
                                      final subtotal = (item['subtotal'] as num?)?.toDouble() ?? 0.0;
                                      final unitCost = (item['unit_cost'] as num?)?.toDouble();
                                      final itemProfit = (item['profit'] as num?)?.toDouble() ??
                                          (unitCost != null ? (subtotal - (netQty * unitCost)) : null);
                                      final isFullyReturned = netQty <= 0 && returnedQty > 0;
                                      final isPartiallyReturned = returnedQty > 0 && netQty > 0;

                                      return Padding(
                                        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                                        child: Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 4,
                                              ),
                                              decoration: BoxDecoration(
                                                color: isFullyReturned
                                                    ? AppTheme.accentRose.withValues(alpha: 0.12)
                                                    : AppTheme.accentOrange.withValues(alpha: 0.12),
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                isFullyReturned ? '0×' : '${formatQuantity(netQty)}×',
                                                style: TextStyle(
                                                  color: isFullyReturned
                                                      ? AppTheme.accentRose
                                                      : AppTheme.accentOrange,
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 12,
                                                  fontFeatures: AppTheme.tabularFigures,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    item['product_name'] ?? 'Unknown Item',
                                                    style: TextStyle(
                                                      fontWeight: FontWeight.w600,
                                                      fontSize: 14,
                                                      decoration: isFullyReturned ? TextDecoration.lineThrough : null,
                                                      color: isFullyReturned ? AppTheme.mutedText(sheetCtx) : null,
                                                    ),
                                                  ),
                                                  if (!isFullyReturned && unitCost != null && itemProfit != null)
                                                    Padding(
                                                      padding: const EdgeInsets.only(top: 2),
                                                      child: Text(
                                                        'Cost ₱${unitCost.toStringAsFixed(2)} · Profit ${itemProfit >= 0 ? '+' : '-'}₱${itemProfit.abs().toStringAsFixed(2)}',
                                                        style: TextStyle(
                                                          color: itemProfit >= 0
                                                              ? AppTheme.accentTeal
                                                              : AppTheme.accentRose,
                                                          fontWeight: FontWeight.w600,
                                                          fontSize: 11,
                                                          fontFeatures: AppTheme.tabularFigures,
                                                        ),
                                                      ),
                                                    ),
                                                  if (isFullyReturned)
                                                    Padding(
                                                      padding: const EdgeInsets.only(top: 2),
                                                      child: Text(
                                                        'RETURNED (${formatQuantity(returnedQty)})',
                                                        style: const TextStyle(
                                                          color: AppTheme.accentRose,
                                                          fontWeight: FontWeight.w700,
                                                          fontSize: 11,
                                                        ),
                                                      ),
                                                    )
                                                  else if (isPartiallyReturned)
                                                    Padding(
                                                      padding: const EdgeInsets.only(top: 2),
                                                      child: Text(
                                                        '${formatQuantity(returnedQty)} of ${formatQuantity(originalQty)} returned',
                                                        style: TextStyle(
                                                          color: AppTheme.mutedText(sheetCtx),
                                                          fontWeight: FontWeight.w600,
                                                          fontSize: 11,
                                                        ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            Text(
                                              '₱${subtotal.toStringAsFixed(2)}',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 14,
                                                color: isFullyReturned ? AppTheme.mutedText(sheetCtx) : null,
                                                fontFeatures: AppTheme.tabularFigures,
                                              ),
                                            ),
                                            if (!isFullyReturned)
                                              IconButton(
                                                onPressed: () => _showReturnDialog(context, currentTx, item),
                                                icon: const Icon(
                                                  Icons.assignment_return_outlined,
                                                  size: 19,
                                                  color: AppTheme.accentRose,
                                                ),
                                                tooltip: 'Return Item',
                                              )
                                            else
                                              const Padding(
                                                padding: EdgeInsets.symmetric(horizontal: 12),
                                                child: Icon(
                                                  Icons.check_circle_outline_rounded,
                                                  size: 18,
                                                  color: AppTheme.accentRose,
                                                ),
                                              ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                          ),
                          const SizedBox(height: 20),

                          // Financial Breakdown
                          if (currentTx.discount > 0) ...[
                            ReceiptRow(
                              label: 'Subtotal',
                              value: '₱${(currentTx.totalAmount + currentTx.discount).toStringAsFixed(2)}',
                            ),
                            const SizedBox(height: 8),
                            ReceiptRow(
                              label: 'Discount',
                              value: '-₱${currentTx.discount.toStringAsFixed(2)}',
                              valueColor: AppTheme.accentTeal,
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (currentTx.paymentMethod == 'cash') ...[
                            ReceiptRow(
                              label: 'Cash Received',
                              value: '₱${currentTx.cashReceived.toStringAsFixed(2)}',
                            ),
                            const SizedBox(height: 8),
                            ReceiptRow(
                              label: 'Change Given',
                              value: '₱${currentTx.change.toStringAsFixed(2)}',
                              valueColor: AppTheme.accentTeal,
                            ),
                            const SizedBox(height: 12),
                          ],
                          if (isPending) ...[
                            Container(
                              margin: const EdgeInsets.symmetric(vertical: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.accentAmber.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AppTheme.accentAmber.withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.pending_actions_rounded,
                                    color: AppTheme.accentAmber,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Pending Balance Due',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12,
                                            color: AppTheme.accentAmber,
                                          ),
                                        ),
                                        if (currentTx.cashReceived > 0)
                                          Text(
                                            'Deposit Paid: ₱${currentTx.cashReceived.toStringAsFixed(2)}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.mutedText(sheetCtx),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    '₱${remainingBalance.toStringAsFixed(2)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                      color: AppTheme.accentAmber,
                                      fontFeatures: AppTheme.tabularFigures,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          const Divider(height: 16),
                          ReceiptRow(
                            label: 'Total Amount',
                            value: '₱${currentTx.totalAmount.toStringAsFixed(2)}',
                            isTotal: true,
                          ),
                          if (currentTx.hasCostData) ...[
                            const SizedBox(height: 14),
                            Builder(
                              builder: (context) {
                                final orderCost = currentTx.totalCost ?? 0.0;
                                final orderProfit = currentTx.totalProfit ?? 0.0;
                                final isLoss = orderProfit < 0;
                                final profitColor = isLoss
                                    ? AppTheme.accentRose
                                    : AppTheme.accentTeal;
                                final margin = currentTx.totalAmount > 0
                                    ? (orderProfit / currentTx.totalAmount) * 100
                                    : 0.0;

                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 11,
                                  ),
                                  decoration: BoxDecoration(
                                    color: profitColor.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: profitColor.withValues(alpha: 0.25),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            isLoss
                                                ? Icons.trending_down_rounded
                                                : Icons.trending_up_rounded,
                                            size: 15,
                                            color: profitColor,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              'ORDER PROFIT (INTERNAL)',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: 0.6,
                                                color: profitColor,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      ReceiptRow(
                                        label: 'Original Cost (COGS)',
                                        value: '₱${orderCost.toStringAsFixed(2)}',
                                      ),
                                      const SizedBox(height: 4),
                                      ReceiptRow(
                                        label: currentTx.totalAmount > 0
                                            ? 'Net Profit (${margin.toStringAsFixed(1)}%)'
                                            : 'Net Profit',
                                        value:
                                            '${isLoss ? '-' : '+'}₱${orderProfit.abs().toStringAsFixed(2)}',
                                        valueColor: profitColor,
                                      ),
                                      if (!currentTx.hasCompleteCostData) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          'Calculated from items with an original cost price set.',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontStyle: FontStyle.italic,
                                            color: AppTheme.mutedText(sheetCtx),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                              },
                            ),
                          ],
                          const SizedBox(height: 14),
                          OrderDeliverySection(
                            transaction: currentTx,
                            parentContext: context,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isPending) ...[
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: ElevatedButton.icon(
                              onPressed: () {
                                _showCollectPaymentDialog(
                                  context,
                                  tx: currentTx,
                                  remainingBalance: remainingBalance,
                                  customerName: customerName,
                                  parentSheetContext: sheetCtx,
                                );
                              },
                              icon: const Icon(Icons.payments_rounded, size: 20),
                              label: Text(
                                'Collect Payment (₱${remainingBalance.toStringAsFixed(2)})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF10B981),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  final auth = context.read<AuthProvider>();
                                  showReceiptDialog(
                                    context,
                                    transaction: currentTx,
                                    items: items,
                                    user: auth.currentUser,
                                    customerName: customerName,
                                  );
                                },
                                icon: const Icon(
                                  Icons.receipt_long_rounded,
                                  size: 18,
                                ),
                                label: const Text('Thermal Receipt'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ElevatedButton(
                                onPressed: () => Navigator.pop(sheetCtx),
                                child: const Text('Done'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

void _showCollectPaymentDialog(
  BuildContext context, {
  required SaleTransaction tx,
  required double remainingBalance,
  required String? customerName,
  required BuildContext parentSheetContext,
}) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (modalCtx) => CollectPaymentSheet(
      tx: tx,
      remainingBalance: remainingBalance,
      customerName: customerName,
      onPaymentSuccess: () {
        Navigator.pop(modalCtx);
        Navigator.pop(parentSheetContext);
      },
    ),
  );
}

void _showReturnDialog(
  BuildContext context,
  SaleTransaction tx,
  Map<String, dynamic> item,
) async {
  final netQty = (item['quantity'] as num?)?.toDouble() ?? 0.0;
  if (netQty <= 0) {
    AppToast.show(
      context,
      message: 'Item has already been fully returned.',
      isError: true,
    );
    return;
  }

  final reasonController = TextEditingController();
  final quantityController = TextEditingController(text: formatQuantity(netQty));
  final maxQty = netQty;
  final unitPrice = (item['unit_price'] as num?)?.toDouble() ??
      (maxQty > 0 ? ((item['subtotal'] as num).toDouble() / maxQty) : 0.0);
  String? dialogError;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (dialogCtx, setDialogState) {
        final inputQty = double.tryParse(quantityController.text) ?? 0.0;
        final validQty = inputQty.clamp(0.0, maxQty);
        final refundAmount = validQty * unitPrice;
        final newTotal = (tx.totalAmount - refundAmount).clamp(0.0, double.infinity);

        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.accentRose.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.assignment_return_outlined,
                  color: AppTheme.accentRose,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Return ${item['product_name']}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Unit Price: ₱${unitPrice.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.mutedText(dialogCtx),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: quantityController,
                  decoration: InputDecoration(
                    labelText: 'Quantity to Return (Max: ${formatQuantity(maxQty)})',
                    hintText: 'Enter quantity',
                    suffixIcon: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                      child: Text(
                        'max: ${formatQuantity(maxQty)}',
                        style: TextStyle(
                          color: AppTheme.mutedText(dialogCtx),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    suffixIconConstraints: const BoxConstraints(minHeight: 0, minWidth: 0),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (val) => setDialogState(() {
                    dialogError = null;
                  }),
                ),
                const SizedBox(height: 12),
                // Real-time price & deduction breakdown
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.subtleSurface(dialogCtx),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.borderColor(dialogCtx)),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Refund / Deduction:',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppTheme.mutedText(dialogCtx),
                            ),
                          ),
                          Text(
                            '-₱${refundAmount.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.accentRose,
                              fontFeatures: AppTheme.tabularFigures,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'New Order Total:',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppTheme.mutedText(dialogCtx),
                            ),
                          ),
                          Text(
                            '₱${newTotal.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.accentOrange,
                              fontFeatures: AppTheme.tabularFigures,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: reasonController,
                  decoration: const InputDecoration(
                    labelText: 'Reason for Return',
                    hintText: 'e.g. Damaged, Expired, Wrong item',
                  ),
                  maxLines: 2,
                  onChanged: (val) {
                    if (dialogError != null) {
                      setDialogState(() {
                        dialogError = null;
                      });
                    }
                  },
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppTheme.accentRose.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.accentRose.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline_rounded, color: AppTheme.accentRose, size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            dialogError!,
                            style: const TextStyle(
                              color: AppTheme.accentRose,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final qty = double.tryParse(quantityController.text) ?? 0.0;
                if (qty < 0.001 || qty > (maxQty + 0.0001)) {
                  setDialogState(() {
                    dialogError = 'Invalid quantity (0.001 - ${formatQuantity(maxQty)} allowed)';
                  });
                  return;
                }
                if (reasonController.text.trim().isEmpty) {
                  setDialogState(() {
                    dialogError = 'Please provide a reason for return';
                  });
                  return;
                }
                Navigator.pop(ctx, true);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.accentRose,
                foregroundColor: Colors.white,
                minimumSize: const Size(120, 44),
              ),
              child: const Text('Process Return'),
            ),
          ],
        );
      },
    ),
  );

  if (confirmed == true && context.mounted) {
    final qtyToReturn = double.parse(quantityController.text);
    final newStock = await context.read<TransactionProvider>().processReturn(
      transactionId: tx.id!,
      productId: item['product_id'],
      quantity: qtyToReturn,
      reason: reasonController.text.trim(),
    );

    if (newStock != null && context.mounted) {
      if (newStock >= 0) {
        context.read<ProductProvider>().applyStockLevels({item['product_id']: newStock});
      } else {
        context.read<ProductProvider>().fetchProducts(silent: true);
      }
      // Do NOT pop the modal! It updates automatically and stays visible.
      final refundAmount = double.parse((qtyToReturn * unitPrice).toStringAsFixed(2));
      final newTotal = (tx.totalAmount - refundAmount).clamp(0.0, double.infinity);
      AppToast.show(
        context,
        message: 'Returned ${formatQuantity(qtyToReturn)}× ${item['product_name']}. Total updated to ₱${newTotal.toStringAsFixed(2)}.',
      );
    } else if (context.mounted) {
      final err = context.read<TransactionProvider>().lastActionError ??
          'Failed to process return';
      AppToast.show(
        context,
        message: err,
        isError: true,
      );
    }
  }
}

class PaymentBadge extends StatelessWidget {
  final String method;

  const PaymentBadge({super.key, required this.method});

  @override
  Widget build(BuildContext context) {
    final m = method.toLowerCase();
    final isGcash = m == 'gcash';
    final isPending = m == 'pending' || m == 'debt';
    final color = isPending
        ? AppTheme.accentAmber
        : (isGcash ? AppTheme.accentIndigo : AppTheme.accentTeal);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: isPending
            ? Border.all(
                color: AppTheme.accentAmber.withValues(alpha: 0.35),
                width: 1,
              )
            : null,
      ),
      child: Text(
        isPending ? 'PENDING' : method.toUpperCase(),
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w800,
          fontSize: 10,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class ReceiptRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isTotal;
  final Color? valueColor;

  const ReceiptRow({
    super.key,
    required this.label,
    required this.value,
    this.isTotal = false,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: isTotal ? 16 : 13,
              fontWeight: isTotal ? FontWeight.w800 : FontWeight.w600,
              color: isTotal ? null : AppTheme.mutedText(context),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 0,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              value,
              style: TextStyle(
                fontSize: isTotal ? 20 : 14,
                fontWeight: FontWeight.w800,
                color: valueColor ?? (isTotal ? AppTheme.accentOrange : null),
                fontFeatures: AppTheme.tabularFigures,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class CollectPaymentSheet extends StatefulWidget {
  final SaleTransaction tx;
  final double remainingBalance;
  final String? customerName;
  final VoidCallback onPaymentSuccess;

  const CollectPaymentSheet({
    super.key,
    required this.tx,
    required this.remainingBalance,
    required this.customerName,
    required this.onPaymentSuccess,
  });

  @override
  State<CollectPaymentSheet> createState() => _CollectPaymentSheetState();
}

class _CollectPaymentSheetState extends State<CollectPaymentSheet> {
  String _selectedMethod = 'cash'; // 'cash' or 'gcash'
  late final TextEditingController _cashController;
  double _cashTendered = 0.0;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _cashController = TextEditingController();
  }

  @override
  void dispose() {
    _cashController.dispose();
    super.dispose();
  }

  void _setExact() {
    setState(() {
      _cashTendered = widget.remainingBalance;
      _cashController.text = widget.remainingBalance.toStringAsFixed(2);
    });
  }

  void _setDenomination(double amount) {
    setState(() {
      _cashTendered = amount;
      _cashController.text = amount.toStringAsFixed(0);
    });
  }

  List<double> get _quickDenominations {
    final baseList = [50.0, 100.0, 200.0, 500.0, 1000.0];
    final valid = baseList.where((d) => d > widget.remainingBalance).toList();
    if (valid.isEmpty) {
      final nextRound = ((widget.remainingBalance / 500).ceil() * 500).toDouble();
      if (nextRound > widget.remainingBalance) {
        valid.add(nextRound);
      }
      valid.add(nextRound + 500);
    }
    return valid;
  }

  Future<void> _submitPayment() async {
    if (_isSubmitting) return;

    if (_selectedMethod == 'cash' && _cashTendered <= 0) {
      AppToast.show(
        context,
        message: 'Please enter an amount to pay or deposit.',
        isError: true,
      );
      return;
    }

    setState(() => _isSubmitting = true);

    final paymentAmount =
        _selectedMethod == 'cash' ? _cashTendered : widget.remainingBalance;

    final isFullyPaid = paymentAmount >= widget.remainingBalance;
    final change = (_selectedMethod == 'cash' && paymentAmount > widget.remainingBalance)
        ? (paymentAmount - widget.remainingBalance)
        : 0.0;

    final totalCashReceived =
        isFullyPaid ? widget.tx.totalAmount : (widget.tx.cashReceived + paymentAmount);

    final newPaymentMethod = isFullyPaid ? _selectedMethod : 'pending';

    final success = await context.read<TransactionProvider>().markTransactionPaid(
      transactionId: widget.tx.id!,
      newPaymentMethod: newPaymentMethod,
      cashReceived: totalCashReceived,
      changeAmount: change,
    );

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (success) {
      widget.onPaymentSuccess();
      AppToast.show(
        context,
        message: isFullyPaid
            ? 'Order #${widget.tx.displayOrderNumber} marked as Paid (${_selectedMethod.toUpperCase()})'
            : 'Downpayment of ₱${paymentAmount.toStringAsFixed(2)} recorded for Order #${widget.tx.displayOrderNumber}',
      );
    } else {
      AppToast.show(
        context,
        message: 'Failed to update transaction. Please try again.',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCash = _selectedMethod == 'cash';
    final changeDue = (_cashTendered - widget.remainingBalance).clamp(0.0, double.infinity);

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Container(
            decoration: BoxDecoration(
              color: theme.cardTheme.color,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border.all(color: AppTheme.borderColor(context)),
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppTheme.borderColor(context),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Collect Payment',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Order #${widget.tx.displayOrderNumber}${widget.customerName != null && widget.customerName!.isNotEmpty ? ' • ${widget.customerName}' : ''}',
                              style: TextStyle(
                                color: AppTheme.mutedText(context),
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Unpaid Balance Card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      decoration: BoxDecoration(
                        color: AppTheme.subtleSurface(context),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppTheme.borderColor(context)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'UNPAID BALANCE',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.6,
                                  color: AppTheme.mutedText(context),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '₱${widget.remainingBalance.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.accentOrange,
                                  fontFeatures: AppTheme.tabularFigures,
                                ),
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: AppTheme.accentAmber.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text(
                              'PENDING',
                              style: TextStyle(
                                color: AppTheme.accentAmber,
                                fontWeight: FontWeight.w800,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Payment Method Choice
                    Text(
                      'RECEIVE PAYMENT VIA',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: AppTheme.mutedText(context),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: MethodChoiceCard(
                            label: 'Cash',
                            icon: Icons.payments_rounded,
                            isSelected: isCash,
                            onTap: () => setState(() => _selectedMethod = 'cash'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: MethodChoiceCard(
                            label: 'GCash',
                            icon: Icons.account_balance_wallet_rounded,
                            isSelected: !isCash,
                            onTap: () => setState(() => _selectedMethod = 'gcash'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // Cash Controls
                    if (isCash) ...[
                      Text(
                        'CASH TENDERED',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                          color: AppTheme.mutedText(context),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _cashController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          fontFeatures: AppTheme.tabularFigures,
                        ),
                        decoration: const InputDecoration(
                          prefixIcon: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 14),
                            child: Text(
                              '₱',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          prefixIconConstraints: BoxConstraints(minWidth: 0, minHeight: 0),
                          hintText: '0.00 (Enter full or partial amount)',
                        ),
                        onChanged: (val) {
                          setState(() {
                            _cashTendered = double.tryParse(val) ?? 0.0;
                          });
                        },
                      ),
                      const SizedBox(height: 12),

                      // Quick Cash Chips
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ActionChip(
                              label: Text('Exact ₱${widget.remainingBalance.toStringAsFixed(2)}'),
                              onPressed: _setExact,
                              backgroundColor: AppTheme.subtleSurface(context),
                            ),
                            const SizedBox(width: 8),
                            ..._quickDenominations.map(
                              (denom) => Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ActionChip(
                                  label: Text('₱${denom.toStringAsFixed(0)}'),
                                  onPressed: () => _setDenomination(denom),
                                  backgroundColor: AppTheme.subtleSurface(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      if (_cashTendered > 0 && _cashTendered < widget.remainingBalance) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppTheme.accentAmber.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppTheme.accentAmber.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Remaining Balance After Deposit',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.accentAmber,
                                      fontSize: 13,
                                    ),
                                  ),
                                  Text(
                                    'Order stays pending until fully paid',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.mutedText(context),
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                '₱${(widget.remainingBalance - _cashTendered).toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 18,
                                  color: AppTheme.accentAmber,
                                  fontFeatures: AppTheme.tabularFigures,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppTheme.accentTeal.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppTheme.accentTeal.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Change Due',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.accentTeal,
                                  fontSize: 14,
                                ),
                              ),
                              Text(
                                '₱${changeDue.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 18,
                                  color: AppTheme.accentTeal,
                                  fontFeatures: AppTheme.tabularFigures,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ] else ...[
                      // GCash Banner
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppTheme.accentIndigo.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppTheme.accentIndigo.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppTheme.accentIndigo.withValues(alpha: 0.15),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.qr_code_2_rounded,
                                color: AppTheme.accentIndigo,
                                size: 28,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'GCash Mobile Payment',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Collect exact ₱${widget.remainingBalance.toStringAsFixed(2)} from customer via QR or Express Send.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.mutedText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 24),

                    // Confirm Action Button
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton.icon(
                        onPressed: _isSubmitting ? null : _submitPayment,
                        icon: _isSubmitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Icon(
                                (_selectedMethod == 'cash' &&
                                        _cashTendered > 0 &&
                                        _cashTendered < widget.remainingBalance)
                                    ? Icons.payments_outlined
                                    : Icons.check_circle_rounded,
                                size: 20,
                              ),
                        label: Text(
                          _isSubmitting
                              ? 'Saving Payment...'
                              : ((_selectedMethod == 'cash' &&
                                      _cashTendered > 0 &&
                                      _cashTendered < widget.remainingBalance)
                                  ? 'Save Downpayment (₱${_cashTendered.toStringAsFixed(2)})'
                                  : 'Confirm & Mark as Paid'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: (_selectedMethod == 'cash' &&
                                  _cashTendered > 0 &&
                                  _cashTendered < widget.remainingBalance)
                              ? AppTheme.accentAmber
                              : const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MethodChoiceCard extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  const MethodChoiceCard({
    super.key,
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = AppTheme.accentOrange;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? activeColor.withValues(alpha: 0.1)
              : AppTheme.subtleSurface(context),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? activeColor : AppTheme.borderColor(context),
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 20,
              color: isSelected ? activeColor : AppTheme.mutedText(context),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                color: isSelected ? activeColor : null,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Interactive customer delivery card displayed inside Order Details sheets
/// (used by both [showOrderDetailsModal] and Sales History).
class OrderDeliverySection extends StatefulWidget {
  final SaleTransaction transaction;
  final BuildContext parentContext;

  const OrderDeliverySection({
    super.key,
    required this.transaction,
    required this.parentContext,
  });

  @override
  State<OrderDeliverySection> createState() => _OrderDeliverySectionState();
}

class _OrderDeliverySectionState extends State<OrderDeliverySection> {
  bool _isUpdating = false;

  Future<void> _updateDelivery({
    DateTime? deliveryDate,
    bool clearDeliveryDate = false,
    String? deliveryStatus,
    required String successMessage,
  }) async {
    final txId = widget.transaction.id;
    if (txId == null || _isUpdating) return;
    setState(() => _isUpdating = true);
    final provider = widget.parentContext.read<TransactionProvider>();
    final updated = await provider.updateTransactionDelivery(
      transactionId: txId,
      deliveryDate: deliveryDate,
      clearDeliveryDate: clearDeliveryDate,
      deliveryStatus: deliveryStatus,
    );
    if (!mounted) return;
    setState(() => _isUpdating = false);
    final toastContext = widget.parentContext;
    if (!toastContext.mounted) return;
    if (updated != null) {
      HapticFeedback.mediumImpact();
      AppToast.show(toastContext, message: successMessage);
    } else {
      AppToast.show(
        toastContext,
        message:
            provider.lastActionError ?? 'Failed to update delivery details.',
        isError: true,
      );
    }
  }

  Future<void> _pickDeliveryDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.transaction.deliveryDate ?? now,
      firstDate: DateTime(2020),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    final cleanDate = DateTime(picked.year, picked.month, picked.day);
    await _updateDelivery(
      deliveryDate: cleanDate,
      deliveryStatus: widget.transaction.deliveryStatus ?? 'scheduled',
      successMessage:
          'Delivery scheduled for ${DateFormat('MMM d, yyyy').format(cleanDate)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final tx = widget.transaction;

    if (!tx.hasDelivery) {
      return InkWell(
        onTap: _isUpdating ? null : _pickDeliveryDate,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: AppTheme.subtleSurface(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.borderColor(context)),
          ),
          child: Row(
            children: [
              Icon(
                Icons.local_shipping_outlined,
                size: 18,
                color: AppTheme.mutedText(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'No customer delivery scheduled',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.mutedText(context),
                  ),
                ),
              ),
              if (_isUpdating)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                const Text(
                  'Schedule',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.accentIndigo,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final isDelivered = tx.isDeliveryCompleted;
    final accent = isDelivered ? AppTheme.accentTeal : AppTheme.accentIndigo;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isDelivered
                    ? Icons.check_circle_outline_rounded
                    : Icons.local_shipping_outlined,
                size: 16,
                color: accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'CUSTOMER DELIVERY',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: accent,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  isDelivered ? 'DELIVERED' : 'SCHEDULED',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            DateFormat('EEE, MMM d, yyyy').format(tx.deliveryDate!),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (!isDelivered)
                ElevatedButton.icon(
                  onPressed: _isUpdating
                      ? null
                      : () => _updateDelivery(
                            deliveryStatus: 'delivered',
                            successMessage: 'Order marked as delivered',
                          ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentTeal,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    elevation: 0,
                  ),
                  icon: const Icon(Icons.check_rounded, size: 16),
                  label: const Text(
                    'Mark Delivered',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                )
              else
                OutlinedButton.icon(
                  onPressed: _isUpdating
                      ? null
                      : () => _updateDelivery(
                            deliveryStatus: 'scheduled',
                            successMessage: 'Delivery marked as scheduled',
                          ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  icon: const Icon(Icons.undo_rounded, size: 15),
                  label: const Text(
                    'Mark Scheduled',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _isUpdating ? null : _pickDeliveryDate,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                icon: const Icon(Icons.calendar_today_outlined, size: 14),
                label: const Text(
                  'Edit Date',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: _isUpdating
                    ? null
                    : () => _updateDelivery(
                          clearDeliveryDate: true,
                          successMessage: 'Delivery date removed',
                        ),
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.accentRose,
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text(
                  'Remove',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

