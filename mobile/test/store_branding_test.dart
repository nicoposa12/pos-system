import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tindako/core/app_theme.dart';
import 'package:tindako/models/product.dart';
import 'package:tindako/models/transaction.dart';
import 'package:tindako/models/user.dart';
import 'package:tindako/providers/settings_provider.dart';
import 'package:tindako/services/pdf_service.dart';
import 'package:tindako/widgets/receipt_dialog.dart';

void main() {
  group('Per-store name & settings defaults', () {
    test('uses each store account name instead of legacy Mini-Store placeholders', () async {
      SharedPreferences.setMockInitialValues({
        // Simulate legacy placeholders saved on an older install for store #10
        'storeName_10': 'Mini-Store',
        'storeAddress_10': 'Your Address Here',
        'storePhone_10': '09XX XXX XXXX',
        // Store #20 saved its own real custom details
        'storeName_20': 'Jicca Mini Mart',
        'storeAddress_20': 'Poblacion, Cebu',
        'storePhone_20': '0917 123 4567',
      });

      final settings = SettingsProvider();

      // Store #10 logs in -> legacy placeholders are stripped, account name is used
      settings.setUserId(10, defaultStoreName: 'LAKLAK EN RELAX');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(settings.storeName, 'LAKLAK EN RELAX');
      expect(settings.effectiveStoreName('LAKLAK EN RELAX'), 'LAKLAK EN RELAX');
      expect(settings.storeAddress, '');
      expect(settings.storePhone, '');

      // Store #20 logs in -> keeps its own saved custom name, address, and phone
      settings.setUserId(20, defaultStoreName: 'Jicca Store');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(settings.storeName, 'Jicca Mini Mart');
      expect(settings.effectiveStoreName('Jicca Store'), 'Jicca Mini Mart');
      expect(settings.storeAddress, 'Poblacion, Cebu');
      expect(settings.storePhone, '0917 123 4567');

      // Store #30 logs in fresh (no SharedPreferences keys yet) -> uses its own name
      settings.setUserId(30, defaultStoreName: 'Aling Nena Store');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(settings.storeName, 'Aling Nena Store');
      expect(settings.storeAddress, '');
      expect(settings.storePhone, '');

      // Logout clears store-specific data cleanly
      settings.setUserId(null);
      expect(settings.storeName, '');
      expect(settings.storeAddress, '');
      expect(settings.storePhone, '');
    });

    testWidgets('ReceiptDialog displays store name and hides blank address/phone placeholders', (
      tester,
    ) async {
      final now = DateTime.now();
      final user = User(
        id: 10,
        username: 'laklakenrelax',
        fullName: 'LAKLAK EN RELAX',
        createdAt: now,
      );
      final tx = SaleTransaction(
        id: 703,
        orderNumber: 703,
        userId: 10,
        totalAmount: 1360.0,
        cashReceived: 1360.0,
        change: 0.0,
        paymentMethod: 'cash',
        date: now,
      );
      final items = [
        {'product_name': 'RED HORSE 1000ML', 'quantity': 1, 'subtotal': 670.0},
        {'product_name': 'RED HORSE 500', 'quantity': 1, 'subtotal': 690.0},
      ];

      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>(
          create: (_) => SettingsProvider(),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: ReceiptDialog(
              transaction: tx,
              items: items,
              user: user,
              storeName: 'LAKLAK EN RELAX',
              storeAddress: '',
              storePhone: '',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('LAKLAK EN RELAX'), findsWidgets);
      expect(find.text('MINI-STORE'), findsNothing);
      expect(find.text('Your Address Here'), findsNothing);
      expect(find.textContaining('09XX XXX XXXX'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('All PDF generators build valid PDFs with custom store name and blank optional address/phone', () async {
      final now = DateTime.now();
      final user = User(
        id: 10,
        username: 'laklakenrelax',
        fullName: 'LAKLAK EN RELAX',
        createdAt: now,
      );
      final tx = SaleTransaction(
        id: 703,
        orderNumber: 703,
        userId: 10,
        totalAmount: 670.0,
        cashReceived: 700.0,
        change: 30.0,
        paymentMethod: 'cash',
        date: now,
      );
      final product = Product(
        id: 1,
        userId: 10,
        name: 'RED HORSE 1000ML',
        category: 'Drinks',
        price: 670.0,
        costPrice: 650.0,
        stock: 15,
        unit: 'case',
        createdAt: now,
      );

      final receiptBytes = await PdfService.buildReceiptPdfBytes(
        transaction: tx,
        items: const [
          {'product_name': 'RED HORSE 1000ML', 'quantity': 1, 'subtotal': 670.0},
        ],
        user: user,
        storeName: 'LAKLAK EN RELAX',
        storeAddress: '',
        storePhone: '',
      );
      expect(receiptBytes.length, greaterThan(1000));
      expect(String.fromCharCodes(receiptBytes.take(5)), '%PDF-');

      final salesBytes = await PdfService.buildSalesReportPdfBytes(
        transactions: [tx],
        periodLabel: 'Today',
        storeName: 'LAKLAK EN RELAX',
        storeAddress: '',
        storePhone: '',
      );
      expect(salesBytes.length, greaterThan(1000));
      expect(String.fromCharCodes(salesBytes.take(5)), '%PDF-');

      final bestSellersBytes = await PdfService.buildBestSellersReportPdfBytes(
        items: const [
          {
            'product_id': 1,
            'name': 'RED HORSE 1000ML',
            'category': 'Drinks',
            'total_sold': 1.0,
            'total_revenue': 670.0,
            'total_cost': 650.0,
            'total_profit': 20.0,
            'has_cost_data': true,
            'order_count': 1,
          },
        ],
        periodTypeLabel: 'Daily',
        periodRangeLabel: 'Today',
        sortLabel: 'Most Sold',
        storeName: 'LAKLAK EN RELAX',
        storeAddress: '',
        storePhone: '',
        productsById: {1: product},
      );
      expect(bestSellersBytes.length, greaterThan(1000));
      expect(String.fromCharCodes(bestSellersBytes.take(5)), '%PDF-');

      final inventoryBytes = await PdfService.buildInventoryReportPdfBytes(
        products: [product],
        filterLabel: 'All Items',
        sortLabel: 'Name (A-Z)',
        storeName: 'LAKLAK EN RELAX',
        storeAddress: '',
        storePhone: '',
      );
      expect(inventoryBytes.length, greaterThan(1000));
      expect(String.fromCharCodes(inventoryBytes.take(5)), '%PDF-');
    });
  });
}
