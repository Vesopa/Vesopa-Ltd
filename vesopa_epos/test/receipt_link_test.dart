import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_epos/data/receipt_link.dart';

/// The till signs receipt links exactly as the back office checks them
/// (vesopa_server/src/public_receipt.js officeKey / officeSig). The values
/// below came from the server for office "venue@x.test" and secret "s".
void main() {
  const id = '1d5f6761-aaaa-bbbb-cccc-1234567890ab';
  const key = 'atlgXvZBUzrno_FOWO9DCiwruVUQJVK9EqGtP_42kBE';

  test('a link signed the way the server checks it', () {
    ReceiptLink.setForTest(key, 'https://backoffice.vesopaepos.com');
    expect(
      ReceiptLink.urlFor(id),
      'https://backoffice.vesopaepos.com/r/$id.n8vzMi5tMxUN7EG32L9nkQ',
    );
  });

  test('no key yet: no link, and the slip prints as before', () {
    ReceiptLink.setForTest(null, null);
    expect(ReceiptLink.urlFor(id), isNull);
  });

  test('kept from the back office, and read back after a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await ReceiptLink.save(prefs, {'key': key, 'base': 'https://bo.example/'});
    ReceiptLink.setForTest(null, null);
    await ReceiptLink.load(prefs);
    expect(ReceiptLink.urlFor(id), 'https://bo.example/r/$id.n8vzMi5tMxUN7EG32L9nkQ');
    // Something malformed is not kept.
    await ReceiptLink.save(prefs, {'key': '', 'base': 'nope'});
    expect(ReceiptLink.urlFor(id), 'https://bo.example/r/$id.n8vzMi5tMxUN7EG32L9nkQ');
  });
}
