import 'dart:convert';
import 'package:get/get.dart';
import 'package:graba2z/Configs/config.dart';
import 'package:graba2z/Utils/appextensions.dart';
import 'package:graba2z/Utils/image_helper.dart';
import '../Utils/packages.dart';
import 'package:http/http.dart' as http;

import '../Views/Home/Screens/Shop Screen/Shop.dart';
import '../Views/Home/Screens/banner redirect/bannerredirect.dart';
import '../Views/Home/Screens/Deals Screen/dealsview.dart';
import 'package:graba2z/Utils/product_link_opener.dart';
import 'package:url_launcher/url_launcher.dart';

class ImageCarouselSlider extends StatefulWidget {
  const ImageCarouselSlider({super.key});

  @override
  ImageCarouselSliderState createState() => ImageCarouselSliderState();
}

class ImageCarouselSliderState extends State<ImageCarouselSlider> {
  int _currentIndex = 0;
  final CarouselSliderController _carouselController =
      CarouselSliderController();

  // double getResponsivecaresoulHeight(BuildContext context) {
  //   final screenWidth = MediaQuery.of(context).size.width;

  //   if (screenWidth <= 400) {
  //     return MediaQuery.of(context).size.height * 0.15; // small phones
  //   } else if (screenWidth <= 600) {
  //     return MediaQuery.of(context).size.height * 0.12; // regular phones
  //   } else if (screenWidth <= 900) {
  //     return MediaQuery.of(context).size.height * 0.9; // small tablets
  //   } else {
  //     return MediaQuery.of(context).size.height *
  //         0.20; // tablets/iPads ✅ tested
  //   }
  // }

  List bannerList = [];

  Future<List<Map<String, dynamic>>> fetchBanners() async {
    String url = Configss.getBanners;
    List<Map<String, dynamic>> banners = [];

    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        // Filter and map banners
        banners = (data as List)
            .where((item) =>
                item['deviceType'] == 'mobile' &&
                item['position'] == 'hero' &&
                item['isActive'] == true)
            .map<Map<String, dynamic>>((item) => {
                  "image": item['image'] ?? "",
                  "redirect_url": resolveHeroLink(item),
                })
            .toList();
      } else {
        print("Failed to fetch banners. Status code: ${response.statusCode}");
        throw Exception('Failed to load banners');
      }
    } catch (error) {
      print("Error fetching banners: $error");
    }

    return banners;
  }

  // Backend guide resolver: link vs buttonLink, /shop is default.
  static String resolveHeroLink(Map item) {
    final link = (item['link'] ?? '').toString().trim();
    final buttonLink = (item['buttonLink'] ?? '').toString().trim();
    bool isDefaultShop(String v) => v == '/shop';
    if (link.isNotEmpty && buttonLink.isNotEmpty) {
      if (link != buttonLink && !isDefaultShop(buttonLink)) return buttonLink;
      if (isDefaultShop(link) && !isDefaultShop(buttonLink)) return buttonLink;
      if (isDefaultShop(buttonLink) && !isDefaultShop(link)) return link;
      return link;
    }
    if (link.isNotEmpty) return link;
    if (buttonLink.isNotEmpty) return buttonLink;
    // Admin ne koi link nahi lagaya: banner clickable nahi.
    return '';
  }

  String extractLastWord(String link) {
    // Remove query parameters (? ke baad sab)
    final cleanLink = link.split('?').first;

    // If brand link
    if (link.contains("?brand=")) {
      return link.split("?brand=").last;
    }

    // If search query
    if (link.contains("?search=")) {
      return link.split("?search=").last;
    }

    // If category link
    if (cleanLink.contains("/product-category/")) {
      final parts = cleanLink.split("/product-category/");
      if (parts.length > 1) {
        final subParts = parts[1].split("/");
        return subParts.isNotEmpty ? subParts.last : "";
      }
    }

    return "";
  }


  Future<void> loadBanners() async {
    bannerList = await fetchBanners(); // fetch list of maps
    if (!mounted) return;
    setState(() {}); // update UI
  }

  @override
  void initState() {
    // TODO: implement initState
    super.initState();
    loadBanners();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        CarouselSlider(
          items: bannerList.map((banner) {
            final imageUrl = banner['image'] ?? "";

            return GestureDetector(
              onTap: () async {
                final link = (banner['redirect_url'] ?? "").toString().trim();
                // No link set by admin (or admin-panel link): banner does
                // nothing, never send the customer to the admin side.
                if (link.isEmpty || link == '/' || link.contains('/admin')) {
                  return;
                }
                debugPrint("Banner link: $link");
                if (await openProductLinkInApp(link)) return;
                if (!mounted) return;
                final uri = Uri.tryParse(link);
                final categoryParam = uri?.queryParameters['category'];
                if (categoryParam != null && categoryParam.isNotEmpty) {
                  Get.to(() => bannerProduct(
                        brandname: categoryParam,
                        displayTitle: categoryParam,
                      ));
                  return;
                }
                final brand = uri?.queryParameters['brand'];
                if (brand != null && brand.isNotEmpty) {
                  Get.to(() => bannerProduct(
                        brandname: brand,
                        displayTitle: brand,
                      ));
                  return;
                }
                if (link.contains("offers/") || link.contains("/offers/")) {
                  final offerSlug = link
                      .split("/offers/")
                      .last
                      .split("?")
                      .first
                      .replaceAll("/", "");
                  Navigator.push(context, MaterialPageRoute(builder: (context) {
                    return offerDeals(
                      slug: offerSlug,
                      displayTitle: offerSlug
                          .replaceAll("-", " ")
                          .split(' ')
                          .map((word) => word.isNotEmpty
                              ? '${word[0].toUpperCase()}${word.substring(1)}'
                              : '')
                          .join(' '),
                    );
                  }));
                  return;
                }
                final searchTerm = uri?.queryParameters['search'];
                if (searchTerm != null && searchTerm.isNotEmpty) {
                  Get.to(() => bannerProduct(
                        brandname: searchTerm,
                        displayTitle: searchTerm,
                      ));
                  return;
                }
                if (link.contains("/product-category/")) {
                  final subParts = link
                      .split('?')
                      .first
                      .split("/product-category/")
                      .last
                      .split("/")
                      .where((e) => e.isNotEmpty)
                      .toList();
                  if (subParts.isNotEmpty) {
                    Get.to(() => bannerProduct(
                          brandname: subParts.last,
                          displayTitle: subParts.last,
                        ));
                    return;
                  }
                }
                if (uri != null &&
                    (uri.path == '/shop' || uri.path.endsWith('/shop'))) {
                  Get.to(() => Shop(
                        id: '2',
                        parentType: '',
                        displayTitle: 'shop_all_products'.tr,
                      ));
                  return;
                }
                if (uri != null &&
                    (uri.scheme == 'http' || uri.scheme == 'https')) {
                  launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              },
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: CachedNetworkImage(
                  width: double.infinity,
                  imageUrl: ImageHelper.getUrl(imageUrl),
                  fit: BoxFit.cover,
                  placeholder: (context, url) => Shimmer.fromColors(
                    baseColor: Colors.grey.shade300,
                    highlightColor: Colors.grey.shade100,
                    child: Container(color: Colors.grey),
                  ),
                  errorWidget: (context, url, error) => Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('home_no_image'.tr,
                          style: const TextStyle(color: Colors.red)),
                      SizedBox(height: 10),
                      Icon(Icons.error, color: Colors.red),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
          carouselController: _carouselController,
          options: CarouselOptions(
            height: 160,
            viewportFraction: 1.0,
            enlargeCenterPage: true,
            autoPlay: true,
            autoPlayInterval: const Duration(seconds: 6),
            onPageChanged: (index, reason) {
              if (!mounted) return;
              setState(() {
                _currentIndex = index;
              });
            },
          ),
        ),

        10.0.heightbox,
        bannerList.isNotEmpty
            ? AnimatedSmoothIndicator(
                activeIndex: _currentIndex,
                count: bannerList.length,
                effect: WormEffect(
                  dotHeight: 8,
                  dotWidth: 8,
                  activeDotColor: kPrimaryColor,
                  dotColor: kdefgreyColor,
                ),
              )
            : const SizedBox(), // empty placeholder when no banners
      ],
    );
  }
}
