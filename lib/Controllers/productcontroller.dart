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
        // Keep the previous total until the new one arrives: the body
        // shows a spinner while loading, and the generation guard
        // stops a stale response overwriting it. Resetting here made
        // the count fall back to the loaded page size (60).
      }

      final uri = _buildProductsUri(
        id: id,
        parentType: parentType,
        makeIds: makeIds,
        brandIds: brandIds,
        modelIds: modelIds,
        seriesIds: seriesIds,
        manufacturerIds: manufacturerIds,
        soldByIds: soldByIds,
        sortBy: sortBy,
        page: page,
        limit: limit,
      );

      developer.log("Fetching products: $uri", name: "FetchProducts");
      if (!append) {
        final cached = _cache[uri.toString()];
        if (cached != null &&
            DateTime.now().difference(cached.$1) < _cacheTtl) {
          productList.value = List<dynamic>.from(cached.$2);
          totalCount.value = cached.$3;
          if (cached.$3 == 0) {
            _fetchTotalCount(
                id: id, parentType: parentType, generation: generation);
          }
          hasMore.value = cached.$2.length >= limit;
          return;
        }
      }
      var response = await http.get(uri);
      List<dynamic>? productData;

      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        productData = _extractProductList(decoded);
        if (generation == _fetchGeneration) {
          if (decoded is Map && decoded['totalCount'] is num) {
            totalCount.value = (decoded['totalCount'] as num).toInt();
          } else if (!append) {
            _fetchTotalCount(
                id: id, parentType: parentType, generation: generation);
          }
        }
      }

      // Deep subcategory (level 2+): the server has no filter for it
      // and category=<deepId> returns 0. Fetch the parent category's
      // pages and keep products whose any subcategory field matches.
      if (!append &&
          (productData == null || productData.isEmpty) &&
          id != null &&
          id.trim().isNotEmpty &&
          (parentType ?? '').toLowerCase().trim() == 'subcategory' &&
          fallbackParentId != null &&
          fallbackParentId.trim().isNotEmpty &&
          fallbackParentId.trim() != id.trim()) {
        final matched = <dynamic>[];
        for (var pageNo = 1; pageNo <= 12; pageNo++) {
          final uri = Uri.parse(Configss.shopQueryProducts).replace(
              queryParameters: {
                'parentCategory': fallbackParentId.trim(),
                'page': pageNo.toString(),
                'limit': '120',
              });
          final res = await http.get(uri);
          if (res.statusCode != 200) break;
          final decoded = json.decode(res.body);
          final items = _extractProductList(decoded) ?? [];
          if (items.isEmpty) break;
          for (final item in items) {
            if (item is Map &&
                [
                  item['category'],
                  item['subCategory'],
                  item['subCategory2'],
                  item['subCategory3'],
                  item['subCategory4'],
                ].any((v) => v?.toString() == id.trim())) {
              matched.add(item);
            }
          }
          if (items.length < 120) break;
        }
        if (matched.isNotEmpty) {
          productData = matched;
          if (generation == _fetchGeneration) {
            totalCount.value = matched.length;
          }
        }
      }

      if (generation != _fetchGeneration) return; // stale response
      if (productData != null) {
        final filtered = <dynamic>[];
        for (final item in productData) {
          if (item is Map<String, dynamic>) {
            filtered.add(item);
          } else if (item is Map) {
            filtered.add(Map<String, dynamic>.from(item));
          } else {
            developer.log("Skipping non-map item: $item",
                name: "FetchProducts");
          }
        }
        if (append) {
          productList.addAll(filtered);
        } else {
          productList.value = filtered;
          _cache[uri.toString()] = (
            DateTime.now(),
            List<dynamic>.from(filtered),
            totalCount.value,
          );
        }
        hasMore.value = filtered.length >= limit;
      } else if (!append) {
        productList.clear();
        hasMore.value = false;
      }
    } catch (e) {
      if (!append) Get.snackbar("Error", e.toString());
    } finally {
      isLoading(false);
      isLoadingMore(false);
    }
  }

  /// The plain products endpoint returns no total; ask shop-query for
  /// just the count (limit=1) in the background.
  Future<void> _fetchTotalCount({
    required String? id,
    required String? parentType,
    required int generation,
  }) async {
    try {
      final params = <String, String>{'limit': '1'};
      final productParam = _productFilterParam(parentType);
      if (productParam != null && id != null && id.trim().isNotEmpty) {
        params[productParam] = id.trim();
      }
      final uri = Uri.parse(Configss.shopQueryProducts)
          .replace(queryParameters: params);
      final res = await http.get(uri);
      if (res.statusCode == 200) {
        final decoded = json.decode(res.body);
        if (generation == _fetchGeneration &&
            decoded is Map &&
            decoded['totalCount'] is num) {
          totalCount.value = (decoded['totalCount'] as num).toInt();
          // Remember it in the cache so reopening shows it instantly.
          for (final key in _cache.keys.toList()) {
            final entry = _cache[key]!;
            if (entry.$3 == 0) {
              _cache[key] = (entry.$1, entry.$2, totalCount.value);
            }
          }
        }
      }
    } catch (_) {}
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
