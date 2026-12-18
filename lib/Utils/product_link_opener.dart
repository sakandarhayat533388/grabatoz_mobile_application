import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import '../Configs/config.dart';
import '../Views/Product Folder/newProductDetails.dart';
import 'image_helper.dart';

/// Opens a GrabAtoZ website product link inside the app.
///
/// If [url] is a product link (https://www.grabatoz.ae/product/<slug>),
/// the product is fetched by slug and its detail screen is opened, and
/// this returns true. For any other link — or if the product cannot be
/// loaded — it returns false so the caller can open the link externally
/// (website) as before.
Future<bool> openProductLinkInApp(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final host = uri.host.toLowerCase();
  if (host != 'grabatoz.ae' && !host.endsWith('.grabatoz.ae')) return false;
  var segments = uri.pathSegments;
  // Website locale prefixes: /ae-en/product/<slug>, /ae-ar/product/<slug>.
  if (segments.length >= 3 &&
      (segments.first == 'ae-en' || segments.first == 'ae-ar')) {
    segments = segments.sublist(1);
  }
  if (segments.length < 2 || segments.first != 'product') return false;
  final slug = Uri.decodeComponent(segments[1]).trim();
  if (slug.isEmpty) return false;

  Get.dialog(
    const Center(child: CircularProgressIndicator()),
    barrierDismissible: false,
  );
  try {
    final response = await http
        .get(Uri.parse(
            '${Configss.baseUrl}/api/products/slug/${Uri.encodeComponent(slug)}'))
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return false;
    final decoded = json.decode(response.body);
    final product =
        decoded is Map && decoded['data'] is Map ? decoded['data'] : decoded;
    if (product is! Map) return false;
    final data = Map<String, dynamic>.from(product);
    if ((data['_id']?.toString() ?? '').isEmpty) return false;

    String nameOf(dynamic value) =>
        value is Map ? (value['name']?.toString() ?? '') : '';
    String idOf(dynamic value) =>
        value is Map ? (value['_id']?.toString() ?? '') : '';
    String detailsPrice(dynamic value) {
      final price = double.tryParse(value?.toString() ?? '');
      return price == null ? '0' : price.toStringAsFixed(2);
    }

    List<dynamic> listOf(dynamic value) =>
        value is List ? List<dynamic>.from(value) : [];

    var subcategoryName = nameOf(data['subcategory']);
    if (subcategoryName.isEmpty) subcategoryName = nameOf(data['category']);

    if (Get.isDialogOpen ?? false) Get.back();
    await Get.to(
      () => NewProductDetails(
        specs: listOf(data['specifications']),
        reviews: listOf(data['reviews']),
        images: ImageHelper.extractProductImages(data),
        productId: data['_id']?.toString() ?? '',
        name: data['name']?.toString() ?? 'Product Name Not Available',
        brandName: nameOf(data['brand']),
        categoryName: nameOf(data['parentCategory']),
        categoryId: idOf(data['parentCategory']),
        sku: data['sku']?.toString() ?? '',
        offerPrice: detailsPrice(data['offerPrice']),
        price: detailsPrice(data['price']),
        stockStatus: data['stockStatus']?.toString() ?? 'Unknown',
        stockCount: (data['stock'] ??
                data['countInStock'] ??
                data['stockCount'] ??
                data['quantity'] ??
                '')
            .toString(),
        description: data['description']?.toString() ?? '',
        shortdesc: data['shortDescription']?.toString() ?? '',
        subcategoryName: subcategoryName,
        colorVariations: listOf(data['colorVariations']),
        variations: listOf(data['variations']),
        availableModels: listOf(data['availableModels']),
      ),
      preventDuplicates: false,
    );
    return true;
  } catch (_) {
    return false;
  } finally {
    if (Get.isDialogOpen ?? false) Get.back();
  }
}
