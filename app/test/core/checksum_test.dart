import 'package:fangxinyong/core/util/checksum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BarcodeChecksum Tests', () {
    test('EAN-13 valid and invalid checks', () {
      // 6901234567892 is a valid EAN-13
      expect(BarcodeChecksum.isValidEan13('6901234567892'), isTrue);
      // Wrong check digit
      expect(BarcodeChecksum.isValidEan13('6901234567893'), isFalse);
      // Non-numeric or wrong length
      expect(BarcodeChecksum.isValidEan13('690123456789'), isFalse);
      expect(BarcodeChecksum.isValidEan13('69012345678921'), isFalse);
      expect(BarcodeChecksum.isValidEan13('690123456789X'), isFalse);
    });

    test('EAN-8 valid and invalid checks', () {
      // 40123455 is a valid EAN-8
      expect(BarcodeChecksum.isValidEan8('40123455'), isTrue);
      // Wrong check digit
      expect(BarcodeChecksum.isValidEan8('40123456'), isFalse);
      // Wrong length
      expect(BarcodeChecksum.isValidEan8('4012345'), isFalse);
      expect(BarcodeChecksum.isValidEan8('401234550'), isFalse);
    });

    test('UPC-A valid and invalid checks', () {
      // 012345678905 is a valid UPC-A
      expect(BarcodeChecksum.isValidUpcA('012345678905'), isTrue);
      // Wrong check digit
      expect(BarcodeChecksum.isValidUpcA('012345678906'), isFalse);
      // Wrong length
      expect(BarcodeChecksum.isValidUpcA('01234567890'), isFalse);
      expect(BarcodeChecksum.isValidUpcA('0123456789055'), isFalse);
    });

    test('UPC-E expands to its UPC-A/EAN-13 representation', () {
      expect(BarcodeChecksum.isValidUpcE('04252614'), isTrue);
      expect(BarcodeChecksum.isValidUpcE('04252615'), isFalse);
      expect(BarcodeChecksum.isValidUpcE('24252614'), isFalse);
      expect(
        BarcodeChecksum.toProductCode('04252614', upcE: true),
        '0042100005264',
      );
    });

    test('isValid general dispatch', () {
      expect(BarcodeChecksum.isValid('6901234567892'), isTrue);
      expect(BarcodeChecksum.isValid('40123455'), isTrue);
      expect(BarcodeChecksum.isValid('012345678905'), isTrue);
      expect(BarcodeChecksum.isValid('6901234567893'), isFalse);
      // Non standard length 4-30 chars
      expect(BarcodeChecksum.isValid('CODE128'), isTrue);
      expect(BarcodeChecksum.isValid('ABC'), isFalse);
    });

    test('extractProductCodeFromQr extracts GTIN from GS1 Digital Link, AI(01), query params, and trace text', () {
      // GS1 Digital Link URL with 14-digit GTIN (leading 0 + EAN-13)
      expect(
        BarcodeChecksum.extractProductCodeFromQr(
          'https://id.gs1.org/01/06901234567892/10/202612',
        ),
        '6901234567892',
      );
      // GS1 AI(01) parenthesized format
      expect(
        BarcodeChecksum.extractProductCodeFromQr('(01)06901234567892(17)271230'),
        '6901234567892',
      );
      // Compact GS1 with FNC1 prefix
      expect(
        BarcodeChecksum.extractProductCodeFromQr(']d2010690123456789217271230'),
        '6901234567892',
      );
      // Query param barcode
      expect(
        BarcodeChecksum.extractProductCodeFromQr(
          'https://trace.example.cn/item?barcode=6901234567892&batch=99',
        ),
        '6901234567892',
      );
      // Standalone 13-digit EAN-13 embedded in text
      expect(
        BarcodeChecksum.extractProductCodeFromQr('商品追溯码 6901234567892 批次A1'),
        '6901234567892',
      );
      // Marketing / WeChat URL without valid GTIN returns null and is detected as marketing QR
      const marketingUrl = 'https://mp.weixin.qq.com/s/abcdef123456';
      expect(BarcodeChecksum.extractProductCodeFromQr(marketingUrl), isNull);
      expect(BarcodeChecksum.isLikelyWebOrMarketingQr(marketingUrl), isTrue);
      expect(BarcodeChecksum.isLikelyWebOrMarketingQr('6901234567892'), isFalse);
    });
  });
}
