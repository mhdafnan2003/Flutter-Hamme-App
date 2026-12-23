import 'package:flutter/foundation.dart';

/// Pro "Sender hints" for an anonymous web-vote match: approximate, real facts
/// about the voter's device and area, read by the backend from the vote
/// request. A field the backend couldn't read is null and its row is hidden;
/// nothing here is ever guessed.
@immutable
class SenderHints {
  const SenderHints({required this.available, this.phone, this.location});

  /// False for votes from before hints shipped, or when nothing could be read.
  final bool available;
  final SenderPhoneHints? phone;
  final SenderLocationHints? location;

  factory SenderHints.fromJson(Map<String, dynamic> json) {
    final phone = json['phone'];
    final location = json['location'];
    return SenderHints(
      available: json['available'] == true,
      phone:
          phone is Map<String, dynamic>
              ? SenderPhoneHints.fromJson(phone)
              : null,
      location:
          location is Map<String, dynamic>
              ? SenderLocationHints.fromJson(location)
              : null,
    );
  }
}

@immutable
class SenderPhoneHints {
  const SenderPhoneHints({
    this.phoneType,
    this.osName,
    this.osVersion,
    this.carrier,
    this.sentFrom,
    this.browser,
    this.sentAt,
  });

  final String? phoneType;
  final String? osName;
  final String? osVersion;
  final String? carrier;

  /// `web` for every hint today: hints only exist for web-page votes.
  final String? sentFrom;
  final String? browser;
  final DateTime? sentAt;

  /// "iOS 18.7", or just "iOS" when the version is unknown.
  String? get version {
    final name = osName;
    final number = osVersion;
    if (name == null) return null;
    return number == null ? name : '$name $number';
  }

  factory SenderPhoneHints.fromJson(Map<String, dynamic> json) {
    return SenderPhoneHints(
      phoneType: _text(json['phoneType']),
      osName: _text(json['osName']),
      osVersion: _text(json['osVersion']),
      carrier: _text(json['carrier']),
      sentFrom: _text(json['sentFrom']),
      browser: _text(json['browser']),
      sentAt: DateTime.tryParse(json['sentAt']?.toString() ?? '')?.toLocal(),
    );
  }
}

@immutable
class SenderLocationHints {
  const SenderLocationHints({
    this.city,
    this.regionName,
    this.countryName,
    this.latitude,
    this.longitude,
    this.radiusMeters = 4000,
  });

  final String? city;

  /// State or province, e.g. "Kerala".
  final String? regionName;
  final String? countryName;

  /// Rounded by the backend to about 0.05° (~5 km). Both or neither are set.
  final double? latitude;
  final double? longitude;

  /// Radius of the soft circle drawn around the area; never an exact pin.
  final double radiusMeters;

  bool get hasCoordinates => latitude != null && longitude != null;

  /// "Perambra, Kerala, India", without the parts that are unknown or repeated.
  String? get label {
    final parts = {city, regionName, countryName}.whereType<String>();
    return parts.isEmpty ? null : parts.join(', ');
  }

  factory SenderLocationHints.fromJson(Map<String, dynamic> json) {
    final latitude = _number(json['latitude']);
    final longitude = _number(json['longitude']);
    final hasBoth = latitude != null && longitude != null;
    return SenderLocationHints(
      city: _text(json['city']),
      regionName: _text(json['regionName']),
      countryName: _text(json['countryName']),
      latitude: hasBoth ? latitude : null,
      longitude: hasBoth ? longitude : null,
      radiusMeters: _number(json['radiusMeters']) ?? 4000,
    );
  }
}

String? _text(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

double? _number(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '');
}
