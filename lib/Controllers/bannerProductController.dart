import 'dart:convert';

import 'package:get/get.dart';
import 'package:graba2z/Configs/config.dart';
import 'package:http/http.dart' as http;
import 'package:graba2z/Controllers/productcontroller.dart';

/// Banner/brand/category products page.
///
/// Products load once into the shared 5-minute catalogue cache
/// (ShopController); this page filters that cache locally by brand,
/// category or subcategory name/slug/id, so opening a brand page is
/// instant instead of a fresh server round-trip every time.
class bannerProductController extends GetxController {
  var bannerProductList = <dynamic>[].obs;
  var isLoading = false.obs;
  var isLoadingMore = false.obs;
  var hasMore = false.obs;
  var totalCount = 0.obs;

  static const int pageLimit = 60;

  int _generation = 0;
  List<dynamic> _filtered = const [];
  int _shown = 0;

  Future<void> fetchProductsByName({String? name}) async {
    final generation = ++_generation;
    try {
      isLoading(true);
      final catalogue = await ShopController.catalogue();
      if (generation != _generation) return;
      final query = (name ?? '').trim().toLowerCase();
      // Catalogue category fields are raw IDs, so a banner slug like
      // 'accessories' must first resolve to its category/brand ID.
      final resolvedId = query.isEmpty ? null : await _resolveId(query);
      if (generation != _generation) return;
      if (query.isEmpty) {
        // No target (e.g. unrecognised banner link): show nothing,
        // never the whole catalogue under a blank title.
        _filtered = const [];
      } else {
        final byId = resolvedId == null
            ? const <dynamic>[]
            : catalogue.where((p) => _matchesId(p, resolvedId)).toList();
        // Exact category/brand ID match stands alone so the count is
        // exact; name matching is only the fallback for subcategory
        // slugs whose IDs are not in the fast directory.
        _filtered = byId.isNotEmpty
            ? byId
            : catalogue.where((p) => _matches(p, query)).toList();
      }
      // Out of stock always last, like Shop.
      int stockRank(dynamic e) {
        final st = e is Map
            ? (e['stockStatus'] ?? '').toString().toLowerCase()
            : '';
        if (st == 'out of stock') return 2;
        if (st == 'preorder' || st == 'pre order') return 1;
        return 0;
      }

      _filtered = [
        ..._filtered.where((e) => stockRank(e) == 0),
        ..._filtered.where((e) => stockRank(e) == 1),
        ..._filtered.where((e) => stockRank(e) == 2),
      ];
      totalCount.value = _filtered.length;
      // Whole list at once; page reveals 60 at a time locally so
      // Load More never refreshes and count shows the real total.
      _shown = _filtered.length;
      bannerProductList.value = List<dynamic>.from(_filtered);
      hasMore.value = false;
    } catch (e) {
      if (generation == _generation) Get.snackbar("Error", e.toString());
    } finally {
      if (generation == _generation) isLoading(false);
    }
  }

  Future<void> loadMore() async {
    if (isLoading.value || isLoadingMore.value || !hasMore.value) return;
    final next = (_shown + pageLimit) > _filtered.length
        ? _filtered.length
        : _shown + pageLimit;
    bannerProductList.addAll(_filtered.sublist(_shown, next));
    _shown = next;
    hasMore.value = _shown < _filtered.length;
  }

  static List<dynamic>? _directoryCache;

  Future<String?> _resolveId(String query) async {
    try {
      if (_directoryCache == null) {
        final results = await Future.wait([
          http.get(Uri.parse('${Configss.baseUrl}/api/brands')),
          http.get(Uri.parse('${Configss.baseUrl}/api/categories')),
        ]);
        final all = <dynamic>[];
        for (final res in results) {
          if (res.statusCode == 200) {
            final decoded = json.decode(res.body);
            if (decoded is List) all.addAll(decoded);
          }
        }
        _directoryCache = all;
      }
      for (final entry in _directoryCache!) {
        if (entry is Map &&
            (entry['slug']?.toString().toLowerCase() == query ||
                entry['name']?.toString().toLowerCase() == query ||
                entry['_id']?.toString().toLowerCase() == query)) {
          return entry['_id']?.toString();
        }
      }
    } catch (_) {}
    return null;
  }

  bool _matchesId(dynamic p, String id) {
    if (p is! Map) return false;
    String fieldId(dynamic v) =>
        v is Map ? (v['_id']?.toString() ?? '') : (v?.toString() ?? '');
    return [
      p['brand'],
      p['parentCategory'],
      p['category'],
      p['subCategory'],
      p['subCategory2'],
      p['subCategory3'],
      p['subCategory4'],
    ].any((v) => fieldId(v) == id);
  }

  bool _matches(dynamic p, String search) {
    if (p is! Map) return false;
    final slugSearch = search.replaceAll(' ', '-');
    bool hit(dynamic node) {
      if (node is Map) {
        final name = node['name']?.toString().toLowerCase() ?? '';
        final slug = node['slug']?.toString().toLowerCase() ?? '';
        final id = node['_id']?.toString().toLowerCase() ?? '';
        return name == search ||
            slug == slugSearch ||
            id == search ||
            name.contains(search) ||
            slug.contains(slugSearch);
      }
      return node?.toString().toLowerCase() == search;
    }

    // Hero banner slugs are subcategories (usb-hub, phone-holders…)
    // whose IDs aren't in the fast directory; match the words
    // against the product name instead.
    final productName = (p['name']?.toString().toLowerCase() ?? '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
    final words = search
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .split(' ')
        .where((w) => w.length > 2)
        // chargers -> charger, switches -> switch,
        // accessories -> accessory
        .map((w) {
          if (w.length > 4 && w.endsWith('ies')) {
            return '${w.substring(0, w.length - 3)}y';
          }
          if (w.length > 4 &&
              (w.endsWith('ches') ||
                  w.endsWith('shes') ||
                  w.endsWith('sses') ||
                  w.endsWith('xes'))) {
            return w.substring(0, w.length - 2);
          }
          if (w.length > 3 && w.endsWith('s')) {
            return w.substring(0, w.length - 1);
          }
          return w;
        })
        .toList();
    if (words.isNotEmpty && words.every((w) => productName.contains(w))) {
      return true;
    }
    return hit(p['brand']) ||
        hit(p['parentCategory']) ||
        hit(p['category']) ||
        hit(p['subCategory']) ||
        hit(p['subCategory2']) ||
        hit(p['subCategory3']) ||
        hit(p['subCategory4']);
  }
}
