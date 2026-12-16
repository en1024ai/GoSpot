import 'package:flutter_test/flutter_test.dart';
import 'package:mei_shi_jing_dian_lei_da/data/source_directory.dart';
import 'package:mei_shi_jing_dian_lei_da/models/place.dart';

void main() {
  group('來源名單完整性', () {
    test('數量 40-60 且含虎麗笑嗨嗨', () {
      expect(kSourceDirectory.length, inInclusiveRange(40, 60));
      expect(kSourceDirectory.any((e) => e.name.contains('虎麗笑嗨嗨')), isTrue);
    });
    test('每筆欄位完整、類型與分類合法、連結格式正確或留白', () {
      for (final e in kSourceDirectory) {
        expect(e.name.trim(), isNotEmpty);
        expect(kWebSourceTypes, contains(e.type));
        expect(kSourceDirectoryCategories, contains(e.category));
        expect(e.region.trim(), isNotEmpty);
        expect(e.intro.trim(), isNotEmpty);
        if (e.url.isNotEmpty) {
          expect(Uri.tryParse(e.url)?.hasScheme, isTrue, reason: e.name);
        }
      }
    });
    test('四種來源類型都有', () {
      for (final t in kWebSourceTypes) {
        expect(kSourceDirectory.any((e) => e.type == t), isTrue, reason: t);
      }
    });
    test('同名同類型不重複', () {
      final keys = kSourceDirectory.map((e) => '${e.name}|${e.type}').toSet();
      expect(keys.length, kSourceDirectory.length);
    });
  });

  group('名單篩選與選取填入', () {
    test('關鍵字搜尋虎麗', () {
      final r = filterSourceDirectory(keyword: '虎麗');
      expect(r.length, greaterThanOrEqualTo(2));
      expect(r.every((e) => e.name.contains('虎麗')), isTrue);
    });
    test('依類型篩選 YouTube', () {
      final r = filterSourceDirectory(type: 'YouTube');
      expect(r, isNotEmpty);
      expect(r.every((e) => e.type == 'YouTube'), isTrue);
    });
    test('依分類篩選咖啡', () {
      final r = filterSourceDirectory(category: '咖啡');
      expect(r, isNotEmpty);
      expect(r.every((e) => e.category == '咖啡'), isTrue);
    });
    test('地區關鍵字高雄', () {
      final r = filterSourceDirectory(keyword: '高雄');
      expect(r.any((e) => e.region == '高雄市'), isTrue);
    });
    test('searchName 去掉帳號後綴', () {
      final ig = kSourceDirectory.firstWhere((e) => e.name.contains('@hooleefun'));
      expect(ig.searchName, '虎麗笑嗨嗨');
      expect(ig.type, 'Instagram');
    });
    test('無符合回空清單', () {
      expect(filterSourceDirectory(keyword: '不存在的來源xyz'), isEmpty);
    });
  });
}
