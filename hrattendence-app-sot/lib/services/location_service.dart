/// Location Service — fetches the device's current GPS coordinates for
/// geofenced check-in/check-out. Equivalent of the JS `getUserLocation()`
/// helper, but using the `geolocator` plugin since browser geolocation
/// APIs aren't available in Flutter.
///
/// IMPORTANT: add `geolocator: ^13.0.1` (or latest) to pubspec.yaml and
/// run `flutter pub get`. Also add location permission entries:
///
/// Android (android/app/src/main/AndroidManifest.xml), inside <manifest>:
///   <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
///   <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
///
/// iOS (ios/Runner/Info.plist), inside <dict>:
///   <key>NSLocationWhenInUseUsageDescription</key>
///   <string>We need your location to verify you're at the office for check-in.</string>
library;

import 'package:geolocator/geolocator.dart';

class UserLocation {
  final double latitude;
  final double longitude;
  const UserLocation({required this.latitude, required this.longitude});
}

class LocationException implements Exception {
  final String message;
  LocationException(this.message);
  @override
  String toString() => message;
}

class LocationService {
  /// Fetches the current GPS position, requesting permission if needed.
  /// Throws [LocationException] with a user-friendly message on failure —
  /// mirrors the reject() messages from the JS getUserLocation() example.
  static Future<UserLocation> getUserLocation() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw LocationException(
          'Location is turned off. Please enable GPS/location services.');
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        throw LocationException('Location access denied. Please enable location.');
      }
    }

    if (permission == LocationPermission.deniedForever) {
      throw LocationException(
          'Location permanently denied. Please enable it from app settings.');
    }

    try {
      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      // final position = await Geolocator.getCurrentPosition(
      //   locationSettings: const LocationSettings(
      //     accuracy: LocationAccuracy.high,
      //     timeLimit: Duration(seconds: 10),
      //   ),
      // );
      return UserLocation(
        latitude: position.latitude,
        longitude: position.longitude,
      );
    } catch (_) {
      throw LocationException('Could not fetch your location. Please try again.');
    }
  }
}
