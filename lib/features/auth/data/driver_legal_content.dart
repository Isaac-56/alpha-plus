enum DriverLegalDocument { overview, service, privacy, updates }

/// Driver policy publication metadata and optional communication preference.
abstract final class DriverLegalContent {
  static const String summaryVersion = 'driver-policies-2027-01-01-v1-final-20261220';

  static const String summaryNotice =
      'Driver Terms & Conditions and Privacy Policy — ALPHA NEXUS LTD. '
      'Effective 1 January 2027. Version 1.0.';

  static const String updatesSummary =
      'Product news and feature announcements are optional. Leaving this '
      'option off does not prevent registration or phone verification. '
      'Your choice is saved as a product-updates preference in your driver '
      'profile; this screen does not itself send messages.';

  static String title(DriverLegalDocument document) {
    switch (document) {
      case DriverLegalDocument.overview:
        return 'User Agreement & Privacy';
      case DriverLegalDocument.service:
        return 'Driver Service Agreement';
      case DriverLegalDocument.privacy:
        return 'Driver Privacy Policy';
      case DriverLegalDocument.updates:
        return 'Product updates';
    }
  }
}

