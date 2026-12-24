import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../core/app_theme.dart';
import '../models/product.dart';
import '../providers/auth_provider.dart';
import '../providers/product_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/stock_movement_provider.dart';
import '../services/pdf_service.dart';
import '../widgets/app_toast.dart';
import '../widgets/period_picker_dialogs.dart';
import '../widgets/product_image_view.dart';
import '../widgets/order_details_modal.dart';
import '../widgets/skeleton.dart';
import 'add_edit_product_screen.dart';
import 'scanner_screen.dart';

enum StockFilter { all, inStock, lowStock, outOfStock }

enum InventorySort { nameAsc, stockLowFirst, priceHighFirst, profitHighFirst }

enum _DeliveryLogPeriod { all, daily, weekly, monthly, yearly }

class ProductListScreen extends StatefulWidget {
  final ValueNotifier<StockFilter?>? filterRequest;

  const ProductListScreen({super.key, this.filterRequest});

  @override
  State<ProductListScreen> createState() => _ProductListScreenState();
}

class _ProductListScreenState extends State<ProductListScreen> {
  late final TextEditingController _searchController;
  String _searchQuery = '';
  String _selectedCategory = 'All';
  StockFilter _stockFilter = StockFilter.all;
  InventorySort _sortBy = InventorySort.nameAsc;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    widget.filterRequest?.addListener(_handleExternalFilter);
    if (widget.filterRequest?.value != null) {
      _stockFilter = widget.filterRequest!.value!;
      widget.filterRequest!.value = null;
    }
    Future.microtask(() {
      if (!mounted) return;
      context.read<ProductProvider>().fetchProducts();
    });
  }

  @override
  void didUpdateWidget(covariant ProductListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filterRequest != widget.filterRequest) {
      oldWidget.filterRequest?.removeListener(_handleExternalFilter);
      widget.filterRequest?.addListener(_handleExternalFilter);
    }
  }

  void _handleExternalFilter() {
    final requested = widget.filterRequest?.value;
    if (requested != null && mounted) {
      setState(() {
        _stockFilter = requested;
        _selectedCategory = 'All';
        _searchQuery = '';
        _searchController.clear();
      });
      widget.filterRequest?.value = null;
    }
  }

  @override
  void dispose() {
    widget.filterRequest?.removeListener(_handleExternalFilter);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _scanBarcode() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => const ScannerScreen(title: 'Scan Product'),
      ),
    );
    if (code == null || code.isEmpty || !mounted) return;
    final handled = await handleOrderBarcodeScan(context, code);
    if (handled || !mounted) return;
    setState(() {
      _searchController.text = code;
      _searchQuery = code;
    });
  }

  List<Product> _filterAndSort(List<Product> all) => _filterAndSortWith(
    all,
    stockFilter: _stockFilter,
    category: _selectedCategory,
    searchQuery: _searchQuery,
  );

  List<Product> _filterAndSortWith(
    List<Product> all, {
    required StockFilter stockFilter,
    required String category,
    String searchQuery = '',
  }) {
    Iterable<Product> result = all;

    if (category != 'All') {
      result = result.where((p) => p.category == category);
    }

    switch (stockFilter) {
      case StockFilter.inStock:
        result = result.where((p) => p.stock > 5);
        break;
      case StockFilter.lowStock:
        result = result.where((p) => p.stock > 0 && p.stock <= 5);
        break;
      case StockFilter.outOfStock:
        result = result.where((p) => p.stock <= 0);
        break;
      case StockFilter.all:
        break;
    }

    if (searchQuery.trim().isNotEmpty) {
      final q = searchQuery.trim().toLowerCase();
      result = result.where(
        (p) =>
            p.name.toLowerCase().contains(q) ||
            (p.category?.toLowerCase().contains(q) ?? false) ||
            (p.barcode?.toLowerCase().contains(q) ?? false),
      );
    }

    final list = result.toList();
    switch (_sortBy) {
      case InventorySort.nameAsc:
        list.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
        break;
      case InventorySort.stockLowFirst:
        list.sort((a, b) => a.stock.compareTo(b.stock));
        break;
      case InventorySort.priceHighFirst:
        list.sort((a, b) => b.price.compareTo(a.price));
        break;
      case InventorySort.profitHighFirst:
        list.sort((a, b) {
          final pa = a.unitProfit;
          final pb = b.unitProfit;
          if (pa == null && pb == null) {
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }
          if (pa == null) return 1;
          if (pb == null) return -1;
          return pb.compareTo(pa);
        });
        break;
    }
    return list;
  }

  String _stockFilterLabel(StockFilter filter) {
    switch (filter) {
      case StockFilter.all:
        return 'All Items';
      case StockFilter.inStock:
        return 'Healthy';
      case StockFilter.lowStock:
        return 'Low Stock';
      case StockFilter.outOfStock:
        return 'Out of Stock';
    }
  }

  Color _stockFilterColor(StockFilter filter) {
    switch (filter) {
      case StockFilter.all:
        return AppTheme.accentOrange;
      case StockFilter.inStock:
        return AppTheme.accentTeal;
      case StockFilter.lowStock:
        return AppTheme.accentAmber;
      case StockFilter.outOfStock:
        return AppTheme.accentRose;
    }
  }

  String _sortLabel(InventorySort sort) {
    switch (sort) {
      case InventorySort.nameAsc:
        return 'Name (A-Z)';
      case InventorySort.stockLowFirst:
        return 'Stock (Lowest first)';
      case InventorySort.priceHighFirst:
        return 'Price (Highest first)';
      case InventorySort.profitHighFirst:
        return 'Profit (Highest first)';
    }
  }

  String _inventoryExportFileName(StockFilter filter) {
    final slug = switch (filter) {
      StockFilter.all => 'All_Items',
      StockFilter.inStock => 'Healthy',
      StockFilter.lowStock => 'Low_Stock',
      StockFilter.outOfStock => 'Out_of_Stock',
    };
    final dateTag = DateFormat('yyyy-MM-dd').format(DateTime.now());
    return 'TindaKo_Inventory_${slug}_$dateTag.pdf';
  }

  Future<void> _showExportInventoryPdfSheet({
    required BuildContext context,
    required List<Product> allProducts,
    required List<String> categories,
  }) async {
    StockFilter exportFilter = _stockFilter;
    String exportCategory = _selectedCategory;
    bool isExporting = false;
    final isDesktop =
        !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final theme = Theme.of(modalCtx);
            final categoryFilteredBase = exportCategory == 'All'
                ? allProducts
                : allProducts
                      .where((p) => p.category == exportCategory)
                      .toList();
            final exportProducts = _filterAndSortWith(
              allProducts,
              stockFilter: exportFilter,
              category: exportCategory,
              searchQuery: _searchQuery,
            );

            int countFor(StockFilter f) {
              return _filterAndSortWith(
                categoryFilteredBase,
                stockFilter: f,
                category: 'All',
                searchQuery: _searchQuery,
              ).length;
            }

            final totalUnits = exportProducts.fold<double>(
              0.0,
              (sum, p) => sum + p.stock,
            );
            final retailValue = exportProducts.fold<double>(
              0.0,
              (sum, p) => sum + p.stockRetailValue,
            );
            final hasCostData = exportProducts.any((p) => p.costPrice != null);
            final potentialProfit = exportProducts.fold<double>(
              0.0,
              (sum, p) => sum + (p.potentialStockProfit ?? 0.0),
            );

            Future<void> runExport({required bool saveToFile}) async {
              if (isExporting || exportProducts.isEmpty) return;
              setModalState(() => isExporting = true);
              try {
                final settings = context.read<SettingsProvider>();
                final auth = context.read<AuthProvider>();
                final resolvedStoreName = settings.effectiveStoreName(
                  auth.currentUser?.fullName,
                );
                final filterLabel = _stockFilterLabel(exportFilter);
                final fileName = _inventoryExportFileName(exportFilter);

                if (saveToFile) {
                  final saved = await PdfService.saveOrShareInventoryReport(
                    products: exportProducts,
                    filterLabel: filterLabel,
                    sortLabel: _sortLabel(_sortBy),
                    categoryLabel: exportCategory,
                    storeName: resolvedStoreName,
                    storeAddress: settings.storeAddress,
                    storePhone: settings.storePhone,
                    fileName: fileName,
                  );
                  if (saved != null && modalCtx.mounted) {
                    Navigator.of(sheetCtx).pop();
                    if (context.mounted) {
                      AppToast.show(
                        context,
                        message: saved == 'shared'
                            ? 'Inventory ($filterLabel) PDF ready to share'
                            : 'Saved PDF: $fileName',
                      );
                    }
                  }
                } else {
                  Navigator.of(sheetCtx).pop();
                  await PdfService.generateInventoryReport(
                    products: exportProducts,
                    filterLabel: filterLabel,
                    sortLabel: _sortLabel(_sortBy),
                    categoryLabel: exportCategory,
                    storeName: resolvedStoreName,
                    storeAddress: settings.storeAddress,
                    storePhone: settings.storePhone,
                    fileName: fileName,
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  AppToast.show(
                    context,
                    message: 'Failed to export PDF: $e',
                    isError: true,
                  );
                }
              } finally {
                if (modalCtx.mounted) {
                  setModalState(() => isExporting = false);
                }
              }
            }

            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 520,
                  maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.88,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    color: theme.cardTheme.color,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    border: Border.all(color: AppTheme.borderColor(sheetCtx)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(
                                color: AppTheme.borderColor(sheetCtx),
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: AppTheme.accentOrange.withValues(
                                    alpha: 0.12,
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.picture_as_pdf_rounded,
                                  color: AppTheme.accentOrange,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Export Inventory PDF',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Text(
                                      'Export All Items, Healthy, Low Stock, or Out of Stock',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () => Navigator.of(sheetCtx).pop(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          Text(
                            'STOCK FILTER',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                              color: AppTheme.mutedText(sheetCtx),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: StockFilter.values.map((filter) {
                              final selected = exportFilter == filter;
                              final accent = _stockFilterColor(filter);
                              final count = countFor(filter);
                              return ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                selected: selected,
                                showCheckmark: false,
                                onSelected: (_) {
                                  HapticFeedback.selectionClick();
                                  setModalState(() => exportFilter = filter);
                                },
                                selectedColor: accent,
                                backgroundColor: AppTheme.subtleSurface(
                                  sheetCtx,
                                ),
                                side: BorderSide(
                                  color: selected
                                      ? accent
                                      : AppTheme.borderColor(sheetCtx),
                                ),
                                label: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        color: selected ? Colors.white : accent,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '${_stockFilterLabel(filter)} ($count)',
                                    ),
                                  ],
                                ),
                                labelStyle: TextStyle(
                                  color: selected
                                      ? Colors.white
                                      : theme.colorScheme.onSurface,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  fontSize: 12.5,
                                ),
                              );
                            }).toList(),
                          ),

                          if (categories.length > 1) ...[
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Text(
                                  'Category:',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.mutedText(sheetCtx),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.subtleSurface(sheetCtx),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: AppTheme.borderColor(sheetCtx),
                                      ),
                                    ),
                                    child: DropdownButtonHideUnderline(
                                      child: DropdownButton<String>(
                                        value:
                                            categories.contains(exportCategory)
                                            ? exportCategory
                                            : 'All',
                                        isExpanded: true,
                                        isDense: true,
                                        items: categories
                                            .map(
                                              (c) => DropdownMenuItem(
                                                value: c,
                                                child: Text(
                                                  c == 'All'
                                                      ? 'All Categories'
                                                      : c,
                                                  style: const TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            )
                                            .toList(),
                                        onChanged: (val) {
                                          if (val != null) {
                                            setModalState(
                                              () => exportCategory = val,
                                            );
                                          }
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 14),

                          // Live Preview Summary
                          if (exportProducts.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppTheme.accentAmber.withValues(
                                  alpha: 0.12,
                                ),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AppTheme.accentAmber.withValues(
                                    alpha: 0.35,
                                  ),
                                ),
                              ),
                              child: const Row(
                                children: [
                                  Icon(
                                    Icons.info_outline_rounded,
                                    size: 18,
                                    color: AppTheme.accentAmber,
                                  ),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'No products match this stock filter. Pick another filter or category.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.subtleSurface(sheetCtx),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AppTheme.borderColor(sheetCtx),
                                ),
                              ),
                              child: Wrap(
                                spacing: 14,
                                runSpacing: 8,
                                alignment: WrapAlignment.spaceBetween,
                                children: [
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Products / Units',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.mutedText(sheetCtx),
                                        ),
                                      ),
                                      Text(
                                        '${exportProducts.length} items · ${formatQuantity(totalUnits)} units',
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: AppTheme.tabularFigures,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Retail Value',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.mutedText(sheetCtx),
                                        ),
                                      ),
                                      Text(
                                        '₱${NumberFormat('#,##0.00').format(retailValue)}',
                                        style: const TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.accentOrange,
                                          fontFeatures: AppTheme.tabularFigures,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (hasCostData)
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Potential Profit',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: AppTheme.mutedText(sheetCtx),
                                          ),
                                        ),
                                        Text(
                                          '${potentialProfit < 0 ? '-' : '+'}₱${NumberFormat('#,##0.00').format(potentialProfit.abs())}',
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w800,
                                            color: potentialProfit < 0
                                                ? AppTheme.accentRose
                                                : AppTheme.accentTeal,
                                            fontFeatures:
                                                AppTheme.tabularFigures,
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 18),

                          // Export Action Buttons
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed:
                                      (isExporting || exportProducts.isEmpty)
                                      ? null
                                      : () => runExport(saveToFile: true),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 44),
                                    foregroundColor: AppTheme.accentOrange,
                                    side: BorderSide(
                                      color: AppTheme.accentOrange.withValues(
                                        alpha: 0.45,
                                      ),
                                    ),
                                  ),
                                  icon: Icon(
                                    isDesktop
                                        ? Icons.download_rounded
                                        : Icons.share_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    isDesktop ? 'Save PDF' : 'Share PDF',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed:
                                      (isExporting || exportProducts.isEmpty)
                                      ? null
                                      : () => runExport(saveToFile: false),
                                  style: ElevatedButton.styleFrom(
                                    minimumSize: const Size(0, 44),
                                  ),
                                  icon: isExporting
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.print_rounded,
                                          size: 18,
                                        ),
                                  label: const Text('Print / Preview'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _resetFilters() {
    setState(() {
      _searchController.clear();
      _searchQuery = '';
      _selectedCategory = 'All';
      _stockFilter = StockFilter.all;
    });
  }

  StockMovementProvider? _maybeStockMovementProvider(
    BuildContext context, {
    bool listen = false,
  }) {
    try {
      return Provider.of<StockMovementProvider>(context, listen: listen);
    } on ProviderNotFoundException {
      return null;
    }
  }

  Future<void> _showRecordDeliverySheet(
    BuildContext context,
    List<Product> allProducts, {
    Product? initialProduct,
  }) async {
    final stockProvider = _maybeStockMovementProvider(context);
    if (stockProvider == null) {
      AppToast.show(
        context,
        message: 'Delivery log service is not available.',
        isError: true,
      );
      return;
    }

    final validProducts = allProducts.where((p) => p.id != null).toList();
    if (validProducts.isEmpty) {
      AppToast.show(
        context,
        message: 'Add a product first before recording a delivery.',
        isError: true,
      );
      return;
    }

    // Build smart suggestions: Out of Stock -> Low Stock -> Recently Delivered -> Alphabetical
    final recentDeliveredIds = <int>[];
    for (final m in stockProvider.deliveries) {
      if (!recentDeliveredIds.contains(m.productId)) {
        recentDeliveredIds.add(m.productId);
      }
    }
    int smartPriority(Product p) {
      if (p.stock <= 0) return 0;
      if (p.stock <= 5) return 1;
      if (p.id != null && recentDeliveredIds.contains(p.id)) return 2;
      return 3;
    }

    final smartRankedProducts = List<Product>.of(validProducts)
      ..sort((a, b) {
        final pa = smartPriority(a);
        final pb = smartPriority(b);
        if (pa != pb) return pa.compareTo(pb);
        if (pa <= 1) {
          final cmpStock = a.stock.compareTo(b.stock);
          if (cmpStock != 0) return cmpStock;
        } else if (pa == 2) {
          final ra = recentDeliveredIds.indexOf(a.id!);
          final rb = recentDeliveredIds.indexOf(b.id!);
          if (ra != rb) return ra.compareTo(rb);
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final smartSuggestions = smartRankedProducts.take(6).toList();

    // Unique recent supplier names for one-tap reuse
    final recentSuppliers = <String>[];
    for (final m in stockProvider.deliveries) {
      final s = m.supplierName?.trim();
      if (s != null &&
          s.isNotEmpty &&
          !recentSuppliers.any((e) => e.toLowerCase() == s.toLowerCase())) {
        recentSuppliers.add(s);
        if (recentSuppliers.length >= 5) break;
      }
    }

    Product selectedProduct = initialProduct ?? smartRankedProducts.first;
    final productSearchController = TextEditingController();
    String productQuery = '';
    bool showAllProductsList = false;
    final qtyController = TextEditingController();
    final supplierController = TextEditingController();
    String supplierQuery = '';
    final unitCostController = TextEditingController(
      text: selectedProduct.costPrice != null
          ? (selectedProduct.costPrice! % 1 == 0
                ? selectedProduct.costPrice!.toStringAsFixed(0)
                : selectedProduct.costPrice!.toString())
          : '',
    );
    final notesController = TextEditingController();
    DateTime deliveryDate = DateTime.now();
    bool updateCostPrice = selectedProduct.costPrice == null;
    bool isSaving = false;
    String? errorText;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return _ModalControllerScope(
          onDispose: () {
            productSearchController.dispose();
            qtyController.dispose();
            supplierController.dispose();
            unitCostController.dispose();
            notesController.dispose();
          },
          child: StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final theme = Theme.of(modalCtx);
            final isDecimalUnit = const [
              'kg',
              'g',
              'liter',
              'meter',
            ].contains(selectedProduct.unit);
            final quickSteps = isDecimalUnit
                ? const [1.0, 5.0, 10.0, 25.0]
                : const [5.0, 10.0, 20.0, 50.0];
            final now = DateTime.now();
            final today = DateTime(now.year, now.month, now.day);
            final yesterday = DateTime(now.year, now.month, now.day - 1);
            final selectedDay = DateTime(
              deliveryDate.year,
              deliveryDate.month,
              deliveryDate.day,
            );

            void selectProduct(Product picked, {bool collapseList = true}) {
              HapticFeedback.selectionClick();
              setModalState(() {
                selectedProduct = picked;
                unitCostController.text = picked.costPrice != null
                    ? (picked.costPrice! % 1 == 0
                          ? picked.costPrice!.toStringAsFixed(0)
                          : picked.costPrice!.toString())
                    : '';
                updateCostPrice = picked.costPrice == null;
                if (collapseList) {
                  productSearchController.clear();
                  productQuery = '';
                  showAllProductsList = false;
                }
              });
            }

            List<Product> matchingProducts() {
              final q = productQuery.trim().toLowerCase();
              if (q.isEmpty) return smartRankedProducts;
              final matches = validProducts.where((p) {
                return p.name.toLowerCase().contains(q) ||
                    (p.category?.toLowerCase().contains(q) ?? false) ||
                    (p.barcode?.toLowerCase().contains(q) ?? false);
              }).toList();
              int matchRank(Product p) {
                if (p.barcode != null && p.barcode!.toLowerCase() == q) {
                  return 0;
                }
                final lowerName = p.name.toLowerCase();
                if (lowerName == q) return 1;
                if (lowerName.startsWith(q)) return 2;
                if (lowerName.contains(q)) return 3;
                return 4;
              }

              matches.sort((a, b) {
                final ra = matchRank(a);
                final rb = matchRank(b);
                if (ra != rb) return ra.compareTo(rb);
                final cmpStock = a.stock.compareTo(b.stock);
                if (cmpStock != 0) return cmpStock;
                return a.name.toLowerCase().compareTo(b.name.toLowerCase());
              });
              return matches;
            }

            final filteredSuppliers = supplierQuery.trim().isEmpty
                ? recentSuppliers
                : recentSuppliers
                      .where(
                        (s) =>
                            s.toLowerCase().contains(
                              supplierQuery.trim().toLowerCase(),
                            ) &&
                            s.toLowerCase() !=
                                supplierQuery.trim().toLowerCase(),
                      )
                      .toList();

            Color stockToneColor(Product p) {
              if (p.stock <= 0) return AppTheme.accentRose;
              if (p.stock <= 5) return AppTheme.accentAmber;
              return AppTheme.accentTeal;
            }

            String stockShortLabel(Product p) {
              if (p.stock <= 0) return 'Out';
              if (p.stock <= 5) return '${formatQuantity(p.stock)} low';
              return p.formattedStock;
            }

            Future<void> submit() async {
              if (isSaving) return;
              final qty = double.tryParse(qtyController.text.trim());
              if (qty == null || qty <= 0) {
                setModalState(() => errorText = 'Enter a valid quantity > 0.');
                return;
              }
              final rawCost = unitCostController.text.trim();
              final parsedCost = rawCost.isEmpty
                  ? null
                  : double.tryParse(rawCost);
              if (rawCost.isNotEmpty &&
                  (parsedCost == null || parsedCost < 0)) {
                setModalState(() => errorText = 'Enter a valid unit cost.');
                return;
              }

              setModalState(() {
                isSaving = true;
                errorText = null;
              });

              try {
                final updatedProduct = await stockProvider.recordDelivery(
                  productId: selectedProduct.id!,
                  quantity: qty,
                  deliveryDate: deliveryDate,
                  unitCost: parsedCost,
                  updateCostPrice: parsedCost != null && updateCostPrice,
                  supplierName: supplierController.text.trim(),
                  notes: notesController.text.trim(),
                );
                if (updatedProduct != null && context.mounted) {
                  context.read<ProductProvider>().applyUpdatedProduct(
                    updatedProduct,
                  );
                }
                if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                if (context.mounted) {
                  HapticFeedback.mediumImpact();
                  AppToast.show(
                    context,
                    message:
                        'Recorded +${formatQuantity(qty)} ${selectedProduct.unit} delivery for ${selectedProduct.name}',
                  );
                }
              } catch (e) {
                if (modalCtx.mounted) {
                  setModalState(() {
                    isSaving = false;
                    errorText = e.toString().replaceFirst('Exception: ', '');
                  });
                }
              }
            }

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 520,
                    maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.90,
                  ),
                  child: Material(
                    color: theme.cardTheme.color,
                    shape: RoundedRectangleBorder(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                      side: BorderSide(color: AppTheme.borderColor(sheetCtx)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SafeArea(
                      top: false,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: Container(
                                width: 36,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: AppTheme.borderColor(sheetCtx),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: AppTheme.accentTeal.withValues(
                                      alpha: 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(
                                    Icons.local_shipping_outlined,
                                    color: AppTheme.accentTeal,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Record Stock Delivery',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      Text(
                                        'Restock inventory & log supplier delivery date',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.grey,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () => Navigator.of(sheetCtx).pop(),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),

                            // Product picker (searchable + smart suggestions) or locked product summary
                            if (initialProduct != null)
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppTheme.subtleSurface(sheetCtx),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppTheme.borderColor(sheetCtx),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            selectedProduct.name,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14.5,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'Current stock: ${selectedProduct.formattedStock}',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: AppTheme.mutedText(
                                                sheetCtx,
                                              ),
                                              fontFeatures:
                                                  AppTheme.tabularFigures,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else ...[
                              // Selected Product Summary Card
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.accentTeal.withValues(
                                    alpha: 0.08,
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppTheme.accentTeal.withValues(
                                      alpha: 0.35,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.inventory_2_outlined,
                                      size: 18,
                                      color: AppTheme.accentTeal,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            selectedProduct.name,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 2,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              if (selectedProduct.category !=
                                                      null &&
                                                  selectedProduct.category!
                                                      .trim()
                                                      .isNotEmpty)
                                                Text(
                                                  selectedProduct.category!,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: AppTheme.mutedText(
                                                      sheetCtx,
                                                    ),
                                                  ),
                                                ),
                                              Text(
                                                'Stock: ${selectedProduct.formattedStock}',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: stockToneColor(
                                                    selectedProduct,
                                                  ),
                                                  fontFeatures:
                                                      AppTheme.tabularFigures,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () => setModalState(
                                        () => showAllProductsList =
                                            !showAllProductsList,
                                      ),
                                      style: TextButton.styleFrom(
                                        foregroundColor: AppTheme.accentTeal,
                                        minimumSize: const Size(0, 32),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                      ),
                                      child: Text(
                                        showAllProductsList
                                            ? 'Hide'
                                            : 'Browse (${validProducts.length})',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Search Product Input (with barcode scan)
                              TextField(
                                controller: productSearchController,
                                onChanged: (val) =>
                                    setModalState(() => productQuery = val),
                                decoration: InputDecoration(
                                  hintText:
                                      'Search product, category, or barcode...',
                                  isDense: true,
                                  prefixIcon: Icon(
                                    Icons.search_rounded,
                                    size: 19,
                                    color: AppTheme.mutedText(sheetCtx),
                                  ),
                                  suffixIcon: productQuery.isNotEmpty
                                      ? IconButton(
                                          tooltip: 'Clear search',
                                          icon: const Icon(
                                            Icons.close_rounded,
                                            size: 18,
                                          ),
                                          onPressed: () {
                                            productSearchController.clear();
                                            setModalState(
                                              () => productQuery = '',
                                            );
                                          },
                                        )
                                      : IconButton(
                                          tooltip: 'Scan barcode',
                                          icon: const Icon(
                                            Icons.qr_code_scanner_rounded,
                                            size: 19,
                                            color: AppTheme.accentTeal,
                                          ),
                                          onPressed: () async {
                                            final code =
                                                await Navigator.push<String>(
                                                  modalCtx,
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        const ScannerScreen(
                                                          title: 'Scan Product',
                                                        ),
                                                  ),
                                                );
                                            if (code == null ||
                                                code.trim().isEmpty ||
                                                !modalCtx.mounted) {
                                              return;
                                            }
                                            final clean = code
                                                .trim()
                                                .toLowerCase();
                                            final exact = validProducts
                                                .where(
                                                  (p) =>
                                                      p.barcode
                                                          ?.toLowerCase() ==
                                                      clean,
                                                )
                                                .toList();
                                            if (exact.isNotEmpty) {
                                              selectProduct(exact.first);
                                            } else {
                                              productSearchController.text =
                                                  code.trim();
                                              setModalState(
                                                () =>
                                                    productQuery = code.trim(),
                                              );
                                            }
                                          },
                                        ),
                                ),
                              ),

                              // Live Search Results OR Browse All List
                              if (productQuery.trim().isNotEmpty ||
                                  showAllProductsList) ...[
                                const SizedBox(height: 6),
                                Builder(
                                  builder: (ctx) {
                                    final results = matchingProducts();
                                    if (results.isEmpty) {
                                      return Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: AppTheme.subtleSurface(ctx),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          border: Border.all(
                                            color: AppTheme.borderColor(ctx),
                                          ),
                                        ),
                                        child: Text(
                                          'No products matching "${productQuery.trim()}"',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.mutedText(ctx),
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                      );
                                    }

                                    return Container(
                                      constraints: const BoxConstraints(
                                        maxHeight: 190,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.subtleSurface(ctx),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: AppTheme.borderColor(ctx),
                                        ),
                                      ),
                                      child: ListView.separated(
                                        shrinkWrap: true,
                                        itemCount: results.length,
                                        separatorBuilder: (_, _) => Divider(
                                          height: 1,
                                          color: AppTheme.borderColor(ctx),
                                        ),
                                        itemBuilder: (itemCtx, idx) {
                                          final p = results[idx];
                                          final isSelected =
                                              p.id == selectedProduct.id;
                                          final tone = stockToneColor(p);
                                          return InkWell(
                                            onTap: () => selectProduct(p),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 9,
                                                  ),
                                              child: Row(
                                                children: [
                                                  Container(
                                                    width: 7,
                                                    height: 7,
                                                    decoration: BoxDecoration(
                                                      color: tone,
                                                      shape: BoxShape.circle,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          p.name,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 13,
                                                            fontWeight:
                                                                isSelected
                                                                ? FontWeight
                                                                      .w800
                                                                : FontWeight
                                                                      .w600,
                                                            color: isSelected
                                                                ? AppTheme
                                                                      .accentTeal
                                                                : null,
                                                          ),
                                                        ),
                                                        if (p.category !=
                                                                null &&
                                                            p.category!
                                                                .trim()
                                                                .isNotEmpty)
                                                          Text(
                                                            p.category!,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 10.5,
                                                              color:
                                                                  AppTheme.mutedText(
                                                                    itemCtx,
                                                                  ),
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 7,
                                                          vertical: 2,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: tone.withValues(
                                                        alpha: 0.12,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            20,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      stockShortLabel(p),
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: tone,
                                                        fontFeatures: AppTheme
                                                            .tabularFigures,
                                                      ),
                                                    ),
                                                  ),
                                                  if (isSelected) ...[
                                                    const SizedBox(width: 6),
                                                    const Icon(
                                                      Icons.check_rounded,
                                                      size: 16,
                                                      color:
                                                          AppTheme.accentTeal,
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    );
                                  },
                                ),
                              ] else if (smartSuggestions.length > 1) ...[
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 13,
                                      color: AppTheme.accentOrange,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Smart Suggestions',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.mutedText(sheetCtx),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: smartSuggestions.map((p) {
                                    final isSelected =
                                        p.id == selectedProduct.id;
                                    final tone = stockToneColor(p);
                                    return ChoiceChip(
                                      visualDensity: VisualDensity.compact,
                                      showCheckmark: false,
                                      selected: isSelected,
                                      selectedColor: AppTheme.accentTeal,
                                      backgroundColor: AppTheme.subtleSurface(
                                        sheetCtx,
                                      ),
                                      side: BorderSide(
                                        color: isSelected
                                            ? AppTheme.accentTeal
                                            : tone.withValues(alpha: 0.35),
                                      ),
                                      label: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            width: 6,
                                            height: 6,
                                            decoration: BoxDecoration(
                                              color: isSelected
                                                  ? Colors.white
                                                  : tone,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 5),
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 130,
                                            ),
                                            child: Text(
                                              p.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '· ${stockShortLabel(p)}',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: isSelected
                                                  ? Colors.white.withValues(
                                                      alpha: 0.9,
                                                    )
                                                  : tone,
                                              fontFeatures:
                                                  AppTheme.tabularFigures,
                                            ),
                                          ),
                                        ],
                                      ),
                                      labelStyle: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: isSelected
                                            ? Colors.white
                                            : theme.colorScheme.onSurface,
                                      ),
                                      onSelected: (_) => selectProduct(
                                        p,
                                        collapseList: false,
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ],
                            ],
                            const SizedBox(height: 12),

                            // Quantity Delivered
                            TextField(
                              controller: qtyController,
                              autofocus: initialProduct != null,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: InputDecoration(
                                labelText:
                                    'Quantity Delivered (${selectedProduct.unit})',
                                hintText: 'e.g. 20',
                                prefixIcon: const Icon(
                                  Icons.add_box_outlined,
                                  color: AppTheme.accentTeal,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: quickSteps.map((step) {
                                return ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text('+${formatQuantity(step)}'),
                                  labelStyle: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.accentTeal,
                                    fontFeatures: AppTheme.tabularFigures,
                                  ),
                                  side: BorderSide(
                                    color: AppTheme.accentTeal.withValues(
                                      alpha: 0.35,
                                    ),
                                  ),
                                  backgroundColor: AppTheme.accentTeal
                                      .withValues(alpha: 0.08),
                                  onPressed: () {
                                    final current =
                                        double.tryParse(
                                          qtyController.text.trim(),
                                        ) ??
                                        0.0;
                                    qtyController.text = formatQuantity(
                                      current + step,
                                    );
                                  },
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 12),

                            // Delivery Date Picker + Quick Chips
                            InkWell(
                              onTap: () async {
                                final picked = await showDatePicker(
                                  context: modalCtx,
                                  initialDate: deliveryDate,
                                  firstDate: DateTime(2020),
                                  lastDate: now.add(const Duration(days: 365)),
                                );
                                if (picked != null) {
                                  setModalState(
                                    () => deliveryDate = DateTime(
                                      picked.year,
                                      picked.month,
                                      picked.day,
                                    ),
                                  );
                                }
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.subtleSurface(sheetCtx),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppTheme.borderColor(sheetCtx),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(
                                          Icons.calendar_month_rounded,
                                          size: 18,
                                          color: AppTheme.accentTeal,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                'Delivery Date',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: AppTheme.mutedText(
                                                    sheetCtx,
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                DateFormat(
                                                  'MMM d, yyyy',
                                                ).format(deliveryDate),
                                                style: const TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          Icons.edit_calendar_outlined,
                                          size: 16,
                                          color: AppTheme.mutedText(sheetCtx),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        ChoiceChip(
                                          visualDensity: VisualDensity.compact,
                                          label: const Text('Today'),
                                          selected: selectedDay == today,
                                          showCheckmark: false,
                                          onSelected: (_) => setModalState(
                                            () => deliveryDate = today,
                                          ),
                                          selectedColor: AppTheme.accentTeal,
                                          labelStyle: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: selectedDay == today
                                                ? Colors.white
                                                : theme.colorScheme.onSurface,
                                          ),
                                        ),
                                        ChoiceChip(
                                          visualDensity: VisualDensity.compact,
                                          label: const Text('Yesterday'),
                                          selected: selectedDay == yesterday,
                                          showCheckmark: false,
                                          onSelected: (_) => setModalState(
                                            () => deliveryDate = yesterday,
                                          ),
                                          selectedColor: AppTheme.accentTeal,
                                          labelStyle: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: selectedDay == yesterday
                                                ? Colors.white
                                                : theme.colorScheme.onSurface,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),

                            // Optional Supplier & Unit Cost
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: supplierController,
                                    textCapitalization:
                                        TextCapitalization.words,
                                    onChanged: (val) => setModalState(
                                      () => supplierQuery = val,
                                    ),
                                    decoration: const InputDecoration(
                                      labelText: 'Supplier (Optional)',
                                      hintText: 'Distributor',
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: unitCostController,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Unit Cost ₱ (Opt.)',
                                      hintText: '0.00',
                                      isDense: true,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (filteredSuppliers.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: filteredSuppliers.map((supplier) {
                                  return ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: const Icon(
                                      Icons.storefront_outlined,
                                      size: 13,
                                      color: AppTheme.accentIndigo,
                                    ),
                                    label: Text(supplier),
                                    labelStyle: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    onPressed: () {
                                      supplierController.text = supplier;
                                      setModalState(
                                        () => supplierQuery = supplier,
                                      );
                                    },
                                  );
                                }).toList(),
                              ),
                            ],
                            const SizedBox(height: 4),
                            CheckboxListTile(
                              value: updateCostPrice,
                              onChanged: (v) => setModalState(
                                () => updateCostPrice = v ?? false,
                              ),
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              activeColor: AppTheme.accentTeal,
                              title: const Text(
                                'Update product cost price from unit cost',
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ),
                            TextField(
                              controller: notesController,
                              decoration: const InputDecoration(
                                labelText: 'Notes / Invoice # (Optional)',
                                isDense: true,
                              ),
                            ),

                            if (errorText != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                errorText!,
                                style: const TextStyle(
                                  color: AppTheme.accentRose,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),

                            ElevatedButton.icon(
                              onPressed: isSaving ? null : submit,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.accentTeal,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(double.infinity, 46),
                              ),
                              icon: isSaving
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.check_rounded, size: 18),
                              label: Text(
                                isSaving
                                    ? 'Recording Delivery...'
                                    : 'Save Stock Delivery',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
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
          },
        ),
        );
      },
    );
  }

  Future<void> _showDeliveriesLogSheet(
    BuildContext context,
    List<Product> allProducts,
  ) async {
    final stockProvider = _maybeStockMovementProvider(context);
    if (stockProvider == null) return;
    stockProvider.fetchMovements();

    final productsById = <int, Product>{
      for (final p in allProducts)
        if (p.id != null) p.id!: p,
    };

    bool deliveriesOnly = true;
    _DeliveryLogPeriod logPeriod = _DeliveryLogPeriod.all;
    DateTime selectedDate = DateTime.now();
    DateTime selectedWeekStart = startOfCalendarWeek(DateTime.now());
    DateTime selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
    int selectedYear = DateTime.now().year;
    String selectedLogCategory = 'All';
    final logSearchController = TextEditingController();
    String logQuery = '';
    bool isExportingPdf = false;
    final isDesktop =
        !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

    bool isSameDay(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return _ModalControllerScope(
          onDispose: logSearchController.dispose,
          child: StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final theme = Theme.of(modalCtx);
            final now = DateTime.now();

            String periodTypeLabel(_DeliveryLogPeriod p) => switch (p) {
              _DeliveryLogPeriod.all => 'All Time',
              _DeliveryLogPeriod.daily => 'Daily',
              _DeliveryLogPeriod.weekly => 'Weekly',
              _DeliveryLogPeriod.monthly => 'Monthly',
              _DeliveryLogPeriod.yearly => 'Yearly',
            };

            String periodChipLabel(_DeliveryLogPeriod p) {
              switch (p) {
                case _DeliveryLogPeriod.all:
                  return 'All';
                case _DeliveryLogPeriod.daily:
                  return isSameDay(selectedDate, now)
                      ? 'Daily'
                      : DateFormat('MMM d').format(selectedDate);
                case _DeliveryLogPeriod.weekly:
                  if (isSameDay(selectedWeekStart, startOfCalendarWeek(now))) {
                    return 'Weekly';
                  }
                  final end = endOfCalendarWeek(selectedWeekStart);
                  if (selectedWeekStart.month == end.month) {
                    return '${DateFormat('MMM d').format(selectedWeekStart)}–${end.day}';
                  }
                  return '${DateFormat('MMM d').format(selectedWeekStart)}–${DateFormat('MMM d').format(end)}';
                case _DeliveryLogPeriod.monthly:
                  final isThisMonth =
                      selectedMonth.year == now.year &&
                      selectedMonth.month == now.month;
                  return isThisMonth
                      ? 'Monthly'
                      : DateFormat('MMM yyyy').format(selectedMonth);
                case _DeliveryLogPeriod.yearly:
                  return selectedYear == now.year ? 'Yearly' : '$selectedYear';
              }
            }

            String periodRangeLabel() {
              switch (logPeriod) {
                case _DeliveryLogPeriod.all:
                  return 'All Time';
                case _DeliveryLogPeriod.daily:
                  return isSameDay(selectedDate, now)
                      ? 'Today (${DateFormat('MMM d, yyyy').format(selectedDate)})'
                      : DateFormat('MMM d, yyyy').format(selectedDate);
                case _DeliveryLogPeriod.weekly:
                  final range = formatWeekRangeLabel(selectedWeekStart);
                  return isSameDay(selectedWeekStart, startOfCalendarWeek(now))
                      ? 'This Week ($range)'
                      : 'Week of $range';
                case _DeliveryLogPeriod.monthly:
                  return DateFormat('MMMM yyyy').format(selectedMonth);
                case _DeliveryLogPeriod.yearly:
                  return 'Year $selectedYear';
              }
            }

            bool matchesPeriod(DateTime d) {
              final day = DateTime(d.year, d.month, d.day);
              switch (logPeriod) {
                case _DeliveryLogPeriod.all:
                  return true;
                case _DeliveryLogPeriod.daily:
                  return isSameDay(day, selectedDate);
                case _DeliveryLogPeriod.weekly:
                  final start = DateTime(
                    selectedWeekStart.year,
                    selectedWeekStart.month,
                    selectedWeekStart.day,
                  );
                  final end = endOfCalendarWeek(start);
                  return !day.isBefore(start) && !day.isAfter(end);
                case _DeliveryLogPeriod.monthly:
                  return day.year == selectedMonth.year &&
                      day.month == selectedMonth.month;
                case _DeliveryLogPeriod.yearly:
                  return day.year == selectedYear;
              }
            }

            void stepPeriod(int delta) {
              HapticFeedback.selectionClick();
              setModalState(() {
                switch (logPeriod) {
                  case _DeliveryLogPeriod.daily:
                    final next = DateTime(
                      selectedDate.year,
                      selectedDate.month,
                      selectedDate.day + delta,
                    );
                    if (!next.isBefore(DateTime(2020, 1, 1))) {
                      selectedDate = next;
                    }
                    break;
                  case _DeliveryLogPeriod.weekly:
                    final next = DateTime(
                      selectedWeekStart.year,
                      selectedWeekStart.month,
                      selectedWeekStart.day + (delta * 7),
                    );
                    if (!next.isBefore(DateTime(2020, 1, 1))) {
                      selectedWeekStart = next;
                    }
                    break;
                  case _DeliveryLogPeriod.monthly:
                    final next = DateTime(
                      selectedMonth.year,
                      selectedMonth.month + delta,
                    );
                    if (next.year >= 2020) {
                      selectedMonth = next;
                    }
                    break;
                  case _DeliveryLogPeriod.yearly:
                    selectedYear = (selectedYear + delta).clamp(
                      2020,
                      now.year + 1,
                    );
                    break;
                  case _DeliveryLogPeriod.all:
                    break;
                }
              });
            }

            Future<void> openPeriodPicker([_DeliveryLogPeriod? target]) async {
              final p = target ??
                  (logPeriod == _DeliveryLogPeriod.all
                      ? _DeliveryLogPeriod.daily
                      : logPeriod);
              switch (p) {
                case _DeliveryLogPeriod.daily:
                case _DeliveryLogPeriod.all:
                  final picked = await showDatePicker(
                    context: modalCtx,
                    initialDate: selectedDate,
                    firstDate: DateTime(2020),
                    lastDate: now.add(const Duration(days: 365)),
                  );
                  if (picked != null && modalCtx.mounted) {
                    setModalState(() {
                      selectedDate = DateTime(
                        picked.year,
                        picked.month,
                        picked.day,
                      );
                      logPeriod = _DeliveryLogPeriod.daily;
                    });
                  }
                  break;
                case _DeliveryLogPeriod.weekly:
                  final picked = await showWeekPickerDialog(
                    modalCtx,
                    initialWeekStart: selectedWeekStart,
                  );
                  if (picked != null && modalCtx.mounted) {
                    setModalState(() {
                      selectedWeekStart = picked;
                      logPeriod = _DeliveryLogPeriod.weekly;
                    });
                  }
                  break;
                case _DeliveryLogPeriod.monthly:
                  final picked = await showMonthYearPickerDialog(
                    modalCtx,
                    initialMonth: selectedMonth,
                  );
                  if (picked != null && modalCtx.mounted) {
                    setModalState(() {
                      selectedMonth = picked;
                      logPeriod = _DeliveryLogPeriod.monthly;
                    });
                  }
                  break;
                case _DeliveryLogPeriod.yearly:
                  final picked = await showYearPickerDialog(
                    modalCtx,
                    initialYear: selectedYear,
                  );
                  if (picked != null && modalCtx.mounted) {
                    setModalState(() {
                      selectedYear = picked;
                      logPeriod = _DeliveryLogPeriod.yearly;
                    });
                  }
                  break;
              }
            }

            String exportFileName() {
              final kind = deliveriesOnly ? 'Deliveries' : 'StockLogs';
              final periodTag = switch (logPeriod) {
                _DeliveryLogPeriod.daily =>
                  'Daily_${DateFormat('yyyy-MM-dd').format(selectedDate)}',
                _DeliveryLogPeriod.weekly =>
                  'Weekly_${DateFormat('yyyy-MM-dd').format(selectedWeekStart)}',
                _DeliveryLogPeriod.monthly =>
                  'Monthly_${DateFormat('yyyy-MM').format(selectedMonth)}',
                _DeliveryLogPeriod.yearly => 'Yearly_$selectedYear',
                _DeliveryLogPeriod.all => 'AllTime',
              };
              return 'TindaKo_${kind}_$periodTag.pdf';
            }

            return AnimatedBuilder(
              animation: stockProvider,
              builder: (ctx, _) {
                final baseItems = deliveriesOnly
                    ? stockProvider.deliveries
                    : stockProvider.movements;

                // Collect available categories across products + movements
                final categorySet = <String>{};
                for (final p in allProducts) {
                  final c = p.category?.trim();
                  if (c != null && c.isNotEmpty) categorySet.add(c);
                }
                for (final m in stockProvider.movements) {
                  final c =
                      (m.productCategory ?? productsById[m.productId]?.category)
                          ?.trim();
                  if (c != null && c.isNotEmpty) categorySet.add(c);
                }
                final logCategories = <String>[
                  'All',
                  ...(categorySet.toList()
                    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()))),
                ];
                if (selectedLogCategory != 'All' &&
                    !logCategories.contains(selectedLogCategory)) {
                  selectedLogCategory = 'All';
                }

                final q = logQuery.trim().toLowerCase();
                final items = baseItems.where((m) {
                  if (!matchesPeriod(m.deliveryDate)) return false;
                  final cat =
                      (m.productCategory ?? productsById[m.productId]?.category)
                          ?.trim();
                  if (selectedLogCategory != 'All' &&
                      cat != selectedLogCategory) {
                    return false;
                  }
                  if (q.isEmpty) return true;
                  final name = (m.productName ??
                          productsById[m.productId]?.name ??
                          '')
                      .toLowerCase();
                  final supplier = (m.supplierName ?? '').toLowerCase();
                  final notes = (m.notes ?? '').toLowerCase();
                  final catLower = (cat ?? '').toLowerCase();
                  final dateStr = DateFormat(
                    'MMM d, yyyy',
                  ).format(m.deliveryDate).toLowerCase();
                  return name.contains(q) ||
                      supplier.contains(q) ||
                      notes.contains(q) ||
                      catLower.contains(q) ||
                      dateStr.contains(q);
                }).toList();

                final hasActiveFilter =
                    logPeriod != _DeliveryLogPeriod.all ||
                    selectedLogCategory != 'All' ||
                    logQuery.trim().isNotEmpty;

                Future<void> runPdfExport({required bool saveToFile}) async {
                  if (isExportingPdf || items.isEmpty) return;
                  setModalState(() => isExportingPdf = true);
                  try {
                    final settings = context.read<SettingsProvider>();
                    final auth = context.read<AuthProvider>();
                    final storeName = settings.effectiveStoreName(
                      auth.currentUser?.fullName,
                    );
                    final fileName = exportFileName();
                    final pType = periodTypeLabel(logPeriod);
                    final pRange = periodRangeLabel();

                    if (saveToFile) {
                      final saved =
                          await PdfService.saveOrShareStockMovementsReport(
                            movements: items,
                            deliveriesOnly: deliveriesOnly,
                            periodTypeLabel: pType,
                            periodRangeLabel: pRange,
                            categoryLabel: selectedLogCategory,
                            storeName: storeName,
                            storeAddress: settings.storeAddress,
                            storePhone: settings.storePhone,
                            productsById: productsById,
                            fileName: fileName,
                          );
                      if (saved != null && context.mounted) {
                        AppToast.show(
                          context,
                          message: saved == 'shared'
                              ? '${deliveriesOnly ? 'Deliveries' : 'Stock Logs'} PDF ready to share'
                              : 'Saved PDF: $fileName',
                        );
                      }
                    } else {
                      await PdfService.generateStockMovementsReport(
                        movements: items,
                        deliveriesOnly: deliveriesOnly,
                        periodTypeLabel: pType,
                        periodRangeLabel: pRange,
                        categoryLabel: selectedLogCategory,
                        storeName: storeName,
                        storeAddress: settings.storeAddress,
                        storePhone: settings.storePhone,
                        productsById: productsById,
                        fileName: fileName,
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      AppToast.show(
                        context,
                        message: 'Failed to export PDF: $e',
                        isError: true,
                      );
                    }
                  } finally {
                    if (modalCtx.mounted) {
                      setModalState(() => isExportingPdf = false);
                    }
                  }
                }

                return Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 600,
                      maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.90,
                    ),
                    child: Material(
                      color: theme.cardTheme.color,
                      shape: RoundedRectangleBorder(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(24),
                        ),
                        side: BorderSide(
                          color: AppTheme.borderColor(sheetCtx),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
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
                              padding: const EdgeInsets.fromLTRB(
                                20,
                                12,
                                12,
                                8,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: AppTheme.accentTeal.withValues(
                                        alpha: 0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                      Icons.local_shipping_outlined,
                                      color: AppTheme.accentTeal,
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Supplier Deliveries',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        Text(
                                          'Stock restocks & inventory adjustments',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Colors.grey,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () =>
                                        Navigator.of(sheetCtx).pop(),
                                  ),
                                ],
                              ),
                            ),
                            Flexible(
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                              child: SizedBox(
                                width: double.infinity,
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      children: [
                                        ChoiceChip(
                                          visualDensity: VisualDensity.compact,
                                          label: const Text('Deliveries'),
                                          selected: deliveriesOnly,
                                          showCheckmark: false,
                                          selectedColor: AppTheme.accentTeal,
                                          labelStyle: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: deliveriesOnly
                                                ? Colors.white
                                                : theme.colorScheme.onSurface,
                                          ),
                                          onSelected: (_) => setModalState(
                                            () => deliveriesOnly = true,
                                          ),
                                        ),
                                        ChoiceChip(
                                          visualDensity: VisualDensity.compact,
                                          label: const Text('All Logs'),
                                          selected: !deliveriesOnly,
                                          showCheckmark: false,
                                          selectedColor: AppTheme.accentIndigo,
                                          labelStyle: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: !deliveriesOnly
                                                ? Colors.white
                                                : theme.colorScheme.onSurface,
                                          ),
                                          onSelected: (_) => setModalState(
                                            () => deliveriesOnly = false,
                                          ),
                                        ),
                                      ],
                                    ),
                                    ElevatedButton.icon(
                                      onPressed: allProducts.isEmpty
                                          ? null
                                          : () {
                                              Navigator.of(sheetCtx).pop();
                                              _showRecordDeliverySheet(
                                                context,
                                                allProducts,
                                              );
                                            },
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.accentTeal,
                                        foregroundColor: Colors.white,
                                        minimumSize: const Size(0, 36),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.add_rounded,
                                        size: 18,
                                      ),
                                      label: const Text(
                                        'Record Delivery',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),

                            // Search + Calendar Picker Row
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: logSearchController,
                                      onChanged: (val) =>
                                          setModalState(() => logQuery = val),
                                      decoration: InputDecoration(
                                        hintText:
                                            'Search product, category, supplier...',
                                        isDense: true,
                                        prefixIcon: Icon(
                                          Icons.search_rounded,
                                          size: 19,
                                          color: AppTheme.mutedText(sheetCtx),
                                        ),
                                        suffixIcon: logQuery.isNotEmpty
                                            ? IconButton(
                                                tooltip: 'Clear search',
                                                icon: const Icon(
                                                  Icons.close_rounded,
                                                  size: 18,
                                                ),
                                                onPressed: () {
                                                  logSearchController.clear();
                                                  setModalState(
                                                    () => logQuery = '',
                                                  );
                                                },
                                              )
                                            : null,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Material(
                                    color: AppTheme.subtleSurface(sheetCtx),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      side: BorderSide(
                                        color: logPeriod !=
                                                _DeliveryLogPeriod.all
                                            ? AppTheme.accentTeal
                                            : AppTheme.borderColor(sheetCtx),
                                      ),
                                    ),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () => openPeriodPicker(),
                                      child: SizedBox(
                                        width: 44,
                                        height: 44,
                                        child: Tooltip(
                                          message:
                                              logPeriod ==
                                                  _DeliveryLogPeriod.weekly
                                              ? 'Select Week'
                                              : (logPeriod ==
                                                        _DeliveryLogPeriod
                                                            .monthly
                                                    ? 'Select Month & Year'
                                                    : (logPeriod ==
                                                              _DeliveryLogPeriod
                                                                  .yearly
                                                          ? 'Select Year'
                                                          : 'Select Date')),
                                          child: const Icon(
                                            Icons.calendar_month_rounded,
                                            size: 20,
                                            color: AppTheme.accentTeal,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Period Filter Chips (All, Daily, Weekly, Monthly, Yearly)
                            SizedBox(
                              height: 38,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                ),
                                children: _DeliveryLogPeriod.values.map((p) {
                                  final selected = logPeriod == p;
                                  final hasPicker =
                                      p != _DeliveryLogPeriod.all;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      visualDensity: VisualDensity.compact,
                                      showCheckmark: false,
                                      selected: selected,
                                      selectedColor: AppTheme.accentTeal,
                                      backgroundColor: AppTheme.subtleSurface(
                                        sheetCtx,
                                      ),
                                      side: BorderSide(
                                        color: selected
                                            ? AppTheme.accentTeal
                                            : AppTheme.borderColor(sheetCtx),
                                      ),
                                      label: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(periodChipLabel(p)),
                                          if (selected && hasPicker) ...[
                                            const SizedBox(width: 2),
                                            const Icon(
                                              Icons.arrow_drop_down_rounded,
                                              size: 16,
                                              color: Colors.white,
                                            ),
                                          ],
                                        ],
                                      ),
                                      labelStyle: TextStyle(
                                        fontSize: 12,
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: selected
                                            ? Colors.white
                                            : theme.colorScheme.onSurface,
                                      ),
                                      onSelected: (_) {
                                        HapticFeedback.selectionClick();
                                        if (selected && hasPicker) {
                                          openPeriodPicker(p);
                                        } else {
                                          setModalState(() => logPeriod = p);
                                        }
                                      },
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),

                            // Active Period Stepper Strip
                            if (logPeriod != _DeliveryLogPeriod.all)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  6,
                                  20,
                                  2,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppTheme.subtleSurface(sheetCtx),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: AppTheme.borderColor(sheetCtx),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: InkWell(
                                          onTap: () => openPeriodPicker(),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    periodRangeLabel(),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 2),
                                                const Icon(
                                                  Icons.arrow_drop_down_rounded,
                                                  size: 16,
                                                  color: AppTheme.accentTeal,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Previous',
                                        visualDensity: VisualDensity.compact,
                                        constraints: const BoxConstraints(
                                          minWidth: 30,
                                          minHeight: 30,
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: const Icon(
                                          Icons.chevron_left_rounded,
                                          size: 20,
                                        ),
                                        onPressed: () => stepPeriod(-1),
                                      ),
                                      IconButton(
                                        tooltip: 'Next',
                                        visualDensity: VisualDensity.compact,
                                        constraints: const BoxConstraints(
                                          minWidth: 30,
                                          minHeight: 30,
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: const Icon(
                                          Icons.chevron_right_rounded,
                                          size: 20,
                                        ),
                                        onPressed: () => stepPeriod(1),
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                            // Category Filter Chips
                            if (logCategories.length > 1)
                              SizedBox(
                                height: 42,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    6,
                                    20,
                                    4,
                                  ),
                                  itemCount: logCategories.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 6),
                                  itemBuilder: (catCtx, idx) {
                                    final cat = logCategories[idx];
                                    final isSelected =
                                        selectedLogCategory == cat;
                                    return ChoiceChip(
                                      visualDensity: VisualDensity.compact,
                                      showCheckmark: false,
                                      selected: isSelected,
                                      selectedColor: AppTheme.accentOrange,
                                      backgroundColor: AppTheme.subtleSurface(
                                        catCtx,
                                      ),
                                      side: BorderSide(
                                        color: isSelected
                                            ? AppTheme.accentOrange
                                            : AppTheme.borderColor(catCtx),
                                      ),
                                      label: Text(cat),
                                      labelStyle: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: isSelected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: isSelected
                                            ? Colors.white
                                            : theme.colorScheme.onSurface,
                                      ),
                                      onSelected: (_) {
                                        HapticFeedback.selectionClick();
                                        setModalState(
                                          () => selectedLogCategory = cat,
                                        );
                                      },
                                    );
                                  },
                                ),
                              ),

                            const SizedBox(height: 6),
                            const Divider(height: 1),
                            if (stockProvider.isLoading && items.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(28),
                                child: CircularProgressIndicator(
                                  color: AppTheme.accentTeal,
                                ),
                              )
                            else if (items.isEmpty)
                              Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      hasActiveFilter
                                          ? Icons.search_off_rounded
                                          : Icons.local_shipping_outlined,
                                      size: 36,
                                      color: AppTheme.mutedText(sheetCtx),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      hasActiveFilter
                                          ? 'No matching logs found'
                                          : 'No stock deliveries logged yet',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      hasActiveFilter
                                          ? 'Try another period, category, or search term.'
                                          : 'Record incoming deliveries to track supplier dates and accurate Beginning/Ending stock.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.mutedText(sheetCtx),
                                      ),
                                    ),
                                    if (hasActiveFilter) ...[
                                      const SizedBox(height: 10),
                                      OutlinedButton(
                                        onPressed: () {
                                          logSearchController.clear();
                                          setModalState(() {
                                            logPeriod = _DeliveryLogPeriod.all;
                                            selectedLogCategory = 'All';
                                            logQuery = '';
                                          });
                                        },
                                        child: const Text('Reset Filters'),
                                      ),
                                    ],
                                  ],
                                ),
                              )
                            else
                              ListView.separated(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  10,
                                  20,
                                  12,
                                ),
                                  itemCount: items.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (ctx, index) {
                                    final m = items[index];
                                    final prod = productsById[m.productId];
                                    final isPositive = m.quantity >= 0;
                                    final badgeColor = m.isDelivery
                                        ? AppTheme.accentTeal
                                        : (isPositive
                                              ? AppTheme.accentIndigo
                                              : AppTheme.accentRose);
                                    final rawUnit =
                                        m.productUnit ?? prod?.unit;
                                    final unitSuffix =
                                        (rawUnit != null &&
                                            rawUnit.trim().isNotEmpty)
                                        ? ' ${rawUnit.trim()}'
                                        : '';
                                    final qtyText =
                                        '${isPositive ? '+' : '-'}${formatQuantity(m.quantity.abs())}$unitSuffix';
                                    final catLabel =
                                        (m.productCategory ?? prod?.category)
                                            ?.trim();

                                    return Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: AppTheme.subtleSurface(ctx),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: AppTheme.borderColor(ctx),
                                        ),
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  m.productName ??
                                                      prod?.name ??
                                                      'Product #${m.productId}',
                                                  style: const TextStyle(
                                                    fontSize: 13.5,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                const SizedBox(height: 3),
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 2,
                                                  children: [
                                                    Text(
                                                      DateFormat(
                                                        'MMM d, yyyy',
                                                      ).format(m.deliveryDate),
                                                      style: TextStyle(
                                                        fontSize: 11.5,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color:
                                                            AppTheme.mutedText(
                                                              ctx,
                                                            ),
                                                      ),
                                                    ),
                                                    if (catLabel != null &&
                                                        catLabel.isNotEmpty)
                                                      Text(
                                                        '· $catLabel',
                                                        style: const TextStyle(
                                                          fontSize: 11.5,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: AppTheme
                                                              .accentOrange,
                                                        ),
                                                      ),
                                                    if (m.supplierName !=
                                                            null &&
                                                        m.supplierName!
                                                            .trim()
                                                            .isNotEmpty)
                                                      Text(
                                                        '· ${m.supplierName!}',
                                                        style: TextStyle(
                                                          fontSize: 11.5,
                                                          color:
                                                              AppTheme.mutedText(
                                                                ctx,
                                                              ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                if (m.stockBefore != null &&
                                                    m.stockAfter != null) ...[
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    'Stock: ${formatQuantity(m.stockBefore!)} → ${formatQuantity(m.stockAfter!)}$unitSuffix',
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: AppTheme.mutedText(
                                                        ctx,
                                                      ),
                                                      fontFeatures: AppTheme
                                                          .tabularFigures,
                                                    ),
                                                  ),
                                                ],
                                                if (m.notes != null &&
                                                    m.notes!
                                                        .trim()
                                                        .isNotEmpty) ...[
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    m.notes!,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontStyle:
                                                          FontStyle.italic,
                                                      color: AppTheme.mutedText(
                                                        ctx,
                                                      ),
                                                    ),
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 3,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: badgeColor.withValues(
                                                    alpha: 0.12,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(20),
                                                ),
                                                child: Text(
                                                  qtyText,
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: badgeColor,
                                                    fontFeatures:
                                                        AppTheme.tabularFigures,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                m.isDelivery
                                                    ? 'DELIVERY'
                                                    : 'ADJUST',
                                                style: TextStyle(
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w700,
                                                  letterSpacing: 0.4,
                                                  color: AppTheme.mutedText(
                                                    ctx,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                                  ],
                                ),
                              ),
                            ),

                            // Bottom PDF Export & Print Bar
                            if (items.isNotEmpty) ...[
                              const Divider(height: 1),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  10,
                                  20,
                                  14,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: isExportingPdf
                                            ? null
                                            : () => runPdfExport(
                                                  saveToFile: true,
                                                ),
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(0, 42),
                                          foregroundColor:
                                              AppTheme.accentOrange,
                                          side: BorderSide(
                                            color: AppTheme.accentOrange
                                                .withValues(alpha: 0.45),
                                          ),
                                        ),
                                        icon: Icon(
                                          isDesktop
                                              ? Icons.download_rounded
                                              : Icons.share_rounded,
                                          size: 18,
                                        ),
                                        label: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            isDesktop
                                                ? 'Save PDF'
                                                : 'Share PDF',
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        onPressed: isExportingPdf
                                            ? null
                                            : () => runPdfExport(
                                                  saveToFile: false,
                                                ),
                                        style: ElevatedButton.styleFrom(
                                          minimumSize: const Size(0, 42),
                                        ),
                                        icon: isExportingPdf
                                            ? const SizedBox(
                                                width: 16,
                                                height: 16,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: Colors.white,
                                                    ),
                                              )
                                            : const Icon(
                                                Icons.print_rounded,
                                                size: 18,
                                              ),
                                        label: const FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text('Print PDF'),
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
                    ),
                  ),
                );
              },
            );
          },
        ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final provider = context.watch<ProductProvider>();
    final allProducts = provider.allProducts;
    final categories = provider.categories;

    // Reset category if deleted
    if (_selectedCategory != 'All' && !categories.contains(_selectedCategory)) {
      _selectedCategory = 'All';
    }

    final filtered = _filterAndSort(allProducts);
    final lowCount = allProducts
        .where((p) => p.stock > 0 && p.stock <= 5)
        .length;
    final outCount = allProducts.where((p) => p.stock <= 0).length;
    final inStockCount = allProducts.where((p) => p.stock > 5).length;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = screenWidth < 360;
    final useCompactActions = screenWidth < 540;
    final horizontalPadding = isCompact ? 12.0 : 20.0;
    final isWide = screenWidth >= 760;

    return Scaffold(
      body: RefreshIndicator(
        color: AppTheme.accentOrange,
        onRefresh: () => context.read<ProductProvider>().refreshProducts(),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                // ── Clean App Bar ──
                SliverAppBar(
                  pinned: true,
                  toolbarHeight: 68,
                  backgroundColor: theme.scaffoldBackgroundColor,
                  titleSpacing: isCompact ? 14 : 20,
                  title: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Flexible(
                        child: Text(
                          'Inventory',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.subtleSurface(context),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: AppTheme.borderColor(context),
                          ),
                        ),
                        child: Text(
                          '${allProducts.length}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedText(context),
                            fontFeatures: AppTheme.tabularFigures,
                          ),
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    if (useCompactActions)
                      IconButton(
                        tooltip: 'Supplier Deliveries',
                        visualDensity: VisualDensity.compact,
                        onPressed: allProducts.isEmpty
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                _showDeliveriesLogSheet(context, allProducts);
                              },
                        icon: const Icon(
                          Icons.local_shipping_outlined,
                          color: AppTheme.accentTeal,
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(right: 4, left: 4),
                        child: OutlinedButton.icon(
                          onPressed: allProducts.isEmpty
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  _showDeliveriesLogSheet(context, allProducts);
                                },
                          style: OutlinedButton.styleFrom(
                            minimumSize: Size(0, isWide ? 42 : 38),
                            padding: EdgeInsets.symmetric(
                              horizontal: isWide ? 14 : 10,
                              vertical: 8,
                            ),
                            foregroundColor: AppTheme.accentTeal,
                            side: BorderSide(
                              color: AppTheme.accentTeal.withValues(
                                alpha: 0.35,
                              ),
                            ),
                          ),
                          icon: const Icon(
                            Icons.local_shipping_outlined,
                            size: 18,
                          ),
                          label: Text(isWide ? 'Deliveries' : 'Stock In'),
                        ),
                      ),
                    PopupMenuButton<InventorySort>(
                      tooltip: 'Sort products',
                      initialValue: _sortBy,
                      onSelected: (val) {
                        HapticFeedback.selectionClick();
                        setState(() => _sortBy = val);
                      },
                      icon: const Icon(Icons.swap_vert_rounded),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      ),
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: InventorySort.nameAsc,
                          child: Text('Name (A–Z)'),
                        ),
                        PopupMenuItem(
                          value: InventorySort.stockLowFirst,
                          child: Text('Stock (Lowest first)'),
                        ),
                        PopupMenuItem(
                          value: InventorySort.priceHighFirst,
                          child: Text('Price (Highest first)'),
                        ),
                        PopupMenuItem(
                          value: InventorySort.profitHighFirst,
                          child: Text('Profit (Highest first)'),
                        ),
                      ],
                    ),
                    if (useCompactActions)
                      IconButton(
                        tooltip: 'Export PDF',
                        visualDensity: VisualDensity.compact,
                        onPressed: allProducts.isEmpty
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                _showExportInventoryPdfSheet(
                                  context: context,
                                  allProducts: allProducts,
                                  categories: categories,
                                );
                              },
                        icon: const Icon(
                          Icons.picture_as_pdf_outlined,
                          color: AppTheme.accentOrange,
                        ),
                      )
                    else
                      Padding(
                        padding: EdgeInsets.only(
                          right: isWide ? 6 : 16,
                          left: 4,
                        ),
                        child: OutlinedButton.icon(
                          onPressed: allProducts.isEmpty
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  _showExportInventoryPdfSheet(
                                    context: context,
                                    allProducts: allProducts,
                                    categories: categories,
                                  );
                                },
                          style: OutlinedButton.styleFrom(
                            minimumSize: Size(0, isWide ? 42 : 38),
                            padding: EdgeInsets.symmetric(
                              horizontal: isWide ? 14 : 12,
                              vertical: 8,
                            ),
                            foregroundColor: AppTheme.accentOrange,
                            side: BorderSide(
                              color: AppTheme.accentOrange.withValues(
                                alpha: 0.35,
                              ),
                            ),
                          ),
                          icon: const Icon(
                            Icons.picture_as_pdf_outlined,
                            size: 18,
                          ),
                          label: Text(isWide ? 'Export PDF' : 'PDF'),
                        ),
                      ),
                    if (isWide)
                      Padding(
                        padding: const EdgeInsets.only(right: 20, left: 4),
                        child: ElevatedButton.icon(
                          onPressed: () => _navigateToAdd(context),
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                          ),
                          icon: const Icon(Icons.add_rounded, size: 20),
                          label: const Text('Add Product'),
                        ),
                      )
                    else if (useCompactActions)
                      const SizedBox(width: 4),
                  ],
                ),

                // ── Stock Health Filter Strip ──
                SliverToBoxAdapter(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Row(
                      children: [
                        _StatusFilterChip(
                          label: 'All Items',
                          count: allProducts.length,
                          color: AppTheme.accentOrange,
                          isSelected: _stockFilter == StockFilter.all,
                          onTap: () =>
                              setState(() => _stockFilter = StockFilter.all),
                        ),
                        const SizedBox(width: 8),
                        _StatusFilterChip(
                          label: 'Healthy',
                          count: inStockCount,
                          color: AppTheme.accentTeal,
                          isSelected: _stockFilter == StockFilter.inStock,
                          onTap: () => setState(
                            () => _stockFilter = StockFilter.inStock,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _StatusFilterChip(
                          label: 'Low Stock',
                          count: lowCount,
                          color: AppTheme.accentAmber,
                          isSelected: _stockFilter == StockFilter.lowStock,
                          onTap: () => setState(
                            () => _stockFilter = StockFilter.lowStock,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _StatusFilterChip(
                          label: 'Out of Stock',
                          count: outCount,
                          color: AppTheme.accentRose,
                          isSelected: _stockFilter == StockFilter.outOfStock,
                          onTap: () => setState(
                            () => _stockFilter = StockFilter.outOfStock,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // ── Search & Barcode Bar ──
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontalPadding,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            onChanged: (value) {
                              setState(() => _searchQuery = value);
                            },
                            onSubmitted: (value) async {
                              if (parseOrderBarcode(value) != null) {
                                final handled = await handleOrderBarcodeScan(
                                  context,
                                  value,
                                );
                                if (handled && mounted) {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                }
                              }
                            },
                            decoration: InputDecoration(
                              hintText:
                                  'Search product, category, or barcode...',
                              prefixIcon: Icon(
                                Icons.search_rounded,
                                color: AppTheme.mutedText(context),
                                size: 20,
                              ),
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      tooltip: 'Clear search',
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                      ),
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                    )
                                  : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Material(
                          color: theme.cardTheme.color,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              AppTheme.radiusMd,
                            ),
                            side: BorderSide(
                              color: AppTheme.borderColor(context),
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(
                              AppTheme.radiusMd,
                            ),
                            onTap: _scanBarcode,
                            child: const SizedBox(
                              width: 50,
                              height: 50,
                              child: Icon(
                                Icons.qr_code_scanner_rounded,
                                color: AppTheme.accentOrange,
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // ── Category Filter Chips ──
                if (categories.length > 1)
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 52,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          10,
                          horizontalPadding,
                          4,
                        ),
                        itemCount: categories.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final cat = categories[index];
                          final isSelected = _selectedCategory == cat;
                          return ChoiceChip(
                            label: Text(cat),
                            selected: isSelected,
                            showCheckmark: false,
                            onSelected: (_) {
                              HapticFeedback.selectionClick();
                              setState(() => _selectedCategory = cat);
                            },
                            backgroundColor: theme.cardTheme.color,
                            selectedColor: AppTheme.accentOrange,
                            side: BorderSide(
                              color: isSelected
                                  ? AppTheme.accentOrange
                                  : AppTheme.borderColor(context),
                            ),
                            labelStyle: TextStyle(
                              color: isSelected
                                  ? Colors.white
                                  : theme.colorScheme.onSurface,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              fontSize: 13,
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                // ── Product List / Grid ──
                if (provider.isLoading)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      16,
                      horizontalPadding,
                      96,
                    ),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (_, _) => const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Skeleton(height: 88, borderRadius: 16),
                        ),
                        childCount: 6,
                      ),
                    ),
                  )
                else if (allProducts.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _EmptyInventoryState(
                      icon: Icons.inventory_2_outlined,
                      title: 'Your inventory is empty',
                      subtitle:
                          'Add your store products, prices, and barcodes to start selling.',
                      actionLabel: 'Add First Product',
                      onAction: () => _navigateToAdd(context),
                    ),
                  )
                else if (filtered.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _EmptyInventoryState(
                      icon: Icons.filter_alt_off_rounded,
                      title: 'No matching products',
                      subtitle:
                          'Try adjusting your search query, category, or stock filter.',
                      actionLabel: 'Reset Filters',
                      onAction: _resetFilters,
                    ),
                  )
                else if (isWide)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      14,
                      horizontalPadding,
                      96,
                    ),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent:
                            MediaQuery.sizeOf(context).width >= 1140
                            ? 420
                            : 480,
                        mainAxisExtent: 120,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final product = filtered[index];
                        return _InventoryProductCard(
                          product: product,
                          onEdit: () => _navigateToEdit(context, product),
                          onDelete: () => _confirmDelete(context, product),
                          onRecordDelivery: () => _showRecordDeliverySheet(
                            context,
                            allProducts,
                            initialProduct: product,
                          ),
                        );
                      }, childCount: filtered.length),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      14,
                      horizontalPadding,
                      96,
                    ),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final product = filtered[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _InventoryProductCard(
                            product: product,
                            onEdit: () => _navigateToEdit(context, product),
                            onDelete: () => _confirmDelete(context, product),
                            onRecordDelivery: () => _showRecordDeliverySheet(
                              context,
                              allProducts,
                              initialProduct: product,
                            ),
                          ),
                        );
                      }, childCount: filtered.length),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: isWide
          ? null
          : FloatingActionButton.extended(
              heroTag: 'product_list_fab',
              onPressed: () => _navigateToAdd(context),
              backgroundColor: AppTheme.accentOrange,
              foregroundColor: Colors.white,
              elevation: 3,
              icon: const Icon(Icons.add_rounded),
              label: const Text(
                'Add Product',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
    );
  }

  void _navigateToAdd(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const AddEditProductScreen()));
  }

  void _navigateToEdit(BuildContext context, Product product) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => AddEditProductScreen(product: product)),
    );
  }

  void _confirmDelete(BuildContext context, Product product) {
    final auth = context.read<AuthProvider>();
    final TextEditingController pinController = TextEditingController();
    String? pinError;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text(
            'Delete Product?',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Remove "${product.name}" from your inventory? Past sales records will be preserved.',
              ),
              if (auth.currentUser?.hasPin == true) ...[
                const SizedBox(height: 16),
                const Text(
                  'Enter account PIN to authorize deletion:',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: pinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: InputDecoration(
                    hintText: '••••',
                    errorText: pinError,
                    counterText: '',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final authProvider = context.read<AuthProvider>();
                final prodProvider = context.read<ProductProvider>();
                final messenger = ScaffoldMessenger.of(context);

                if (auth.currentUser?.hasPin == true) {
                  final entered = pinController.text.trim();
                  if (entered.isEmpty) {
                    setDialogState(() => pinError = 'PIN required');
                    return;
                  }
                  final ok = await authProvider.verifyPin(entered);
                  if (!ok) {
                    setDialogState(() => pinError = 'Incorrect PIN');
                    return;
                  }
                }
                try {
                  await prodProvider.deleteProduct(product.id!);
                  if (ctx.mounted) Navigator.pop(ctx);
                  messenger.showSnackBar(
                    SnackBar(content: Text('Removed "${product.name}"')),
                  );
                } catch (e) {
                  if (ctx.mounted) {
                    setDialogState(
                      () => pinError = e.toString().replaceFirst(
                        'Exception: ',
                        '',
                      ),
                    );
                  }
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.accentRose,
                minimumSize: const Size(96, 44),
              ),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusFilterChip extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;

  const _StatusFilterChip({
    required this.label,
    required this.count,
    required this.color,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      color: isSelected ? color.withValues(alpha: 0.12) : theme.cardTheme.color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        side: BorderSide(
          color: isSelected ? color : AppTheme.borderColor(context),
          width: isSelected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected ? color : theme.colorScheme.onSurface,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: isSelected ? color : AppTheme.mutedText(context),
                  fontFeatures: AppTheme.tabularFigures,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InventoryProductCard extends StatelessWidget {
  final Product product;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onRecordDelivery;

  const _InventoryProductCard({
    required this.product,
    required this.onEdit,
    required this.onDelete,
    this.onRecordDelivery,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOut = product.stock <= 0;
    final isLow = product.stock > 0 && product.stock <= 5;
    final statusColor = isOut
        ? AppTheme.accentRose
        : (isLow ? AppTheme.accentAmber : AppTheme.accentTeal);
    final statusLabel = isOut
        ? 'Out of stock'
        : (isLow
              ? '${formatQuantity(product.stock)} low'
              : '${formatQuantity(product.stock)} in stock');

    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompactCard = screenWidth < 400;
    final thumbSize = isCompactCard ? 48.0 : 62.0;

    return Container(
      decoration: BoxDecoration(
        color: theme.cardTheme.color,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: AppTheme.borderColor(context)),
        boxShadow: AppTheme.cardShadow(context),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onEdit,
          borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              isCompactCard ? 8 : 12,
              10,
              isCompactCard ? 2 : 6,
              10,
            ),
            child: Row(
              children: [
                // Product Thumbnail
                Container(
                  width: thumbSize,
                  height: thumbSize,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: AppTheme.subtleSurface(context),
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    border: Border.all(
                      color: AppTheme.borderColor(
                        context,
                      ).withValues(alpha: 0.6),
                    ),
                  ),
                  child: ProductImageView(
                    imagePath: product.imagePath,
                    fit: BoxFit.cover,
                    placeholder: Icon(
                      Icons.inventory_2_outlined,
                      color: AppTheme.mutedText(context),
                      size: 26,
                    ),
                  ),
                ),
                SizedBox(width: isCompactCard ? 8 : 14),

                // Product Identity & Metadata
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: isCompactCard ? 13.5 : 15,
                          letterSpacing: -0.2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            product.category?.isNotEmpty == true
                                ? product.category!
                                : 'Uncategorized',
                            style: TextStyle(
                              fontSize: isCompactCard ? 11 : 12,
                              fontWeight: FontWeight.w500,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                          if (product.variants.isNotEmpty) ...[
                            Text(
                              '•',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.mutedText(context),
                              ),
                            ),
                            Text(
                              '${product.variants.length} variants',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.accentIndigo,
                              ),
                            ),
                          ],
                          if (product.barcode != null &&
                              product.barcode!.isNotEmpty) ...[
                            Icon(
                              Icons.qr_code_rounded,
                              size: 13,
                              color: AppTheme.mutedText(context),
                            ),
                          ],
                          if (product.lastDeliveryDate != null)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.local_shipping_outlined,
                                  size: 11.5,
                                  color: AppTheme.accentTeal,
                                ),
                                const SizedBox(width: 3),
                                Flexible(
                                  child: Text(
                                    'Del: ${DateFormat('MMM d').format(product.lastDeliveryDate!)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.accentTeal,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                SizedBox(width: isCompactCard ? 6 : 8),

                // Price, Cost/Profit & Stock Status
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '₱${product.price.toStringAsFixed(2)}',
                      style: TextStyle(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w800,
                        fontSize: isCompactCard ? 13.5 : 15,
                        fontFeatures: AppTheme.tabularFigures,
                      ),
                    ),
                    if (product.costPrice != null &&
                        product.unitProfit != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        isCompactCard
                            ? '${product.unitProfit! < 0 ? '-' : '+'}₱${product.unitProfit!.abs().toStringAsFixed(2)}'
                            : 'Cost ₱${product.costPrice!.toStringAsFixed(2)} · ${product.unitProfit! < 0 ? '-' : '+'}₱${product.unitProfit!.abs().toStringAsFixed(2)}',
                        style: TextStyle(
                          color: product.unitProfit! < 0
                              ? AppTheme.accentRose
                              : AppTheme.accentTeal,
                          fontWeight: FontWeight.w700,
                          fontSize: isCompactCard ? 10 : 11,
                          fontFeatures: AppTheme.tabularFigures,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isCompactCard ? 6 : 8,
                        vertical: isCompactCard ? 2 : 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        isCompactCard
                            ? (isOut
                                  ? 'Out'
                                  : (isLow
                                        ? '${formatQuantity(product.stock)} low'
                                        : '${formatQuantity(product.stock)} left'))
                            : statusLabel,
                        style: TextStyle(
                          color: statusColor,
                          fontWeight: FontWeight.w700,
                          fontSize: isCompactCard ? 10 : 11,
                          fontFeatures: AppTheme.tabularFigures,
                        ),
                      ),
                    ),
                  ],
                ),

                // Accessible Action Menu (48dp touch target)
                PopupMenuButton<String>(
                  tooltip: 'Product options',
                  icon: Icon(
                    Icons.more_vert_rounded,
                    size: 20,
                    color: AppTheme.mutedText(context),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  ),
                  onSelected: (value) {
                    if (value == 'delivery') {
                      onRecordDelivery?.call();
                    } else if (value == 'edit') {
                      onEdit();
                    } else if (value == 'delete') {
                      onDelete();
                    }
                  },
                  itemBuilder: (_) => [
                    if (onRecordDelivery != null)
                      const PopupMenuItem(
                        value: 'delivery',
                        child: Row(
                          children: [
                            Icon(
                              Icons.local_shipping_outlined,
                              size: 18,
                              color: AppTheme.accentTeal,
                            ),
                            SizedBox(width: 10),
                            Text('Record Delivery'),
                          ],
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined, size: 18),
                          SizedBox(width: 10),
                          Text('Edit Product'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: AppTheme.accentRose,
                          ),
                          SizedBox(width: 10),
                          Text(
                            'Delete',
                            style: TextStyle(color: AppTheme.accentRose),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyInventoryState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  const _EmptyInventoryState({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: AppTheme.accentOrange.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 34, color: AppTheme.accentOrange),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                subtitle,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: AppTheme.mutedText(context),
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}

/// Disposes modal-owned controllers only when the bottom sheet route actually
/// unmounts (after its dismiss animation completes), preventing disposed
/// controller errors during pop transitions.
class _ModalControllerScope extends StatefulWidget {
  final VoidCallback onDispose;
  final Widget child;

  const _ModalControllerScope({required this.onDispose, required this.child});

  @override
  State<_ModalControllerScope> createState() => _ModalControllerScopeState();
}

class _ModalControllerScopeState extends State<_ModalControllerScope> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
