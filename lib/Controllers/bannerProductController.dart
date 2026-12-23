import 'package:get/get.dart';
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
      _filtered = query.isEmpty
          ? List<dynamic>.from(catalogue)
          : catalogue.where((p) => _matches(p, query)).toList();
      totalCount.value = _filtered.length;
      _shown = _filtered.length < pageLimit ? _filtered.length : pageLimit;
      bannerProductList.value = _filtered.sublist(0, _shown);
      hasMore.value = _shown < _filtered.length;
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

    final productName = p['name']?.toString().toLowerCase() ?? '';
    if (productName.contains(search)) return true;
    return hit(p['brand']) ||
        hit(p['parentCategory']) ||
        hit(p['category']) ||
        hit(p['subCategory']) ||
        hit(p['subCategory2']) ||
        hit(p['subCategory3']) ||
        hit(p['subCategory4']);
  }
}
