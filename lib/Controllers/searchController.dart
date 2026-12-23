import 'dart:convert';
import 'dart:developer';
import 'package:graba2z/Configs/config.dart';
import 'package:http/http.dart' as http;
import 'package:get/get.dart';

class SearchScController extends GetxController {
  final searchQuery = ''.obs;
  final dmy = ''.obs;
  final itemCountsd = 8.obs;
  // String get searchQuery => _searchQuery;
  final List<String> _stockStatus = ["All", "In Stock", "Out of Stock"];
  List<String> get stockStatus => _stockStatus;
  // Store categories and brands locally
  // List<String> _categories = [];
  // List<String> get categories => _categories;

  final searhProducts = [].obs;

  /// Server-reported total for the current query (pagination block),
  /// so the count label shows e.g. 2739 while only a page is loaded.
  final totalProducts = 0.obs;

  /// Guards against a slow previous request overwriting the count of
  /// the current search/filter.
  int _fetchGeneration = 0;
  List<String> _brands = [];
  List<String> get brands => _brands;

  Future<void> _fetchAllPages(
      Map<String, String> baseParams, int generation) async {
    final params = Map<String, String>.from(baseParams);
    // shop-query treats category=<parentId> as no match; parentCategory
    // alone is the working filter.
    if (params.containsKey('parentCategory')) params.remove('category');
    params['limit'] = '120';
    try {
      Future<Map<String, dynamic>?> fetchPage(int page) async {
        final uri = Uri.parse(Configss.shopQueryProducts).replace(
            queryParameters: {...params, 'page': page.toString()});
        final res = await http.get(uri).timeout(const Duration(seconds: 60));
        if (res.statusCode != 200) return null;
        final decoded = jsonDecode(res.body);
        return decoded is Map<String, dynamic> ? decoded : null;
      }

      final first = await fetchPage(1);
      if (generation != _fetchGeneration) return;
      if (first == null) {
        isrequesting.value = 0;
        isFetchingMore = false;
        return;
      }
      final total = (first['totalCount'] as num?)?.toInt() ?? 0;
      totalProducts.value = total;
      final all = <dynamic>[...(first['products'] as List? ?? [])];
      final pages = (total / 120).ceil();
      for (var start = 2; start <= pages; start += 24) {
        final batch = await Future.wait([
          for (var pg = start; pg < start + 24 && pg <= pages; pg++)
            fetchPage(pg),
        ]);
        if (generation != _fetchGeneration) return;
        for (final result in batch) {
          if (result != null && result['products'] is List) {
            all.addAll(result['products'] as List);
          }
        }
      }
      fetchedIds.clear();
      searhProducts.assignAll(all);
      isMoreDataAvailableForShop.value = false;
    } catch (e) {
      log('fetchAllPages error: $e');
    } finally {
      if (generation == _fetchGeneration) {
        isrequesting.value = 0;
        isFetchingMore = false;
      }
    }
  }

  void setSearchQuery(String query) {
    searchQuery.value = query;
    update();
  }

  void clearSearchQuery() {
    searchQuery.value = '';
    hasFilterApplied.value = false;
    update();
  }

  RxBool hasFilterApplied = false.obs;

  bool isFetchingMore = false;
  final isrequesting = 0.obs;
  final isMoreDataAvailableForShop = true.obs;
  final limit = 13.obs;
  final fetchedIds = <String>{}.obs;
  // ========================= Fetch All ADS by Search with Filters ==============================
  fetchAdsbysearchWithFilters(
      String sortby,
      String brandName,
      String brandId,
      String firstName,
      String firstValue,
      String secondName,
      String secondValue,
      double minPrice,
      double maxPrice,
      ) async {
    // New search/filter: drop the previous query's total so the count
    // label never shows a stale number while this request loads.
    final generation = ++_fetchGeneration;
    // Keep the previous total until the new response arrives (the
    // generation guard stops stale overwrites); resetting made the
    // count fall back to the loaded page size on first open.
    // ✅ Debugging print statements
    isrequesting.value = 1;
    isFetchingMore = true;
    if (searhProducts.isNotEmpty) {
      isrequesting.value = 2;
    } else {
      isrequesting.value = 1;
    }
    var apiUrl = Configss.searchAll;

    // Build query params safely
    final Map<String, String> params = {};
    if (sortby.isNotEmpty) params['sortBy'] = sortby;
    if (brandName.isNotEmpty && brandId.isNotEmpty) {
      if (brandName == 'parentCategory' || brandName == 'category') {
        params['category'] = brandId;
        params['parentCategory'] = brandId;
      } else {
        params[brandName] = brandId;
      }
    }
    // Server filters subcategories via category=<subId>;
    // subcategory= is ignored / returns nothing.
    String paramName(String n) => n == 'subcategory' ? 'category' : n;
    if (firstName.isNotEmpty && firstValue.isNotEmpty) {
      params[paramName(firstName)] = firstValue;
    }
    if (secondName.isNotEmpty && secondValue.isNotEmpty) {
      params[paramName(secondName)] = secondValue;
    }
    if (minPrice > 0) params['minPrice'] = minPrice.toStringAsFixed(0);
    if (maxPrice > 0) params['maxPrice'] = maxPrice.toStringAsFixed(0);
    // All Products (limit >= 5000): load EVERY product in one go.
    // A single huge request times out on the server, so fetch
    // shop-query pages (120 each) in parallel batches and merge —
    // the user sees one load with the complete list, no pagination.
    if (limit.value >= 5000) {
      await _fetchAllPages(params, generation);
      return;
    }
    params['limit'] = limit.value.toString();
    final uri = Uri.parse(apiUrl).replace(queryParameters: params);
    log("the url of search is data $uri");

    print("$uri");

    var response = await http.get(uri);

    // ✅ Check API response
    isrequesting.value = 0;


    // print("🔍 API Response Body: ${response.body}");
    if (generation != _fetchGeneration) {
      isrequesting.value = 0;
      return; // stale response from a previous search/filter
    }
    if (response.statusCode == 200) {
      // print("the url of search is : ${uri}");
      final jsonResponse = jsonDecode(response.body);
      // final data = jsonResponse;
      final data = jsonResponse['data'];
      final pagination = jsonResponse['pagination'];
      if (generation == _fetchGeneration) {
        if (pagination is Map && pagination['totalProducts'] is num) {
          totalProducts.value = (pagination['totalProducts'] as num).toInt();
        } else if (searhProducts.isEmpty) {
          totalProducts.value = 0;
        }
      }
      // var body = jsonDecode(response.body);
      // searhProducts.value = body;

      if (data is List && data.isNotEmpty) {
        // filter already-added products
        final newProducts = data.where((product) {
          final id = product['_id']; // or whatever unique ID key is
          if (fetchedIds.contains(id)) return false;
          fetchedIds.add(id);
          return true;
        }).toList();

        if (newProducts.isNotEmpty) {
          searhProducts.addAll(newProducts);

          // Only increment limit when doing paged requests (avoid bumping on full-fetch)
          if (limit.value < 1000) {
            limit.value += 13;
          }
          log('the url is and lmit ${limit.value}');
          log('the url is and lenght ${searhProducts.length}');
          print('the url is and lmit ${limit.value}');
          print('the url is and lenght ${searhProducts.length}');
        }

        // If server returned less than requested limit, no more data
        if (data.length < (int.tryParse(params['limit'] ?? '13') ?? 13)) {
          isMoreDataAvailableForShop.value = false;
        }
      } else {
        isMoreDataAvailableForShop.value = false;
      }
    } else {
      print(response.reasonPhrase);
      isMoreDataAvailableForShop.value = false;
      log('failed to load products ${response.reasonPhrase}');
      // throw Exception('Failed to load products.');
    }
  }

  List<String> _priceRanges = []; // Store dynamic price ranges here
  List<String> get priceRanges => _priceRanges;
}