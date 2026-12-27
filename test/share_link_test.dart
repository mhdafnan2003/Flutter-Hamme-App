import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/core/constants/app_constants.dart';

void main() {
  test('the poll link is shown short and copied with https://', () {
    dotenv.loadFromString(envString: 'SHARE_LINK_BASE=https://www.hamme.app/u');
    expect(
      AppConstants.buildUserShareLink('govind4k7'),
      'hamme.app/u/govind4k7',
    );
    expect(
      AppConstants.buildUserShareUrl('govind4k7'),
      'https://www.hamme.app/u/govind4k7',
    );
    // Snapchat searches Google for a pasted link without https://.
    expect(
      AppConstants.buildUserCopyLink('govind4k7'),
      'https://hamme.app/u/govind4k7',
    );
    expect(AppConstants.buildUserShareLink(null), 'hamme.app/u');
  });
}
