/// 台灣地址與店名拆分工具。
///
/// iPhone 版 Google 地圖分享連結常把「郵遞區號＋地址＋店名」
/// 黏成一串，例如：
/// `811高雄市楠梓區宏毅里宏毅二路南四巷12號宏毅網球場`
/// 這裡把地址前綴與店名拆開，各自填入正確欄位。
class NameAddress {
  final String name;
  final String address;
  final String region;

  const NameAddress({
    required this.name,
    required this.address,
    required this.region,
  });
}

final RegExp _addressPrefixPattern = RegExp(
  r'^(?:\d{3,6}\s*)?'
  r'((?:[\u4e00-\u9fff]{2,3}[縣市])'
  r'(?:[\u4e00-\u9fff]{1,4}[區鄉鎮市])?'
  r'(?:[\u4e00-\u9fff]{1,4}里)?'
  r'(?:[\u4e00-\u9fffA-Za-z0-9]{1,12}?(?:路|街|大道))'
  r'(?:[一二三四五六七八九十0-9]+段)?'
  r'(?:[\u4e00-\u9fff0-9]{1,6}巷)?'
  r'(?:[0-9]+弄)?'
  r'(?:[0-9]+(?:[-之][0-9]+)?號)?'
  r'(?:[0-9]+樓)?)',
);

final RegExp _regionPattern = RegExp(
  r'([\u4e00-\u9fff]{2,3}[縣市])([\u4e00-\u9fff]{1,4}[區鄉鎮市])?',
);

/// 從地址推導地區（縣市＋鄉鎮市區），推不出來回傳空字串。
String deriveRegion(String address) {
  final match = _regionPattern.firstMatch(address.trim());
  if (match == null) return '';
  return '${match.group(1) ?? ''}${match.group(2) ?? ''}';
}

/// 拆分黏在一起的「地址＋店名」。
///
/// - 拆得出來：address 為地址、name 為剩下的店名。
/// - 整串只有地址：name 留白（不猜店名）。
/// - 看起來不像地址開頭：整串視為店名、address 留白。
NameAddress splitNameAddress(String raw) {
  final text = raw.trim();
  if (text.isEmpty) {
    return const NameAddress(name: '', address: '', region: '');
  }
  final match = _addressPrefixPattern.firstMatch(text);
  if (match == null) {
    return NameAddress(name: text, address: '', region: '');
  }
  final address = (match.group(1) ?? '').trim();
  // 地址至少要有「號」或完整的路街，否則視為店名的一部分
  // （例如「高雄市立美術館」不應被拆開）。
  final hasNumber = address.contains('號');
  final rest = text.substring(match.end).trim();
  if (!hasNumber && rest.isNotEmpty) {
    return NameAddress(name: text, address: '', region: deriveRegion(text));
  }
  return NameAddress(
    name: rest,
    address: address,
    region: deriveRegion(address),
  );
}
