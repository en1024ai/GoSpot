import 'package:flutter_test/flutter_test.dart';
import 'package:mei_shi_jing_dian_lei_da/utils/distance.dart';
import 'package:mei_shi_jing_dian_lei_da/utils/taiwan_address.dart';

void main() {
  group('splitNameAddress', () {
    test('拆開 iPhone 連結黏在一起的地址與店名', () {
      final result =
          splitNameAddress('811高雄市楠梓區宏毅里宏毅二路南四巷12號宏毅網球場(後勁網球場)');
      expect(result.address, '高雄市楠梓區宏毅里宏毅二路南四巷12號');
      expect(result.name, '宏毅網球場(後勁網球場)');
      expect(result.region, '高雄市楠梓區');
    });

    test('純店名不拆', () {
      final result = splitNameAddress('高雄市立美術館');
      expect(result.name, '高雄市立美術館');
      expect(result.address, '');
    });

    test('純地址店名留白', () {
      final result = splitNameAddress('高雄市前金區中正四路83-3號');
      expect(result.address, '高雄市前金區中正四路83-3號');
      expect(result.name, '');
    });
  });

  group('distance', () {
    test('距離與格式', () {
      final meters = distanceMeters(22.63975, 120.30204, 22.648, 120.31);
      expect(meters, greaterThan(0));
      expect(formatDistance(950), '950 公尺');
      expect(formatDistance(1200), '1.2 公里');
      expect(radiusLabel(0.1), '100 公尺');
      expect(radiusLabel(3), '3 公里');
    });
  });
}
