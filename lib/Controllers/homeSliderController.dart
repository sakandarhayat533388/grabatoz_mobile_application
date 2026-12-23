import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import '../Api/Models/category_slider_item.dart';
import '../Api/Models/categorymodel.dart';
import '../Configs/config.dart';

class HomeSliderController extends GetxController {
  final isCateloading = false.obs;
  final sliderItems = <CategorySliderItem>[].obs;
  final category = <categoriesModel>[].obs;
  final filterCategory = <categoriesModel>[].obs;
  final selectedCategoryId = ''.obs;
  final firstCategoryName = ''.obs;
  final secondCategoryName = ''.obs;
  final firstId = ''.obs;
  final secondId = ''.obs;

  List<CategorySliderItem> _customItems = [];
  List<CategorySliderItem> _categoryItems = [];
  int _pendingFetches = 0;

  /// Parallel Fetching: dono endpoints AZAD tor par call hotey hain:
  /// 1. GET /api/custom-slider-items/active
  /// 2. GET /api/categories/slider
  ///
  /// Jis endpoint ka jawab pehle aye, us ka hissa foran merge ho kar show
  /// ho jata hai. Pehle dono ka Future.wait hota tha — section slowest
  /// endpoint ke intezaar mein ruk jati thi, aur ek endpoint hang ho to
  /// poori category row 15 second ke timeout tak nahi aati thi.
  ///
  /// Merge & Order wahi hai: pehle Custom Items (type: 'custom'),
  /// uske baad Categories (type: 'category').
  Future<List<CategorySliderItem>> homeCategorySlider() async {
    _pendingFetches = 2;
    isCateloading.value = true;
    update();

    unawaited(_fetchCustomItems());
    unawaited(_fetchCategoryItems());

    return sliderItems;
  }

  Future<void> _fetchCustomItems() async {
    try {
      final response = await http
          .get(Uri.parse(Configss.newHomeCategory))
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final List<dynamic> customData = jsonDecode(response.body);
        _customItems = customData
            .where((json) =>
                json != null &&
                json is Map<String, dynamic> &&
                json['isActive'] != false &&
                json['isDeleted'] != true &&
                json['status'] != 'inactive')
            .map((json) =>
                CategorySliderItem.fromCustomJson(json as Map<String, dynamic>))
            .toList();
        _rebuildMerged();
      } else {
        if (kDebugMode) {
          print(
              'Failed to fetch custom slider items: ${response.statusCode}');
        }
      }
    } catch (e) {
      if (kDebugMode) {
        print('Error fetching custom slider items: $e');
      }
    } finally {
      _fetchSettled();
    }
  }

  Future<void> _fetchCategoryItems() async {
    try {
      final response = await http
          .get(Uri.parse(Configss.sliderCategories))
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final List<dynamic> categoryData = jsonDecode(response.body);
        _categoryItems = categoryData
            .where((json) =>
                json != null &&
                json is Map<String, dynamic> &&
                json['isActive'] != false &&
                json['isDeleted'] != true &&
                json['status'] != 'inactive' &&
                json['showInSlider'] != false)
            .map((json) => CategorySliderItem.fromCategoryJson(
                json as Map<String, dynamic>))
            .toList();
        _rebuildMerged();
      } else {
        if (kDebugMode) {
          print('Failed to fetch category slider: ${response.statusCode}');
        }
      }
    } catch (e) {
      if (kDebugMode) {
        print('Error fetching category slider: $e');
      }
    } finally {
      _fetchSettled();
    }
  }

  void _fetchSettled() {
    _pendingFetches--;
    if (_pendingFetches <= 0) {
      isCateloading.value = false;
      update();
    }
  }

  /// Merge & Order: Custom items first, then Category items — then the
  /// legacy mapping, rebuilt on every partial arrival.
  void _rebuildMerged() {
    sliderItems.clear();
    sliderItems.addAll(_customItems);
    sliderItems.addAll(_categoryItems);

    // Legacy fallback mapping to maintain compatibility with legacy components
    category.clear();
    filterCategory.clear();
    for (var item in sliderItems) {
      final model = categoriesModel(
        sId: item.id,
        name: item.name,
        slug: item.slug,
        image: item.image,
        link: item.redirectUrl,
      );
      category.add(model);
      filterCategory.add(model);
    }

    if (category.isNotEmpty) {
      selectedCategoryId.value = category.first.sId ?? '';
      if (category.length > 7) {
        firstCategoryName.value = category[5].name ?? '';
        secondCategoryName.value = category[7].name ?? '';
        firstId.value = category[5].sId ?? '';
        secondId.value = category[7].sId ?? '';
      } else if (category.length > 5) {
        firstCategoryName.value = category[5].name ?? '';
        firstId.value = category[5].sId ?? '';
        if (category.length > 6) {
          secondCategoryName.value = category[6].name ?? '';
          secondId.value = category[6].sId ?? '';
        } else {
          secondCategoryName.value = category.last.name ?? '';
          secondId.value = category.last.sId ?? '';
        }
      } else if (category.isNotEmpty) {
        firstCategoryName.value = category.first.name ?? '';
        firstId.value = category.first.sId ?? '';
        secondCategoryName.value = category.first.name ?? '';
        secondId.value = category.first.sId ?? '';
      }
    }

    update();
  }
}
