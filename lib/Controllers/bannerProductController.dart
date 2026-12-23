import 'dart:convert';
import 'package:get/get.dart';
import 'package:graba2z/Configs/config.dart';
import 'package:http/http.dart' as http;

/// Banner/category products page.
///
/// Previously this downloaded the whole catalogue (2,739 products,
/// ~51s on the live API) and filtered on the phone. Now the incoming
/// name/slug is resolved to a brand or parent-category ID (the server
/// silently ignores name/slug filter values and returns everything)
/// and products are paged from shop-query, 60 at a time. Names that
/// resolve to neither (e.g. subcategory slugs) fall back to a
/// server-side search plus the old local filter on that small set.
class bannerProductController extends GetxController {
  var bannerProductList = <dynamic>[].obs;
  var isLoading = false.obs;
  var isLoadingMore = false.obs;
  var hasMore = false.obs;
  var totalCount = 0.obs;

  static const int pageLimit = 60;

  int _generation = 0;
  int _currentPage = 1;
  String? _resolvedParam; // 'brand' or 'parentCategory'
  String? _resolvedId;

  // Brand/category directory, fetched once per app session.
  static List<dynamic>? _brandsCache;
  static List<dynamic>? _categoriesCache;

  Future<void> fetchProductsByName({String? name}) async {
    final generation = ++_generation;
    _currentPage = 1;
    _resolvedParam = null;
    _resolvedId = null;
    totalCount.value = 0;
    hasMore.value = false;
    try {
      isLoading(true);
      final query = (name ?? '').trim();

      if (query.isEmpty) {
        await _fetchShopQueryPage(generation, page: 1, append: false);
        return;
      }

      final resolved = await _resolve(query);
      if (generation != _generation) return;
      if (resolved != null) {
        _resolvedParam = resolved.$1;
        _resolvedId = resolved.$2;
        await _fetchShopQueryPage(generation, page: 1, append: false);
        return;
      }

      // Unresolved name (subcategory slug etc.): server search, then
      // the same local brand/category matching as before.
      final uri = Uri.parse(Configss.product).replace(queryParameters: {
        'search': query.replaceAll('-', ' '),
        'limit': '100',
      });
      final response = await http.get(uri);
      if (generation != _generation) return;
      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded is List) {
          final search = query.toLowerCase();
          final filtered = decoded.where((p) => _matches(p, search)).toList();
          bannerProductList.value =
              filtered.isNotEmpty ? filtered : decoded;
          totalCount.value = bannerProductList.length;
        } else {
          bannerProductList.clear();
        }
      } else {
        Get.snackbar("Error", "Status ${response.statusCode}");
      }
    } catch (e) {
      if (generation == _generation) Get.snackbar("Error", e.toString());
    } finally {
      if (generation == _generation) isLoading(false);
    }
  }

  Future<void> loadMore() async {
    if (isLoading.value || isLoadingMore.value || !hasMore.value) return;
    final generation = _generation;
    try {
      isLoadingMore(true);
      await _fetchShopQueryPage(generation,
          page: _currentPage + 1, append: true);
    } finally {
      isLoadingMore(false);
    }
  }

  Future<void> _fetchShopQueryPage(
    int generation, {
    required int page,
    required bool append,
  }) async {
    final params = <String, String>{
      'page': page.toString(),
      'limit': pageLimit.toString(),
    };
    if (_resolvedParam != null && _resolvedId != null) {
      params[_resolvedParam!] = _resolvedId!;
    }
    final uri = Uri.parse(Configss.shopQueryProducts)
        .replace(queryParameters: params);
    final response = await http.get(uri);
    if (generation != _generation) return; // stale response
    if (response.statusCode != 200) {
      if (!append) Get.snackbar("Error", "Status ${response.statusCode}");
      return;
    }
    final decoded = json.decode(response.body);
    final products = (decoded is Map && decoded['products'] is List)
        ? decoded['products'] as List
        : const [];
    if (decoded is Map && decoded['totalCount'] is num) {
      totalCount.value = (decoded['totalCount'] as num).toInt();
    }
    hasMore.value = products.length >= pageLimit;
    _currentPage = page;
    if (append) {
      bannerProductList.addAll(products);
    } else {
      bannerProductList.value = List<dynamic>.from(products);
    }
  }

  /// Resolves a name/slug/ID to (filterParam, id) for brand or
  /// parent category, or null when neither matches.
  Future<(String, String)?> _resolve(String query) async {
    final q = query.toLowerCase();
    final results = await Future.wait([_brands(), _categories()]);
    for (final brand in results[0]) {
      if (_matchesEntry(brand, q)) return ('brand', brand['_id'].toString());
    }
    for (final category in results[1]) {
      if (_matchesEntry(category, q)) {
        return ('parentCategory', category['_id'].toString());
      }
    }
    return null;
  }

  bool _matchesEntry(dynamic entry, String q) {
    if (entry is! Map) return false;
    return entry['_id']?.toString().toLowerCase() == q ||
        entry['slug']?.toString().toLowerCase() == q ||
        entry['name']?.toString().toLowerCase() == q;
  }

  Future<List<dynamic>> _brands() async {
    if (_brandsCache != null) return _brandsCache!;
    try {
      final res = await http.get(Uri.parse('${Configss.baseUrl}/api/brands'));
      if (res.statusCode == 200) {
        final decoded = json.decode(res.body);
        if (decoded is List) return _brandsCache = decoded;
      }
    } catch (_) {}
    return const [];
  }

  Future<List<dynamic>> _categories() async {
    if (_categoriesCache != null) return _categoriesCache!;
    try {
      final res =
          await http.get(Uri.parse('${Configss.baseUrl}/api/categories'));
      if (res.statusCode == 200) {
        final decoded = json.decode(res.body);
        if (decoded is List) return _categoriesCache = decoded;
      }
    } catch (_) {}
    return const [];
  }

  bool _matches(dynamic p, String search) {
    if (p is! Map) return false;
    bool hit(dynamic node) =>
        (node?['name']?.toString().toLowerCase().contains(search) ?? false) ||
        (node?['slug']?.toString().toLowerCase().contains(search) ?? false);
    return hit(p['brand']) ||
        hit(p['parentCategory']) ||
        hit(p['category']) ||
        hit(p['subCategory']) ||
        hit(p['subCategory2']);
  }
}
