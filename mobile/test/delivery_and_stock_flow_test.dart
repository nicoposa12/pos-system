import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:tindako/core/app_theme.dart';
import 'package:tindako/models/product.dart';
import 'package:tindako/models/stock_movement.dart';
import 'package:tindako/models/transaction.dart';
import 'package:tindako/models/user.dart';
import 'package:tindako/providers/auth_provider.dart';
import 'package:tindako/providers/product_provider.dart';
import 'package:tindako/providers/settings_provider.dart';
import 'package:tindako/providers/stock_movement_provider.dart';
import 'package:tindako/providers/transaction_provider.dart';
import 'package:tindako/screens/best_sellers_screen.dart';
import 'package:tindako/screens/product_list_screen.dart';
import 'package:tindako/screens/transaction_history_screen.dart';
import 'package:tindako/services/pdf_service.dart';
import 'package:tindako/widgets/receipt_dialog.dart';

class _FakeAuthProvider extends ChangeNotifier implements AuthProvider {
  @override
  User? get currentUser => User(
    id: 1,
    username: 'store1',
    fullName: 'Jicca Store',
    createdAt: DateTime.now(),
  );
  @override
  bool get isLoggedIn => true;
  @override
  bool get isLoading => false;
  @override
  bool get isInitializing => false;
  @override
  bool get isLocked => false;
  @override
  bool get hasRegisteredUsers => true;
  @override
  bool get preferPinLogin => false;
  @override
  String? get errorMessage => null;
  @override
  bool get isAdmin => false;
  @override
  String? get deviceAccountUsername => 'store1';
  @override
  bool get isDeviceConfigured => true;
  @override
  int get failedPinAttempts => 0;
  @override
  bool get isPinLockedOut => false;
  @override
  int get pinLockoutSecondsRemaining => 0;
  @override
  bool get isLastPinErrorConnection => false;
  @override
  void setPreferPinLogin(bool value) {}
  @override
  void lock() {}
  @override
  Future<void> reloadCurrentUser() async {}
  @override
  Future<String?> updateProfile({
    String? fullName,
    String? email,
    String? imageFilePath,
    bool removeImage = false,
  }) async => null;
  @override
  Future<bool> login(String username, String password) async => true;
  @override
  Future<bool> loginWithPin(String pin) async => true;
  @override
  Future<bool> verifyPin(String pin) async => true;
  @override
  Future<bool> updatePin(String newPin) async => true;
  @override
  Future<bool> changePassword(
    String currentPassword,
    String newPassword,
  ) async => true;
  @override
  Future<bool> register(
    String username,
    String password,
    String fullName, {
    String? pin,
    String? email,
    String role = 'client',
  }) async => true;
  @override
  Future<void> logout() async {}
}

class _FakeProductProvider extends ProductProvider {
  final List<Product> _seed;
  _FakeProductProvider(this._seed);

  @override
  List<Product> get allProducts => List.unmodifiable(_seed);
  @override
  List<Product> get products => List.unmodifiable(_seed);
  @override
  List<Product> get lowStockProducts =>
      _seed.where((p) => p.stock <= 5).toList();
  @override
  Future<void> fetchProducts({bool silent = false}) async {}
}

class _FakeTransactionProvider extends TransactionProvider {
  final List<SaleTransaction> _seed;
  _FakeTransactionProvider(this._seed);

  @override
  List<SaleTransaction> get transactions => List.unmodifiable(_seed);
  @override
  Future<void> fetchTransactions({bool silent = false}) async {}
}

class _FakeStockMovementProvider extends StockMovementProvider {
  final List<StockMovement> _seed;
  _FakeStockMovementProvider(this._seed);

  @override
  List<StockMovement> get movements => List.unmodifiable(_seed);
  @override
  List<StockMovement> get deliveries =>
      List.unmodifiable(_seed.where((m) => m.isDelivery));
  @override
  bool get hasLoaded => true;
  @override
  Future<void> fetchMovements({bool silent = false}) async {}
  @override
  Future<void> refreshMovements({bool silent = false}) async {}
}

Widget _wrapTest({
  required Widget child,
  List<Product> products = const [],
  List<SaleTransaction> transactions = const [],
  List<StockMovement> movements = const [],
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>(create: (_) => _FakeAuthProvider()),
      ChangeNotifierProvider<ProductProvider>(
        create: (_) => _FakeProductProvider(products),
      ),
      ChangeNotifierProvider<TransactionProvider>(
        create: (_) => _FakeTransactionProvider(transactions),
      ),
      ChangeNotifierProvider<StockMovementProvider>(
        create: (_) => _FakeStockMovementProvider(movements),
      ),
      ChangeNotifierProvider<SettingsProvider>(
        create: (_) => SettingsProvider(),
      ),
    ],
    child: MaterialApp(theme: AppTheme.lightTheme, home: child),
  );
}

void main() {
  group('Date-only parsing & model serialization', () {
    test('parseDateOnly and formatDateOnly round-trip without timezone shift', () {
      final parsed = parseDateOnly('2026-12-23');
      expect(parsed, DateTime(2026, 12, 23));
      expect(formatDateOnly(parsed!), '2026-12-23');

      final fromIso = parseDateOnly('2026-12-25T00:00:00.000000Z');
      expect(fromIso, DateTime(2026, 12, 25));
      expect(parseDateOnly(null), isNull);
      expect(parseDateOnly(''), isNull);
    });

    test('Product and SaleTransaction parse delivery fields cleanly', () {
      final product = Product.fromJson({
        'id': 1,
        'user_id': 1,
        'name': 'Coke 1.5L',
        'price': 65,
        'cost_price': 50,
        'stock': 18,
        'last_delivery_date': '2026-12-22',
      });
      expect(product.lastDeliveryDate, DateTime(2026, 12, 22));
      expect(product.copyWith(clearLastDeliveryDate: true).lastDeliveryDate, isNull);

      final tx = SaleTransaction.fromJson({
        'id': 10,
        'order_number': 5,
        'user_id': 1,
        'total_amount': 130,
        'payment_method': 'cash',
        'delivery_date': '2026-12-25',
        'delivery_status': 'scheduled',
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'items': [],
      });
      expect(tx.hasDelivery, isTrue);
      expect(tx.isDeliveryScheduled, isTrue);
      expect(tx.isDeliveryCompleted, isFalse);
      expect(tx.deliveryDate, DateTime(2026, 12, 25));
    });
  });

  group('Beginning & Ending Stock computation', () {
    final today = DateTime(2026, 12, 23, 10, 0);
    final yesterday = DateTime(2026, 12, 22, 15, 0);

    test('same-day sale without delivery computes Beg 20, Sold 2, End 18', () {
      final txs = [
        SaleTransaction(
          id: 1,
          userId: 1,
          totalAmount: 50,
          date: today,
          items: [
            {'product_id': 1, 'product_name': 'Coke', 'quantity': 2, 'subtotal': 50.0},
          ],
        ),
      ];

      final flow = computeProductStockFlow(
        productId: 1,
        currentStock: 18,
        periodSoldQty: 2,
        allTransactions: txs,
        allMovements: const [],
        periodStartDay: today,
        periodEndDay: today,
      );

      expect(flow.beginningStock, 20.0);
      expect(flow.deliveredQty, 0.0);
      expect(flow.soldQty, 2.0);
      expect(flow.endingStock, 18.0);
    });

    test('same-day delivery + sale computes Beg 10, +20 Del, Sold 5, End 25', () {
      final txs = [
        SaleTransaction(
          id: 1,
          userId: 1,
          totalAmount: 125,
          date: today,
          items: [
            {'product_id': 1, 'product_name': 'Coke', 'quantity': 5, 'subtotal': 125.0},
          ],
        ),
      ];
      final movements = [
        StockMovement(
          id: 1,
          userId: 1,
          productId: 1,
          type: 'delivery',
          quantity: 20,
          deliveryDate: DateTime(2026, 12, 23),
          createdAt: today,
        ),
      ];

      final flow = computeProductStockFlow(
        productId: 1,
        currentStock: 25,
        periodSoldQty: 5,
        allTransactions: txs,
        allMovements: movements,
        periodStartDay: today,
        periodEndDay: today,
      );

      expect(flow.beginningStock, 10.0);
      expect(flow.deliveredQty, 20.0);
      expect(flow.soldQty, 5.0);
      expect(flow.endingStock, 25.0);
    });

    test('historical yesterday report reconstructs exact Beg & End after today activity', () {
      // Yesterday: started with 20, sold 4 -> ended yesterday with 16.
      // Today: delivered +10, sold 6, adjusted -1 -> live stock now 19.
      final txs = [
        SaleTransaction(
          id: 1,
          userId: 1,
          totalAmount: 100,
          date: yesterday,
          items: [
            {'product_id': 1, 'product_name': 'Coke', 'quantity': 4, 'subtotal': 100.0},
          ],
        ),
        SaleTransaction(
          id: 2,
          userId: 1,
          totalAmount: 150,
          date: today,
          items: [
            {'product_id': 1, 'product_name': 'Coke', 'quantity': 6, 'subtotal': 150.0},
          ],
        ),
      ];
      final movements = [
        StockMovement(
          id: 1,
          userId: 1,
          productId: 1,
          type: 'delivery',
          quantity: 10,
          deliveryDate: DateTime(2026, 12, 23),
          createdAt: today,
        ),
        StockMovement(
          id: 2,
          userId: 1,
          productId: 1,
          type: 'adjustment',
          quantity: -1,
          deliveryDate: DateTime(2026, 12, 23),
          createdAt: today,
        ),
      ];

      final yesterdayFlow = computeProductStockFlow(
        productId: 1,
        currentStock: 19,
        periodSoldQty: 4,
        allTransactions: txs,
        allMovements: movements,
        periodStartDay: yesterday,
        periodEndDay: yesterday,
      );

      expect(yesterdayFlow.beginningStock, 20.0);
      expect(yesterdayFlow.deliveredQty, 0.0);
      expect(yesterdayFlow.soldQty, 4.0);
      expect(yesterdayFlow.endingStock, 16.0);
    });
  });

  group('Responsive UI & PDF integration on 320x568', () {
    testWidgets('BestSellersScreen displays Beg, +Del, and Ending stock pills and builds PDF bytes', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 10, 0);
      final products = [
        Product(
          id: 1,
          userId: 1,
          name: 'Coke Mismo',
          category: 'Drinks',
          price: 25,
          costPrice: 17,
          stock: 25,
          lastDeliveryDate: DateTime(now.year, now.month, now.day),
          unit: 'pcs',
          createdAt: today,
        ),
      ];
      final transactions = [
        SaleTransaction.fromJson({
          'id': 1,
          'order_number': 1,
          'user_id': 1,
          'total_amount': 125.0,
          'payment_method': 'cash',
          'created_at': today.toUtc().toIso8601String(),
          'items': [
            {
              'product_id': 1,
              'quantity': 5,
              'subtotal': 125.0,
              'unit_cost': 17.0,
              'product': {'id': 1, 'name': 'Coke Mismo', 'category': 'Drinks'},
            },
          ],
          'returns': [],
        }),
      ];
      final movements = [
        StockMovement(
          id: 1,
          userId: 1,
          productId: 1,
          productName: 'Coke Mismo',
          productUnit: 'pcs',
          type: 'delivery',
          quantity: 20,
          stockBefore: 10,
          stockAfter: 30,
          supplierName: 'Puregold',
          deliveryDate: DateTime(now.year, now.month, now.day),
          createdAt: today,
        ),
      ];

      await tester.pumpWidget(
        _wrapTest(
          child: const BestSellersScreen(initialPeriod: BestSellersPeriod.daily),
          products: products,
          transactions: transactions,
          movements: movements,
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
      await tester.pumpAndSettle();

      expect(find.text('Beg 10'), findsOneWidget);
      expect(find.text('+20 Del'), findsOneWidget);
      expect(find.text('25 pcs left'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap card to inspect Beginning/Delivered/Sold/Ending breakdown
      await tester.tap(find.text('Coke Mismo'));
      await tester.pumpAndSettle();

      expect(find.text('Beginning Stock'), findsOneWidget);
      expect(find.text('Delivered'), findsOneWidget);
      expect(find.text('Ending Stock'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Verify Best Sellers PDF builds cleanly with stockFlowsByProductId
      final pdfBytes = await PdfService.buildBestSellersReportPdfBytes(
        items: [
          {
            'product_id': 1,
            'name': 'Coke Mismo',
            'category': 'Drinks',
            'total_sold': 5.0,
            'total_revenue': 125.0,
            'total_cost': 85.0,
            'total_profit': 40.0,
            'has_cost_data': true,
            'order_count': 1,
          },
        ],
        periodTypeLabel: 'Daily',
        periodRangeLabel: 'Today',
        sortLabel: 'Most Sold',
        storeName: 'Jicca Store',
        storeAddress: 'Manila, PH',
        productsById: {1: products.first},
        stockFlowsByProductId: const {
          1: ProductStockFlow(
            beginningStock: 10,
            deliveredQty: 20,
            adjustmentQty: 0,
            soldQty: 5,
            endingStock: 25,
          ),
        },
      );
      expect(pdfBytes.length, greaterThan(1000));
      expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
    });

    testWidgets('ProductListScreen shows delivery date chip, searchable deliveries log, and Record Delivery smart suggestions on 320x568', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final delDate = DateTime(now.year, now.month, now.day);
      final products = [
        Product(
          id: 1,
          userId: 1,
          name: 'Jasmine Rice',
          category: 'Grains',
          price: 60,
          costPrice: 48,
          stock: 30,
          lastDeliveryDate: delDate,
          unit: 'kg',
          barcode: '4800012345',
          createdAt: now,
        ),
        Product(
          id: 2,
          userId: 1,
          name: 'Coke Mismo',
          category: 'Drinks',
          price: 25,
          costPrice: 17,
          stock: 2,
          unit: 'pcs',
          createdAt: now,
        ),
        Product(
          id: 3,
          userId: 1,
          name: 'Red Horse 1L',
          category: 'Drinks',
          price: 120,
          costPrice: 95,
          stock: 0,
          unit: 'bottle',
          createdAt: now,
        ),
      ];
      final movements = [
        StockMovement(
          id: 1,
          userId: 1,
          productId: 1,
          productName: 'Jasmine Rice',
          productUnit: 'kg',
          productCategory: 'Grains',
          type: 'delivery',
          quantity: 15,
          stockBefore: 15,
          stockAfter: 30,
          unitCost: 48,
          supplierName: 'Rice Mill Co',
          deliveryDate: delDate,
          createdAt: now,
        ),
        StockMovement(
          id: 2,
          userId: 1,
          productId: 2,
          productName: 'Coke Mismo',
          productUnit: 'pcs',
          productCategory: 'Drinks',
          type: 'adjustment',
          quantity: -2,
          stockBefore: 4,
          stockAfter: 2,
          deliveryDate: DateTime(now.year - 1, 5, 10),
          notes: 'Damaged bottles',
          createdAt: DateTime(now.year - 1, 5, 10),
        ),
      ];

      await tester.pumpWidget(
        _wrapTest(
          child: const ProductListScreen(),
          products: products,
          movements: movements,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Del: ${DateFormat('MMM d').format(delDate)}'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Open Supplier Deliveries sheet and verify search, category, period, and Print PDF
      await tester.tap(find.byTooltip('Supplier Deliveries'));
      await tester.pumpAndSettle();

      expect(find.text('Supplier Deliveries'), findsOneWidget);
      expect(find.text('+15 kg'), findsOneWidget);
      expect(find.text('Print PDF'), findsOneWidget);

      // Switch to All Logs -> shows both Jasmine Rice (+15 kg) and Coke Mismo (-2 pcs)
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('All Logs'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('-2 pcs'),
        120,
        scrollable: find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(find.text('-2 pcs'), findsOneWidget);

      // Filter by category "Drinks" inside All Logs -> hides Grains delivery, keeps Drinks adjustment
      final drinksChip = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Drinks'),
      );
      await tester.ensureVisible(drinksChip);
      await tester.tap(drinksChip);
      await tester.pumpAndSettle();
      expect(find.text('-2 pcs'), findsOneWidget);
      expect(find.text('+15 kg'), findsNothing);

      // Reset category to All and test Daily / Weekly / Monthly / Yearly period chips
      final catAllChip = find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.text('All'),
          )
          .last;
      await tester.ensureVisible(catAllChip);
      await tester.tap(catAllChip);
      await tester.pumpAndSettle();

      for (final periodLabel in const ['Daily', 'Weekly', 'Monthly', 'Yearly']) {
        final periodChip = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(periodLabel),
        );
        await tester.ensureVisible(periodChip);
        await tester.tap(periodChip);
        await tester.pumpAndSettle();
        expect(find.text('+15 kg'), findsOneWidget);
        expect(find.text('-2 pcs'), findsNothing);
        expect(tester.takeException(), isNull);
      }

      // Step Yearly backward (<) to last year -> finds last year's Coke Mismo adjustment!
      final prevBtn = find.byTooltip('Previous');
      await tester.ensureVisible(prevBtn);
      await tester.tap(prevBtn);
      await tester.pumpAndSettle();
      expect(find.text('-2 pcs'), findsOneWidget);
      expect(find.text('+15 kg'), findsNothing);

      // Step Yearly forward (>) back to current year -> finds Jasmine Rice delivery!
      final nextBtn = find.byTooltip('Next');
      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();
      expect(find.text('+15 kg'), findsOneWidget);

      // Back to Deliveries tab + test search
      final deliveriesChip = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Deliveries'),
      );
      await tester.ensureVisible(deliveriesChip);
      await tester.tap(deliveriesChip);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextField),
        ),
        'Rice Mill',
      );
      await tester.pumpAndSettle();
      expect(find.text('+15 kg'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Verify Stock Movements PDF builds cleanly for both Deliveries & All Logs
      for (final deliveriesOnly in const [true, false]) {
        final bytes = await PdfService.buildStockMovementsReportPdfBytes(
          movements: deliveriesOnly ? [movements.first] : movements,
          deliveriesOnly: deliveriesOnly,
          periodTypeLabel: 'Monthly',
          periodRangeLabel: DateFormat('MMMM yyyy').format(now),
          categoryLabel: 'Grains',
          storeName: 'LAKLAK EN RELAX',
          storeAddress: '',
          storePhone: '',
          productsById: {for (final p in products) p.id!: p},
        );
        expect(bytes.length, greaterThan(1000));
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      }

      // Open Record Stock Delivery sheet -> smart suggestions prioritize Out/Low stock
      await tester.tap(find.text('Record Delivery'));
      await tester.pumpAndSettle();

      expect(find.text('Record Stock Delivery'), findsOneWidget);
      expect(find.text('Smart Suggestions'), findsOneWidget);
      // Out-of-stock Red Horse 1L is pre-selected first by smart priority
      expect(find.text('Stock: 0 bottle'), findsOneWidget);
      // Recent supplier chip appears for one-tap fill
      expect(find.text('Rice Mill Co'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Search for Jasmine Rice by name/barcode inside Record Delivery picker
      final searchBox = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.widgetWithText(
          TextField,
          'Search product, category, or barcode...',
        ),
      );
      await tester.enterText(searchBox, 'Jasmine');
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Jasmine Rice'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Stock: 30 kg'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TransactionHistoryScreen filters Delivery orders, shows OrderDeliverySection, ReceiptDialog, and Sales Report PDF on 320x568', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final delDate = DateTime(now.year, now.month, now.day + 2);
      final deliveryTx = SaleTransaction.fromJson({
        'id': 1,
        'order_number': 201,
        'user_id': 1,
        'total_amount': 150.0,
        'discount': 0.0,
        'cash_received': 150.0,
        'change_amount': 0.0,
        'payment_method': 'cash',
        'delivery_date': formatDateOnly(delDate),
        'delivery_status': 'scheduled',
        'created_at': now.toUtc().toIso8601String(),
        'items': [
          {
            'product_id': 1,
            'quantity': 3,
            'subtotal': 150.0,
            'unit_cost': 35.0,
            'product': {'id': 1, 'name': 'Water Gallon'},
          },
        ],
        'returns': [],
      });
      final walkInTx = SaleTransaction.fromJson({
        'id': 2,
        'order_number': 202,
        'user_id': 1,
        'total_amount': 50.0,
        'payment_method': 'cash',
        'created_at': now.toUtc().toIso8601String(),
        'items': [],
        'returns': [],
      });

      await tester.pumpWidget(
        _wrapTest(
          child: const TransactionHistoryScreen(
            initialFilter: TransactionFilter.all,
          ),
          transactions: [deliveryTx, walkInTx],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Order #201'), findsOneWidget);
      expect(find.text('Order #202'), findsOneWidget);
      expect(
        find.text('Del: ${DateFormat('MMM d').format(delDate)}'),
        findsOneWidget,
      );

      // Scroll filter chips row and tap Delivery filter
      await tester.scrollUntilVisible(
        find.text('Delivery'),
        150,
        scrollable: find.byType(Scrollable).at(1),
      );
      await tester.tap(find.text('Delivery'));
      await tester.pumpAndSettle();

      expect(find.text('Order #201'), findsOneWidget);
      expect(find.text('Order #202'), findsNothing);
      expect(tester.takeException(), isNull);

      // Open Order Details to verify Customer Delivery card
      await tester.tap(find.text('Order #201'));
      await tester.pumpAndSettle();

      expect(find.text('CUSTOMER DELIVERY'), findsOneWidget);
      expect(find.text('SCHEDULED'), findsOneWidget);
      expect(find.text('Mark Delivered'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Verify ReceiptDialog shows delivery date cleanly
      await tester.pumpWidget(
        _wrapTest(
          child: ReceiptDialog(
            transaction: deliveryTx,
            items: deliveryTx.items,
            storeName: 'Jicca Store',
            storeAddress: 'Manila, PH',
            storePhone: '09171234567',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Delivery'), findsOneWidget);
      expect(
        find.text(DateFormat('MMM dd, yyyy').format(delDate)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Verify Receipt PDF and Sales Report PDF build cleanly with delivery data
      final receiptPdf = await PdfService.buildReceiptPdfBytes(
        transaction: deliveryTx,
        items: deliveryTx.items,
        user: null,
        storeName: 'Jicca Store',
        storeAddress: 'Manila, PH',
      );
      expect(receiptPdf.length, greaterThan(1000));
      expect(String.fromCharCodes(receiptPdf.take(5)), '%PDF-');

      final salesPdf = await PdfService.buildSalesReportPdfBytes(
        transactions: [deliveryTx, walkInTx],
        periodLabel: 'All Sales Records',
        storeName: 'Jicca Store',
        storeAddress: 'Manila, PH',
      );
      expect(salesPdf.length, greaterThan(1000));
      expect(String.fromCharCodes(salesPdf.take(5)), '%PDF-');
    });
  });
}
