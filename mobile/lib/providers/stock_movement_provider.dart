import 'package:flutter/material.dart';
import '../models/product.dart';
import '../models/stock_movement.dart';
import '../services/api_service.dart';

/// Lazy-loaded stock movements & supplier delivery log.
///
/// To keep Render and Neon free-tier usage minimal, this provider does NOT
/// fetch on app startup or background polling; it loads on demand when
/// Inventory Deliveries or Best Sellers is opened, with delta sync (`?since=`)
/// and a 30-second freshness window.
class StockMovementProvider with ChangeNotifier {
  List<StockMovement> _movements = [];
  bool _isLoading = false;
  bool _hasLoaded = false;
  String? _errorMessage;
  int? _userId;
  String? _cursor;
  Future<void>? _inFlight;
  DateTime? _lastFetchedAt;
  static const Duration _freshnessWindow = Duration(seconds: 30);

  List<StockMovement> get movements => List.unmodifiable(_movements);
  List<StockMovement> get deliveries =>
      List.unmodifiable(_movements.where((m) => m.isDelivery));
  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  String? get errorMessage => _errorMessage;

  void setUserId(int? userId) {
    if (_userId != userId) {
      _userId = userId;
      _hasLoaded = false;
      _cursor = null;
      _lastFetchedAt = null;
      _movements = [];
      _errorMessage = null;
      notifyListeners();
    }
  }

  void _setMovements(List<StockMovement> list) {
    _movements = list;
    for (final m in list) {
      final u = m.updatedAt;
      if (u != null && (_cursor == null || u.compareTo(_cursor!) > 0)) {
        _cursor = u;
      }
    }
  }

  void _merge(Iterable<StockMovement> incoming) {
    final byId = <int, StockMovement>{
      for (final m in _movements)
        if (m.id != null) m.id!: m,
    };
    for (final m in incoming) {
      if (m.id != null) byId[m.id!] = m;
    }
    final merged = byId.values.toList()
      ..sort((a, b) {
        final cmp = b.deliveryDate.compareTo(a.deliveryDate);
        if (cmp != 0) return cmp;
        return (b.id ?? 0).compareTo(a.id ?? 0);
      });
    _setMovements(merged);
  }

  /// Loads stock movements on demand. Skips redundant calls within 30 seconds.
  Future<void> fetchMovements({bool silent = false}) {
    if (_userId == null) return Future.value();
    if (_hasLoaded &&
        _lastFetchedAt != null &&
        DateTime.now().difference(_lastFetchedAt!) < _freshnessWindow) {
      return Future.value();
    }
    return refreshMovements(silent: silent);
  }

  /// Forces a delta sync from `/api/stock-movements`.
  Future<void> refreshMovements({bool silent = false}) {
    if (_userId == null) return Future.value();
    return _inFlight ??= _load(silent: silent || _hasLoaded).whenComplete(() {
      _inFlight = null;
    });
  }

  Future<void> _load({required bool silent}) async {
    if (!silent) {
      _isLoading = true;
      notifyListeners();
    }

    final requestedFor = _userId;
    final since = _hasLoaded ? _cursor : null;
    try {
      final remote = await ApiService.instance.getStockMovements(since: since);
      if (requestedFor != _userId) return;
      final parsed = remote
          .whereType<Map>()
          .map((m) => StockMovement.fromJson(Map<String, dynamic>.from(m)));
      if (since == null) {
        _setMovements(
          parsed.toList()
            ..sort((a, b) {
              final cmp = b.deliveryDate.compareTo(a.deliveryDate);
              if (cmp != 0) return cmp;
              return (b.id ?? 0).compareTo(a.id ?? 0);
            }),
        );
      } else if (remote.isNotEmpty) {
        _merge(parsed);
      }
      _hasLoaded = true;
      _lastFetchedAt = DateTime.now();
      _errorMessage = null;
    } catch (e) {
      debugPrint('[StockMovementProvider] fetch error: $e');
      _errorMessage = ApiService.describeError(
        e,
        'Unable to load delivery logs.',
      );
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Records a supplier stock delivery (or stock adjustment) on the backend.
  /// Returns the updated server [Product] so [ProductProvider] can apply it
  /// immediately without an extra network round-trip.
  Future<Product?> recordDelivery({
    required int productId,
    required double quantity,
    required DateTime deliveryDate,
    String type = 'delivery',
    double? unitCost,
    bool updateCostPrice = false,
    String? supplierName,
    String? notes,
  }) async {
    try {
      final res = await ApiService.instance.createStockMovement(
        productId: productId,
        quantity: quantity,
        deliveryDate: deliveryDate,
        type: type,
        unitCost: unitCost,
        updateCostPrice: updateCostPrice,
        supplierName: supplierName,
        notes: notes,
      );

      if (res['movement'] is Map) {
        final movement = StockMovement.fromJson(
          Map<String, dynamic>.from(res['movement'] as Map),
        );
        _merge([movement]);
        _hasLoaded = true;
        _lastFetchedAt = DateTime.now();
        notifyListeners();
      }

      if (res['product'] is Map) {
        return Product.fromJson(
          Map<String, dynamic>.from(res['product'] as Map),
        );
      }
      return null;
    } catch (e) {
      throw Exception(
        ApiService.describeError(e, 'Failed to record stock delivery.'),
      );
    }
  }

  void clearData() {
    _movements = [];
    _userId = null;
    _hasLoaded = false;
    _cursor = null;
    _lastFetchedAt = null;
    _errorMessage = null;
    notifyListeners();
  }
}
