import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsProvider with ChangeNotifier {
  static const String _legacyDefaultStoreName = 'Mini-Store';
  static const String _legacyDefaultAddress = 'Your Address Here';
  static const String _legacyDefaultPhone = '09XX XXX XXXX';

  int? _userId;
  String _defaultStoreName = '';
  String _storeName = '';
  String _storeAddress = '';
  String _storePhone = '';
  String _gcashNumber = '';
  String _gcashQrPath = '';
  String _businessPhotoPath = '';
  String _receiptPaperSize = '58mm'; // '58mm' or '80mm'
  String _receiptFooterNote = 'THANK YOU FOR YOUR PURCHASE!';
  ThemeMode _themeMode = ThemeMode.system;

  static bool _isPlaceholderName(String? value) {
    final v = value?.trim() ?? '';
    return v.isEmpty ||
        v.toLowerCase() == _legacyDefaultStoreName.toLowerCase();
  }

  static bool _isPlaceholderAddress(String? value) {
    final v = value?.trim() ?? '';
    return v.isEmpty || v.toLowerCase() == _legacyDefaultAddress.toLowerCase();
  }

  static bool _isPlaceholderPhone(String? value) {
    final v = value?.trim() ?? '';
    return v.isEmpty || v.toLowerCase() == _legacyDefaultPhone.toLowerCase();
  }

  /// Resolves the store's active display/print name from saved Settings first,
  /// falling back to the signed-in store account name (e.g. "LAKLAK EN RELAX")
  /// and finally "TindaKo" only if neither is set.
  String effectiveStoreName([String? fallbackAccountName]) {
    if (!_isPlaceholderName(_storeName)) return _storeName.trim();
    if (!_isPlaceholderName(fallbackAccountName)) {
      return fallbackAccountName!.trim();
    }
    if (!_isPlaceholderName(_defaultStoreName)) return _defaultStoreName.trim();
    return 'TindaKo';
  }

  String get storeName => !_isPlaceholderName(_storeName)
      ? _storeName.trim()
      : (!_isPlaceholderName(_defaultStoreName)
            ? _defaultStoreName.trim()
            : '');
  String get storeAddress => _storeAddress;
  String get storePhone => _storePhone;
  String get gcashNumber => _gcashNumber;
  String get gcashQrPath => _gcashQrPath;
  String get businessPhotoPath => _businessPhotoPath;
  String get receiptPaperSize => _receiptPaperSize;
  String get receiptFooterNote => _receiptFooterNote;
  ThemeMode get themeMode => _themeMode;

  void setUserId(int? id, {String? defaultStoreName}) {
    final normalizedDefault = _isPlaceholderName(defaultStoreName)
        ? ''
        : defaultStoreName!.trim();
    if (_userId != id) {
      _userId = id;
      _defaultStoreName = normalizedDefault;
      if (id == null) {
        _storeName = '';
        _storeAddress = '';
        _storePhone = '';
        _gcashNumber = '';
        _gcashQrPath = '';
        _businessPhotoPath = '';
        _receiptPaperSize = '58mm';
        _receiptFooterNote = 'THANK YOU FOR YOUR PURCHASE!';
        notifyListeners();
        return;
      }
      _storeName = normalizedDefault;
      _storeAddress = '';
      _storePhone = '';
      notifyListeners();
      _loadSettings();
    } else if (normalizedDefault.isNotEmpty &&
        _defaultStoreName != normalizedDefault) {
      syncAccountName(normalizedDefault);
    }
  }

  /// Keeps the store's default name aligned with its live cloud account name
  /// when the account profile is loaded or renamed.
  void syncAccountName(String? fullName) {
    final clean = _isPlaceholderName(fullName) ? '' : fullName!.trim();
    if (clean.isEmpty) return;
    final previousDefault = _defaultStoreName;
    _defaultStoreName = clean;
    if (_isPlaceholderName(_storeName) || _storeName.trim() == previousDefault) {
      _storeName = clean;
      notifyListeners();
    }
  }

  String _getKey(String base) {
    if (_userId == null) return base;
    return '${base}_$_userId';
  }

  Future<void> _loadSettings() async {
    final requestedUserId = _userId;
    final prefs = await SharedPreferences.getInstance();
    if (requestedUserId != _userId) return;

    final savedName = prefs.getString(_getKey('storeName'));
    final savedAddress = prefs.getString(_getKey('storeAddress'));
    final savedPhone = prefs.getString(_getKey('storePhone'));

    _storeName = _isPlaceholderName(savedName)
        ? _defaultStoreName
        : savedName!.trim();
    _storeAddress = _isPlaceholderAddress(savedAddress)
        ? ''
        : savedAddress!.trim();
    _storePhone = _isPlaceholderPhone(savedPhone) ? '' : savedPhone!.trim();
    _gcashNumber = prefs.getString(_getKey('gcashNumber')) ?? '';
    _gcashQrPath = prefs.getString(_getKey('gcashQrPath')) ?? '';
    _businessPhotoPath = prefs.getString(_getKey('businessPhotoPath')) ?? '';
    _receiptPaperSize = prefs.getString(_getKey('receiptPaperSize')) ?? '58mm';
    _receiptFooterNote =
        prefs.getString(_getKey('receiptFooterNote')) ??
        'THANK YOU FOR YOUR PURCHASE!';
    final themeIndex = prefs.getInt(_getKey('themeMode')) ?? 0;
    _themeMode = ThemeMode.values[themeIndex];
    notifyListeners();
  }

  Future<void> updateStoreInfo({
    required String name,
    required String address,
    required String phone,
    String? gcashNumber,
    String? gcashQrPath,
    String? businessPhotoPath,
    String? receiptPaperSize,
    String? receiptFooterNote,
  }) async {
    final cleanName = _isPlaceholderName(name)
        ? _defaultStoreName
        : name.trim();
    final cleanAddress = _isPlaceholderAddress(address) ? '' : address.trim();
    final cleanPhone = _isPlaceholderPhone(phone) ? '' : phone.trim();

    _storeName = cleanName;
    if (cleanName.isNotEmpty) {
      _defaultStoreName = cleanName;
    }
    _storeAddress = cleanAddress;
    _storePhone = cleanPhone;
    if (gcashNumber != null) _gcashNumber = gcashNumber;
    if (gcashQrPath != null) _gcashQrPath = gcashQrPath;
    if (businessPhotoPath != null) _businessPhotoPath = businessPhotoPath;
    if (receiptPaperSize != null) _receiptPaperSize = receiptPaperSize;
    if (receiptFooterNote != null) _receiptFooterNote = receiptFooterNote;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_getKey('storeName'), cleanName);
    await prefs.setString(_getKey('storeAddress'), cleanAddress);
    await prefs.setString(_getKey('storePhone'), cleanPhone);
    await prefs.setString(_getKey('gcashNumber'), _gcashNumber);
    await prefs.setString(_getKey('gcashQrPath'), _gcashQrPath);
    await prefs.setString(_getKey('businessPhotoPath'), _businessPhotoPath);
    await prefs.setString(_getKey('receiptPaperSize'), _receiptPaperSize);
    await prefs.setString(_getKey('receiptFooterNote'), _receiptFooterNote);
    notifyListeners();
  }

  Future<void> setReceiptPaperSize(String size) async {
    if (size != '58mm' && size != '80mm') return;
    _receiptPaperSize = size;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_getKey('receiptPaperSize'), size);
    notifyListeners();
  }

  Future<void> setReceiptFooterNote(String note) async {
    _receiptFooterNote = note;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_getKey('receiptFooterNote'), note);
    notifyListeners();
  }

  Future<void> updateBusinessPhoto(String path) async {
    _businessPhotoPath = path;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_getKey('businessPhotoPath'), path);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_getKey('themeMode'), mode.index);
    notifyListeners();
  }
}
