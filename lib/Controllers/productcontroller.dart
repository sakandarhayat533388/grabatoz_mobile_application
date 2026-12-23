import 'dart:developer' as developer;
import 'package:graba2z/Configs/config.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

class ShopController extends GetxController {
  var productList = <dynamic>[].obs;
  var isLoading = false.obs;
  var isLoadingMore = false.obs;
  var hasMore = false.obs;

  /// Server-reported total for the current query, so the count label
  /// shows the full total while only one page is loaded.
  var totalCount = 0.obs;
  int _fetchGeneration = 0;

  /// Products are paged from the server (60 at a time). Fetching the
  /// whole catalogue took ~50s / 2,739 products on the live API.
  static const int pageLimit = 60;

  // Short-lived in-memory cache so revisiting a shop page is instant.
  static final Map<String, (DateTime, List<dynamic>, int)> _cache = {};
  static const Duration _cacheTtl = Duration(minutes: 5);

  // Last query, kept so loadMore() can fetch the next page.
  String? _lastId;
  String? _lastParentType;
  List<String> _lastMakeIds = const [];
  List<String> _lastBrandIds = const [];
  List<String> _lastModelIds = const [];
  List<String> _lastSeriesIds = const [];
  List<String> _lastManufacturerIds = const [];
  List<String> _lastSoldByIds = const [];
  String _lastSortBy = 'newest';
  int _currentPage = 1;

  // Whole catalogue, loaded once and kept 5 minutes. Category,
  // subcategory, brand and system filters then run locally and
  // instantly instead of reloading products from the server.
  static List<dynamic>? _catalogue;
  static DateTime? _catalogueAt;
  static Future<List<dynamic>>? _catalogueLoading;

  /// Shared catalogue for local filtering (filter drawer etc.).
  static Future<List<dynamic>> catalogue() => _loadCatalogue();

  static Future<List<dynamic>> _loadCatalogue() {
    final fresh = _catalogue != null &&
        _catalogueAt != null &&
        DateTime.now().difference(_catalogueAt!) < _cacheTtl;
    if (fresh) return Future.value(_catalogue!);
    return _catalogueLoading ??= () async {
      try {
        Future<Map<String, dynamic>?> fetchPage(int page) async {
          final uri = Uri.parse(Configss.shopQueryProducts).replace(
              queryParameters: {'page': page.toString(), 'limit': '120'});
          final res = await http.get(uri).timeout(const Duration(seconds: 60));
          if (res.statusCode != 200) return null;
          final decoded = json.decode(res.body);
          return decoded is Map<String, dynamic> ? decoded : null;
        }

        final first = await fetchPage(1);
        final total = (first?['totalCount'] as num?)?.toInt() ?? 0;
        final all = <dynamic>[...(first?['products'] as List? ?? [])];
        final pages = (total / 120).ceil();
        for (var start = 2; start <= pages; start += 24) {
          final batch = await Future.wait([
            for (var pg = start; pg < start + 24 && pg <= pages; pg++)
              fetchPage(pg),
          ]);
          for (final result in batch) {
            if (result != null && result['products'] is List) {
              all.addAll(result['products'] as List);
            }
          }
        }
        _catalogue = all;
        _catalogueAt = DateTime.now();
        return all;
      } finally {
        _catalogueLoading = null;
      }
    }();
  }

  static String _fieldId(dynamic v) {
    if (v is Map) return (v['_id'] ?? v['id'] ?? '').toString();
    return v?.toString() ?? '';
  }

  Future<void> fetchProducts({
    required String? id,
    required String? parentType,
    List<String> makeIds = const [],
    List<String> brandIds = const [],
    List<String> modelIds = const [],
    List<String> seriesIds = const [],
    List<String> manufacturerIds = const [],
    List<String> soldByIds = const [],
    String sortBy = 'newest',
    String? fallbackParentId,
    int page = 1,
    int limit = pageLimit,
    bool append = false,
  }) async {
    _lastId = id;
    _lastParentType = parentType;
    _lastMakeIds = makeIds;
    _lastBrandIds = brandIds;
    _lastModelIds = modelIds;
    _lastSeriesIds = seriesIds;
    _lastManufacturerIds = manufacturerIds;
    _lastSoldByIds = soldByIds;
    _lastSortBy = sortBy;
    _currentPage = page;
    final generation = append ? _fetchGeneration : ++_fetchGeneration;
    try {
      if (append) {
        isLoadingMore(true);
      } else {
        isLoading(true);
      }
      final catalogue = await _loadCatalogue();
      if (generation != _fetchGeneration) return;

      final lower = (parentType ?? '').toLowerCase().trim();
      final wantedId = (id ?? '').trim();
      bool matchesCategory(Map p) {
        if (wantedId.isEmpty || wantedId == '2') return true;
        if (lower == 'brand') return _fieldId(p['brand']) == wantedId;
        if (lower == 'parentcategory' || lower == 'category') {
          return _fieldId(p['parentCategory']) == wantedId;
        }
        if (lower == 'subcategory') {
          return [
            p['category'],
            p['subCategory'],
            p['subCategory2'],
            p['subCategory3'],
            p['subCategory4'],
          ].any((v) => _fieldId(v) == wantedId);
        }
        return true;
      }

      bool inIds(dynamic v, List<String> ids) =>
          ids.isEmpty || ids.contains(_fieldId(v));

      final filtered = catalogue.where((item) {
        if (item is! Map) return false;
        return matchesCategory(item) &&
            inIds(item['brand'], brandIds) &&
            inIds(item['make'], makeIds) &&
            inIds(item['model'], modelIds) &&
            inIds(item['series'], seriesIds) &&
            inIds(item['manufacturer'], manufacturerIds) &&
            inIds(item['soldBy'], soldByIds);
      }).toList();

      double priceOf(Map p) =>
          (p['offerPrice'] as num?)?.toDouble() ??
          (p['price'] as num?)?.toDouble() ??
          0;
      switch (sortBy) {
        case 'price-low':
          filtered.sort((a, b) => priceOf(a as Map).compareTo(priceOf(b as Map)));
          break;
        case 'price-high':
          filtered.sort((a, b) => priceOf(b as Map).compareTo(priceOf(a as Map)));
          break;
        case 'name':
          filtered.sort((a, b) => (a['name'] ?? '')
              .toString()
              .toLowerCase()
              .compareTo((b['name'] ?? '').toString().toLowerCase()));
          break;
        default:
          filtered.sort((a, b) => (b['createdAt'] ?? '')
              .toString()
              .compareTo((a['createdAt'] ?? '').toString()));
      }

      // Out of stock always last, from the very first screen.
      int stockRank(Map p) {
        final st = (p['stockStatus'] ?? '').toString().toLowerCase();
        if (st == 'out of stock') return 2;
        if (st == 'preorder' || st == 'pre order') return 1;
        return 0;
      }

      final ordered = [
        ...filtered.where((e) => stockRank(e as Map) == 0),
        ...filtered.where((e) => stockRank(e as Map) == 1),
        ...filtered.where((e) => stockRank(e as Map) == 2),
      ];
      totalCount.value = ordered.length;
      // Whole filtered list at once; the page reveals 60 at a time
      // locally, so Load More never reshuffles/refreshes the grid.
      productList.value = ordered;
      hasMore.value = false;
    } catch (e) {
      if (!append) Get.snackbar("Error", e.toString());
    } finally {
      isLoading(false);
      isLoadingMore(false);
    }
  }

  Future<void> loadMore() async {
    if (isLoading.value || isLoadingMore.value || !hasMore.value) return;
    await fetchProducts(
      id: _lastId,
      parentType: _lastParentType,
      makeIds: _lastMakeIds,
      brandIds: _lastBrandIds,
      modelIds: _lastModelIds,
      seriesIds: _lastSeriesIds,
      manufacturerIds: _lastManufacturerIds,
      soldByIds: _lastSoldByIds,
      sortBy: _lastSortBy,
      page: _currentPage + 1,
      append: true,
    );
  }

  Uri _buildProductsUri({
    required String? id,
    required String? parentType,
    required List<String> makeIds,
    required List<String> brandIds,
    required List<String> modelIds,
    required List<String> seriesIds,
    required List<String> manufacturerIds,
    required List<String> soldByIds,
    required String sortBy,
    required int page,
    required int limit,
  }) {
    final cleanMakeIds = makeIds.where((e) => e.trim().isNotEmpty).toList();
    final cleanBrandIds = brandIds.where((e) => e.trim().isNotEmpty).toList();
    final cleanModelIds = modelIds.where((e) => e.trim().isNotEmpty).toList();
    final cleanSeriesIds = seriesIds.where((e) => e.trim().isNotEmpty).toList();
    final cleanManufacturerIds =
        manufacturerIds.where((e) => e.trim().isNotEmpty).toList();
    final cleanSoldByIds = soldByIds.where((e) => e.trim().isNotEmpty).toList();

    // Always shop-query: it returns totalCount with the list, so the
    // count is correct for the applied filter the moment products
    // show (the plain endpoint has no total and needed a second
    // background request, leaving the previous count on screen).
    {
      final baseUri = Uri.parse(Configss.shopQueryProducts);
      final params = <String>[];

      void addParam(String key, String value) {
        params.add(
          '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value)}',
        );
      }

      for (final brandId in cleanBrandIds) {
        addParam('brand', brandId);
      }
      for (final makeId in cleanMakeIds) {
        addParam('make', makeId);
      }
      for (final modelId in cleanModelIds) {
        addParam('model', modelId);
      }
      for (final seriesId in cleanSeriesIds) {
        addParam('series', seriesId);
      }
      for (final manufacturerId in cleanManufacturerIds) {
        addParam('manufacturer', manufacturerId);
      }
      for (final soldById in cleanSoldByIds) {
        addParam('soldBy', soldById);
      }

      final productParam = _productFilterParam(parentType);
      if (productParam != null && id != null && id.trim().isNotEmpty) {
        addParam(productParam, id.trim());
      }

      addParam('page', page.toString());
      addParam('limit', limit.toString());
      if (sortBy.trim().isNotEmpty) {
        addParam('sortBy', sortBy.trim());
      }

      return baseUri.replace(query: params.join('&'));
    }

    final queryParams = <String, String>{
      'page': page.toString(),
      'limit': limit.toString(),
    };
    final productParam = _productFilterParam(parentType);
    if (productParam != null && id != null && id.trim().isNotEmpty) {
      queryParams[productParam] = id.trim();
    }

    return Uri.parse(Configss.product).replace(queryParameters: queryParams);
  }

  String? _productFilterParam(String? parentType) {
    final lower = (parentType ?? '').toLowerCase().trim();
    // Server filters subcategories via category=<subId>;
    // subcategory= is silently ignored and returns everything.
    if (lower == 'subcategory') return 'category';
    if (lower == 'parentcategory' || lower == 'category') return 'parentCategory';
    if (lower == 'brand') return 'brand';
    return 'parentCategory';
  }

  List<dynamic>? _extractProductList(dynamic decoded) {
    if (decoded is List) return decoded;
    if (decoded is Map<String, dynamic>) {
      for (final key in ['data', 'products', 'items', 'results']) {
        final value = decoded[key];
        if (value is List) return value;
        if (value is Map<String, dynamic>) {
          final nested = _extractProductList(value);
          if (nested != null) return nested;
        }
      }
    }
    return null;
  }

  // Future<void> fetchGamingZoneProducts({required String slug}) async {
  //   try {
  //     isLoading(true);

  //     final url =
  //         "https://api.grabatoz.ae/api/gaming-zone-pages/slug/$slug/products?limit=1200";

  //     final response = await http.get(Uri.parse(url));

  //     // 🔹 Debug raw response
  //     print("Raw Response Body: ${response.body}");
  //     developer.log(response.body, name: "GamingZoneRaw");

  //     dynamic decoded;
  //     try {
  //       decoded = json.decode(response.body);
  //     } catch (e) {
  //       print("Failed to decode JSON: $e");
  //       developer.log("Failed to decode JSON: $e", name: "GamingZone");
  //       productList.clear();
  //       return;
  //     }

  //     // 🔹 Debug decoded response
  //     print("Gaming Zone Response: $decoded");
  //     developer.log(decoded.toString(), name: "GamingZone");
  //     developer.log(
  //         "Products count: ${decoded['products']?.length ?? 0}",
  //         name: "GamingZone"
  //     );
  //     // 🔹 Parse products safely
  //     List<dynamic> products = [];

  //     if (decoded is Map<String, dynamic> && decoded['products'] != null && decoded['products'] is List) {
  //       products = decoded['products'];
  //     } else if (decoded is List) {
  //       products = decoded;
  //     } else {
  //       productList.clear(); // no products found
  //       return;
  //     }

  //     // 🔹 Flatten products: if each item has a nested 'product' field, extract it
  //     final flattened = <dynamic>[];
  //     for (final item in products) {
  //       if (item is Map<String, dynamic>) {
  //         // Check if product is nested inside a 'product' field
  //         if (item.containsKey('product') && item['product'] is Map<String, dynamic>) {
  //           flattened.add(item['product']);
  //         } else {
  //           // Product is already at root level
  //           flattened.add(item);
  //         }
  //       } else {
  //         // Skip non-map items
  //         developer.log("Skipping non-map product: $item", name: "GamingZone");
  //       }
  //     }

  //     productList.value = flattened;

  //   } catch (e) {
  //     Get.snackbar("Error", e.toString());
  //   } finally {
  //     isLoading(false);
  //   }
  // }
}
