import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:graba2z/Controllers/country_controller.dart';
import 'package:graba2z/Controllers/language_controller.dart';

/// Website-parity country detection (backend handoff 2026-12-25):
/// ask once, remember the answer, manual choice always wins.
class LocationCountryService {
  static const String _choiceKey = 'location_country_choice';
  bool _started = false;
  bool _manualOverride = false;

  /// Manual tap on a country card cancels any pending detection.
  void manualChoiceMade() => _manualOverride = true;

  /// Call on the first user gesture on the country chooser.
  Future<void> detectOnce() async {
    if (_started) return;
    _started = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_choiceKey) != null) return; // never ask again

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        await prefs.setString(_choiceKey, 'denied');
        return;
      }

      Position? position;
      try {
        position = await Geolocator.getLastKnownPosition();
        final age = position == null
            ? null
            : DateTime.now().difference(position.timestamp);
        if (position == null || age!.inHours >= 24) {
          position = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.low,
              timeLimit: Duration(seconds: 10),
            ),
          );
        }
      } catch (_) {
        return; // timeout/failure: save nothing, UAE default stays
      }
      if (_manualOverride) return;

      final code = await _reverseGeocode(
          position.latitude, position.longitude);
      if (code == null || _manualOverride) return;

      await prefs.setString(_choiceKey, code);
      final countryCtrl = Get.find<CountryController>();
      if (countryCtrl.countries.isEmpty) {
        await countryCtrl.fetchCountries();
      }
      final match = countryCtrl.countries
          .where((c) => c.code.toUpperCase() == code)
          .toList();
      if (match.isEmpty) return; // unsupported: chooser stays, UAE default
      if (_manualOverride) return;
      await countryCtrl.selectCountry(match.first);
      // Default language English unless user already picked one.
      if (prefs.getString('app_language') == null &&
          Get.isRegistered<LanguageController>()) {
        await Get.find<LanguageController>()
            .setLanguage(LanguageController.englishCode);
      }
    } catch (_) {
      // Any failure: manual chooser / UAE default, never block UI.
    }
  }

  Future<String?> _reverseGeocode(double lat, double lon) async {
    try {
      final res = await http
          .get(Uri.parse(
              'https://www.grabatoz.ae/api/geo?lat=$lat&lon=$lon'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final decoded = json.decode(res.body);
      final code = decoded is Map ? decoded['countryCode'] : null;
      if (code is String && code.trim().isNotEmpty) {
        return code.trim().toUpperCase();
      }
    } catch (_) {}
    return null;
  }
}
