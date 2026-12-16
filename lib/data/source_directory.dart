/// 台灣美食／景點分享來源資料庫（離線內建，2026-12-16 公開查證）。
/// 連結只填查證時實際取得的公開連結，查不到留白，不推測網址。
class SourceEntry {
  const SourceEntry({required this.name, required this.type, required this.category, required this.region, required this.url, required this.intro});
  final String name; // 顯示名稱
  final String type; // 網頁/部落格、Facebook、Instagram、YouTube
  final String category; // 美食、咖啡、景點、綜合
  final String region; // 全國或縣市
  final String url; // 公開連結，查不到留白
  final String intro;
  /// 搜尋用名稱：去掉 (@帳號) 後綴，讓指定名稱搜尋更準。
  String get searchName => name.split('（@').first.trim();
}

const List<String> kSourceDirectoryCategories = ['美食', '咖啡', '景點', '綜合'];

const List<SourceEntry> kSourceDirectory = [
  SourceEntry(name: '食尚玩家', type: '網頁/部落格', category: '綜合', region: '全國', url: 'https://supertaste.tvbs.com.tw/about-us', intro: 'TVBS 美食旅遊平台，整合節目店家與全台達人的美食景點懶人包。'),
  SourceEntry(name: 'WalkerLand 窩客島', type: '網頁/部落格', category: '綜合', region: '全國', url: '', intro: '吃喝玩樂平台，整理台灣在地美食與旅遊行程情報。'),
  SourceEntry(name: '愛食記', type: '網頁/部落格', category: '美食', region: '全國', url: 'https://ifoodie.tw/', intro: '收錄部落客介紹過的全台特色餐廳，可依地區搜尋附近美食。'),
  SourceEntry(name: 'PopDaily 波波黛莉', type: '網頁/部落格', category: '綜合', region: '全國', url: 'https://www.popdaily.com.tw/food', intro: '波波發胖美食清單與波波打卡景點攻略，匯集全台吃喝玩樂。'),
  SourceEntry(name: '輕旅行', type: '網頁/部落格', category: '景點', region: '全國', url: 'https://travel.yam.com/topic/', intro: '依縣市整理全台景點與一日遊特輯。'),
  SourceEntry(name: 'Cafe Nomad', type: '網頁/部落格', category: '咖啡', region: '台北市', url: 'https://cafenomad.tw/taipei/list', intro: '網友推薦的台北咖啡廳清單，標註 Wi-Fi 與安靜程度評分。'),
  SourceEntry(name: '滿分的旅遊札記', type: '網頁/部落格', category: '綜合', region: '全國', url: 'https://fullfenblog.tw/author/mf-writer/', intro: '記錄全台旅行，整理各縣市美食、景點與咖啡館懶人包。'),
  SourceEntry(name: '寶寶溫旅行親子生活', type: '網頁/部落格', category: '景點', region: '全國', url: 'https://bobowin.blog/', intro: '親子視角分享全台景點、親子餐廳與住宿。'),
  SourceEntry(name: '瑪格。圖寫生活', type: '網頁/部落格', category: '綜合', region: '全國', url: 'https://margaret.tw/category/%e5%8f%b0%e7%81%a3%e9%a3%9f%e6%97%85/%e5%ae%9c%e8%8a%b1%e6%9d%b1%e9%a3%9f%e6%97%85/%e5%ae%9c%e8%98%ad%ef%bd%9c%e6%97%85%e9%81%8a%e7%be%8e%e9%a3%9f/', intro: '長期書寫美食旅行，宜蘭、台東食記與景點彙整豐富。'),
  SourceEntry(name: '紫色微笑 Ben Jean 饗樂生活', type: '網頁/部落格', category: '綜合', region: '全國', url: 'https://bjsmile.tw/tag/%e5%ae%9c%e8%98%ad%e7%be%8e%e9%a3%9f/', intro: '分享全台美食景點與住宿，宜蘭美食與一日遊整理為強項。'),
  SourceEntry(name: '小虎食夢網', type: '網頁/部落格', category: '美食', region: '台北市', url: 'https://www.foodtigertw.com/blog/categories/3002095028', intro: '以台北捷運美食地圖聞名，累積大量台北餐廳與小吃食記。'),
  SourceEntry(name: '愛吃鬼芸芸', type: '網頁/部落格', category: '美食', region: '台北市', url: 'https://anise.tw/tags/%e5%8f%b0%e5%8c%97%e7%be%8e%e9%a3%9f', intro: '記錄台北在地小吃與餐廳，涵蓋早餐、熱炒到老店。'),
  SourceEntry(name: '瑋瑋＊美食萬歲', type: '網頁/部落格', category: '美食', region: '新竹市', url: 'https://vivawei.tw/category/hsinchu/', intro: '分享新竹與竹北美食，包含老街小吃、餐廳與甜點。'),
  SourceEntry(name: '熱血台中', type: '網頁/部落格', category: '綜合', region: '台中市', url: 'https://taiwan17go.com/porkbloodsoup/', intro: '深耕台中的資訊平台，介紹大台中美食、景點與生活資訊。'),
  SourceEntry(name: '猴屁的異想世界', type: '網頁/部落格', category: '美食', region: '台中市', url: 'https://www.tony60533.com/', intro: '台中美食部落客，記錄台中餐廳、小吃與旅行體驗。'),
  SourceEntry(name: 'Via\'s 旅行札記', type: '網頁/部落格', category: '綜合', region: '雲林縣', url: 'https://vialife.tw/3239/', intro: '旅遊美食部落格，分享雲林虎尾等地的美食與景點。'),
  SourceEntry(name: '虎麗笑嗨嗨', type: '網頁/部落格', category: '美食', region: '高雄市', url: 'https://hoolee.tw', intro: '高雄美食部落客，推薦高雄餐廳、小吃、咖啡廳與景點。'),
  SourceEntry(name: '麻吉小兔。世界行旅', type: '網頁/部落格', category: '綜合', region: '台南市', url: 'https://www.coolplayers.com.tw/', intro: '整理台南在地美食與旅遊資訊，有百家台南美食懶人包。'),
  SourceEntry(name: '東蛙池塘 DongWa', type: '網頁/部落格', category: '綜合', region: '台東縣', url: 'https://dongwa.tw/taitung/', intro: '整理台東美食、景點與部落私房行程。'),
  SourceEntry(name: '嘿！部落！', type: '網頁/部落格', category: '綜合', region: '全國', url: 'https://ha-blog.tw/travel-to-hsinchu/', intro: '分享台灣美食與景點，桃園、新竹咖啡廳與餐廳食記豐富。'),
  SourceEntry(name: '千千進食中', type: 'YouTube', category: '美食', region: '全國', url: 'https://linkfly.to/chienseating', intro: '大份量品嚐與走訪台灣各地美食的百萬訂閱美食頻道。'),
  SourceEntry(name: '肥波開吃啦', type: 'YouTube', category: '美食', region: '全國', url: '', intro: '走訪全台城市與鄉鎮，挖掘在地小吃與特色店家。'),
  SourceEntry(name: '陪沈團', type: 'YouTube', category: '美食', region: '全國', url: '', intro: '介紹台灣各縣市在地美食與外景探店。'),
  SourceEntry(name: '痛風老饕易胖體質', type: 'YouTube', category: '美食', region: '全國', url: '', intro: '吃遍大街小巷，從台灣小吃認識在地文化。'),
  SourceEntry(name: '吃貨豪豪HowHowEat', type: 'YouTube', category: '美食', region: '全國', url: '', intro: '分享各地美食，並常挑戰大份量餐點。'),
  SourceEntry(name: '厭世甜點店', type: 'YouTube', category: '美食', region: '全國', url: '', intro: '甜點教學、甜點店探訪與各地美食口袋名單。'),
  SourceEntry(name: '進擊的台灣', type: 'YouTube', category: '美食', region: '全國', url: '', intro: '介紹全台小吃、餐廳與地方飲食故事。'),
  SourceEntry(name: '食尚玩家', type: 'YouTube', category: '綜合', region: '全國', url: 'https://bit.ly/2Hf8UYO', intro: '介紹台灣各地美食、景點、住宿與吃喝玩樂資訊。'),
  SourceEntry(name: '鬧著玩 Nowyouon', type: 'YouTube', category: '綜合', region: '全國', url: '', intro: '台灣旅遊、美食與外景實境走訪。'),
  SourceEntry(name: 'Chill先生一家人', type: 'YouTube', category: '綜合', region: '全國', url: 'https://linktr.ee/mr.chillfamily', intro: '分享台灣車站美食、一日遊路線與景點行程。'),
  SourceEntry(name: '旅遊真台灣 Lena & Patrick', type: 'YouTube', category: '景點', region: '全國', url: '', intro: '深度旅遊視角探索台灣自然景觀、秘境與在地故事。'),
  SourceEntry(name: 'Zoebitalk肉比頭', type: 'YouTube', category: '景點', region: '全國', url: '', intro: '台灣與世界旅遊攻略、登山步道與秘境景點。'),
  SourceEntry(name: '韓勾ㄟ金針菇 찐쩐꾸', type: 'YouTube', category: '綜合', region: '全國', url: '', intro: '分享台灣美食、景點與台韓文化差異。'),
  SourceEntry(name: 'Taiwan Walker', type: 'YouTube', category: '景點', region: '全國', url: 'https://www.youtube.com/c/TaiwanWalker/videos', intro: '第一視角步行記錄台灣城市、老街、夜市與景點。'),
  SourceEntry(name: 'Virtual Taiwan 視旅台灣', type: 'YouTube', category: '景點', region: '全國', url: '', intro: '4K 街景散步影片記錄台灣城市、市場、美食與景點。'),
  SourceEntry(name: '小雨Wayne Shih', type: 'YouTube', category: '咖啡', region: '台南市', url: '', intro: '台南咖啡店主分享咖啡沖煮、拉花與器材知識。'),
  SourceEntry(name: '4foodie美食分享（@4foodie）', type: 'Instagram', category: '美食', region: '全國', url: '', intro: '分享全台餐廳、咖啡廳與酒吧等美食資訊。'),
  SourceEntry(name: '巨鳥胃77（@77.food）', type: 'Instagram', category: '美食', region: '台北市', url: '', intro: '以台北美食與旅遊分享為主，也介紹人氣餐廳。'),
  SourceEntry(name: '輕旅行（@travelyam）', type: 'Instagram', category: '綜合', region: '全國', url: 'https://www.instagram.com/travelyam', intro: '整理旅遊、美食、住宿與戶外活動資訊。'),
  SourceEntry(name: '台北旅遊網（@taipeitravel）', type: 'Instagram', category: '景點', region: '台北市', url: 'https://www.instagram.com/taipeitravel/', intro: '台北旅遊新訊，介紹台北景點、活動與遊程。'),
  SourceEntry(name: 'Jeremy以食為天（@jeremy_foodie）', type: 'Instagram', category: '美食', region: '台北市', url: 'https://www.instagram.com/jeremy_foodie/', intro: '台北餐廳食記與捷運沿線美食。'),
  SourceEntry(name: '虎麗笑嗨嗨（@hooleefun）', type: 'Instagram', category: '美食', region: '高雄市', url: 'http://instagram.com/hooleefun', intro: '推薦高雄美食與高雄景點，也分享其他縣市吃喝玩樂。'),
  SourceEntry(name: '高雄美食May May Food（@maylifestyle04_）', type: 'Instagram', category: '美食', region: '高雄市', url: '', intro: '分享高雄美食為主，兼及台南、屏東餐廳。'),
  SourceEntry(name: '泰綦 Tai Chi（@tai_chi___）', type: 'Instagram', category: '景點', region: '全國', url: '', intro: '空拍呈現台灣旅遊、秘境與探店景點。'),
  SourceEntry(name: 'ETtoday旅遊雲', type: 'Facebook', category: '綜合', region: '全國', url: 'https://www.facebook.com/ETtodayTRAVEL', intro: '全台旅遊、美食、景點與活動消息，更新頻繁。'),
  SourceEntry(name: '愛食記', type: 'Facebook', category: '美食', region: '全國', url: 'https://www.facebook.com/ifoodie.tw', intro: '彙整全台部落客介紹過的特色餐廳。'),
  SourceEntry(name: '台南先生', type: 'Facebook', category: '美食', region: '台南市', url: 'https://www.facebook.com/mrtainan', intro: '專注分享台南夜市、小吃與在地美食。'),
  SourceEntry(name: '麻吉小兔。世界行旅', type: 'Facebook', category: '綜合', region: '全國', url: 'https://www.facebook.com/majitoplay/', intro: '台南美食旅遊懶人包與各地旅行資訊。'),
  SourceEntry(name: 'ALICE一家樂遊遊', type: 'Facebook', category: '景點', region: '全國', url: 'https://www.facebook.com/Mylovefamily.tw/', intro: '親子旅遊，分享全台景點、步道、美食與家庭路線。'),
  SourceEntry(name: '向上的微笑萍子 旅食設影（@upssmile）', type: 'Facebook', category: '咖啡', region: '台北市', url: 'https://www.facebook.com/upssmile', intro: '大量介紹台北咖啡廳、甜點與早午餐。'),
  SourceEntry(name: '新北旅客', type: 'Facebook', category: '景點', region: '新北市', url: 'http://www.facebook.com/ntctour', intro: '新北市觀光旅遊官方粉專，分享新北景點與攻略。'),
  SourceEntry(name: '食尚玩家', type: 'Facebook', category: '綜合', region: '全國', url: 'http://bit.ly/2fX2IUg', intro: '官方粉專分享全台美食、小吃、旅遊與景點資訊。'),
];

/// 名單篩選：關鍵字（名稱/簡介/地區）＋類型＋擅長分類，全部為「全部」時回傳全部。
List<SourceEntry> filterSourceDirectory({String keyword = '', String type = '全部', String category = '全部'}) {
  final kw = keyword.trim().toLowerCase();
  return kSourceDirectory.where((e) {
    if (type != '全部' && e.type != type) return false;
    if (category != '全部' && e.category != category) return false;
    if (kw.isEmpty) return true;
    return e.name.toLowerCase().contains(kw) || e.intro.toLowerCase().contains(kw) || e.region.contains(kw);
  }).toList();
}
