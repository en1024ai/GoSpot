import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/place.dart';
import '../utils/coordinates.dart';

/// 一組多人共用清單的連線設定（Google 試算表 Apps Script 方案，免伺服器、零新套件）。
class SharedListConfig {
  const SharedListConfig({
    required this.id,
    required this.name,
    required this.scriptUrl,
    this.roomCode = 'default',
    this.passcode = '',
    this.lastSyncedAt,
  });

  final String id;
  final String name;
  final String scriptUrl;

  /// 清單代碼：同一份 Google 試算表／Apps Script 可用不同 roomCode 建立多個獨立共用清單。
  final String roomCode;

  /// 選填通行碼：避免外人隨意讀寫清單。
  final String passcode;
  final DateTime? lastSyncedAt;

  SharedListConfig copyWith({
    String? name,
    String? scriptUrl,
    String? roomCode,
    String? passcode,
    DateTime? lastSyncedAt,
  }) {
    return SharedListConfig(
      id: id,
      name: name ?? this.name,
      scriptUrl: scriptUrl ?? this.scriptUrl,
      roomCode: roomCode ?? this.roomCode,
      passcode: passcode ?? this.passcode,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'scriptUrl': scriptUrl,
        'roomCode': roomCode,
        'passcode': passcode,
        'lastSyncedAt': lastSyncedAt?.toIso8601String(),
      };

  factory SharedListConfig.fromJson(Map<String, dynamic> json) {
    return SharedListConfig(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '共用清單',
      scriptUrl: json['scriptUrl']?.toString() ?? '',
      roomCode: (json['roomCode']?.toString().trim().isNotEmpty == true)
          ? json['roomCode'].toString().trim()
          : 'default',
      passcode: json['passcode']?.toString() ?? '',
      lastSyncedAt:
          DateTime.tryParse(json['lastSyncedAt']?.toString() ?? ''),
    );
  }
}

/// 雲端共用清單上的一筆地點資料（附推薦人暱稱，不含個人到訪次數）。
class SharedListPlace {
  const SharedListPlace({
    required this.key,
    required this.place,
    required this.addedBy,
    required this.updatedAt,
  });

  final String key;
  final Place place;
  final String addedBy;
  final DateTime updatedAt;

  factory SharedListPlace.fromJson(
    Map<String, dynamic> json, {
    required int index,
  }) {
    double? parseNum(Object? v) =>
        v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    final lat = parseNum(json['latitude']);
    final lng = parseNum(json['longitude']);
    final validCoords = hasValidCoordinates(lat, lng);
    final rawCat = json['category']?.toString() ?? '美食';
    final category = kCategories.contains(rawCat) ? rawCat : '其他';
    final updatedAt =
        DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
            DateTime.now();
    final name = json['name']?.toString().trim() ?? '';
    final address = json['address']?.toString().trim() ?? '';
    final key = (json['key']?.toString().trim().isNotEmpty == true)
        ? json['key'].toString().trim()
        : '$name|$address';
    final addedBy = json['addedBy']?.toString().trim() ?? '';

    return SharedListPlace(
      key: key,
      addedBy: addedBy,
      updatedAt: updatedAt,
      place: Place(
        id: 'shared-$index-${updatedAt.microsecondsSinceEpoch}',
        name: name,
        category: category,
        region: json['region']?.toString().trim() ?? '',
        address: address,
        phone: json['phone']?.toString().trim() ?? '',
        hours: json['hours']?.toString().trim() ?? '',
        notes: json['notes']?.toString().trim() ?? '',
        sourceUrl: json['sourceUrl']?.toString().trim() ?? '',
        sourceName: json['sourceName']?.toString().trim() ?? '',
        sourceType: json['sourceType']?.toString().trim() ?? '',
        latitude: validCoords ? lat : null,
        longitude: validCoords ? lng : null,
        visitCount: 0,
        lastVisitedAt: null,
        createdAt: updatedAt,
        updatedAt: updatedAt,
      ),
    );
  }
}

class SharedListException implements Exception {
  const SharedListException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 共用清單設定儲存＋Google Apps Script 同步服務。
class SharedListService {
  SharedListService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const String _listsStorageKey = 'caidianqu_shared_lists_v1';
  static const String _nicknameStorageKey = 'caidianqu_share_nickname_v1';
  static const String invitePrefix = 'CAIDIANQU_LIST_V1:';
  static final RegExp _invitePattern =
      RegExp(r'CAIDIANQU_LIST_V1:([A-Za-z0-9_\-+/=]+)');

  Future<String> loadNickname() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_nicknameStorageKey)?.trim() ?? '';
  }

  Future<void> saveNickname(String nickname) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_nicknameStorageKey, nickname.trim());
  }

  Future<List<SharedListConfig>> loadConfigs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_listsStorageKey);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(SharedListConfig.fromJson)
          .where((c) => c.scriptUrl.trim().isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveConfigs(List<SharedListConfig> configs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _listsStorageKey,
      jsonEncode(configs.map((c) => c.toJson()).toList()),
    );
  }

  /// 產生「共用清單邀請碼」文字，方便傳到 LINE 讓親友一鍵加入，不用手動貼長網址。
  static String encodeInviteText(SharedListConfig config) {
    final payload = base64Url.encode(
      utf8.encode(
        jsonEncode({
          'v': 1,
          'name': config.name.trim(),
          'url': config.scriptUrl.trim(),
          'room': config.roomCode.trim().isEmpty
              ? 'default'
              : config.roomCode.trim(),
          if (config.passcode.trim().isNotEmpty)
            'pass': config.passcode.trim(),
        }),
      ),
    );
    return '【踩點趣共用清單邀請】${config.name}\n'
        '清單代碼：${config.roomCode}\n'
        '整段複製這則訊息，打開「踩點趣」→「共用清單」→「貼上邀請碼加入」即可一起收集：\n'
        '$invitePrefix$payload';
  }

  /// 解析親友傳來的共用清單邀請碼。
  static SharedListConfig decodeInviteText(String text) {
    final match = _invitePattern.firstMatch(text.trim());
    if (match == null) {
      throw const SharedListException(
        '找不到共用清單邀請碼（CAIDIANQU_LIST_V1:...）。'
        '請確認有完整複製朋友傳來的邀請訊息。',
      );
    }
    try {
      final normalized = base64Url.normalize(match.group(1)!.trim());
      final jsonText = utf8.decode(base64Url.decode(normalized));
      final decoded = jsonDecode(jsonText);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('not a map');
      }
      final url = decoded['url']?.toString().trim() ?? '';
      if (!isValidScriptUrl(url)) {
        throw const SharedListException('邀請碼裡的 Google 試算表網址格式不正確。');
      }
      final name = (decoded['name']?.toString().trim().isNotEmpty == true)
          ? decoded['name'].toString().trim()
          : '共用清單';
      final room = (decoded['room']?.toString().trim().isNotEmpty == true)
          ? decoded['room'].toString().trim()
          : 'default';
      final pass = decoded['pass']?.toString().trim() ?? '';
      return SharedListConfig(
        id: 'list-${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        scriptUrl: url,
        roomCode: room,
        passcode: pass,
      );
    } on SharedListException {
      rethrow;
    } catch (_) {
      throw const SharedListException('邀請碼格式損壞或被截斷，請重新複製完整訊息。');
    }
  }

  static bool isValidScriptUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return false;
    final host = uri.host.toLowerCase();
    return (uri.scheme == 'https' || uri.scheme == 'http') &&
        (host == 'script.google.com' ||
            host == 'script.googleusercontent.com' ||
            uri.path.isNotEmpty);
  }

  /// 從雲端 Google 試算表拉取此共用清單的所有地點。
  Future<List<SharedListPlace>> fetchPlaces(SharedListConfig config) async {
    final baseUri = Uri.tryParse(config.scriptUrl.trim());
    if (baseUri == null || !baseUri.hasScheme) {
      throw const SharedListException('Apps Script 網址格式不正確，請檢查設定。');
    }
    final query = <String, String>{
      ...baseUri.queryParameters,
      'action': 'list',
      'room': config.roomCode.trim().isEmpty
          ? 'default'
          : config.roomCode.trim(),
      if (config.passcode.trim().isNotEmpty)
        'passcode': config.passcode.trim(),
    };
    final uri = baseUri.replace(queryParameters: query);
    final decoded = await _getJsonWithRedirects(uri);
    return _parsePlacesResponse(decoded);
  }

  /// 將多筆本機收藏上傳／合併到共用清單（同店名＋地址自動更新，不重複建立）。
  Future<({int added, int updated, List<SharedListPlace> places})> pushPlaces(
    SharedListConfig config,
    List<Place> places, {
    String senderName = '',
  }) async {
    if (places.isEmpty) {
      throw const SharedListException('請至少勾選一間要上傳的收藏。');
    }
    final baseUri = Uri.tryParse(config.scriptUrl.trim());
    if (baseUri == null || !baseUri.hasScheme) {
      throw const SharedListException('Apps Script 網址格式不正確，請檢查設定。');
    }
    final payload = <String, dynamic>{
      'action': 'upsert',
      'room': config.roomCode.trim().isEmpty
          ? 'default'
          : config.roomCode.trim(),
      'passcode': config.passcode.trim(),
      'sender': senderName.trim(),
      'places': places.map((p) {
        final key = '${p.name.trim()}|${p.address.trim()}';
        return {
          'key': key,
          'name': p.name.trim(),
          'category': p.category,
          'region': p.region.trim(),
          'address': p.address.trim(),
          'phone': p.phone.trim(),
          'hours': p.hours.trim(),
          'notes': p.notes.trim(),
          'sourceUrl': p.sourceUrl.trim(),
          'sourceName': p.sourceName.trim(),
          'sourceType': p.sourceType.trim(),
          'latitude': p.hasCoordinates ? p.latitude : '',
          'longitude': p.hasCoordinates ? p.longitude : '',
        };
      }).toList(),
    };

    final decoded = await _postJsonWithRedirects(baseUri, payload);
    final list = _parsePlacesResponse(decoded);
    final added = (decoded['added'] as num?)?.toInt() ?? 0;
    final updated = (decoded['updated'] as num?)?.toInt() ?? 0;
    return (added: added, updated: updated, places: list);
  }

  /// 從共用清單移除指定地點。
  Future<List<SharedListPlace>> deletePlace(
    SharedListConfig config,
    String placeKey,
  ) async {
    final baseUri = Uri.tryParse(config.scriptUrl.trim());
    if (baseUri == null || !baseUri.hasScheme) {
      throw const SharedListException('Apps Script 網址格式不正確，請檢查設定。');
    }
    final payload = <String, dynamic>{
      'action': 'delete',
      'room': config.roomCode.trim().isEmpty
          ? 'default'
          : config.roomCode.trim(),
      'passcode': config.passcode.trim(),
      'key': placeKey,
    };
    final decoded = await _postJsonWithRedirects(baseUri, payload);
    return _parsePlacesResponse(decoded);
  }

  /// GET 請求並手動安全跟隨轉址（相容 Google Apps Script 302 轉址到 googleusercontent）。
  Future<Map<String, dynamic>> _getJsonWithRedirects(Uri startUri) async {
    var current = startUri;
    for (var hop = 0; hop < 6; hop++) {
      final req = http.Request('GET', current)
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      final streamed =
          await _client.send(req).timeout(const Duration(seconds: 20));
      final status = streamed.statusCode;
      if (_isRedirect(status)) {
        final location = _headerValue(streamed.headers, 'location');
        await streamed.stream.drain<void>();
        if (location == null || location.trim().isEmpty) break;
        current = current.resolve(location.trim());
        continue;
      }
      final body = utf8.decode(
        await streamed.stream.toBytes(),
        allowMalformed: true,
      );
      return _decodeAppsScriptJson(status, body);
    }
    throw const SharedListException('連線 Google 試算表時轉址次數過多，請檢查部署網址。');
  }

  /// POST 請求：Google Apps Script 收到 POST 後會回傳 302，
  /// 必須對 Location 改發 GET 才能拿到執行結果 JSON。
  Future<Map<String, dynamic>> _postJsonWithRedirects(
    Uri url,
    Map<String, dynamic> bodyJson,
  ) async {
    final req = http.Request('POST', url)
      ..followRedirects = false
      ..headers['Content-Type'] = 'text/plain; charset=utf-8'
      ..headers['Accept'] = 'application/json'
      ..body = jsonEncode(bodyJson);

    final streamed =
        await _client.send(req).timeout(const Duration(seconds: 25));
    final status = streamed.statusCode;
    if (_isRedirect(status)) {
      final location = _headerValue(streamed.headers, 'location');
      await streamed.stream.drain<void>();
      if (location == null || location.trim().isEmpty) {
        throw const SharedListException('雲端伺服器轉址異常，請稍後再試。');
      }
      return _getJsonWithRedirects(url.resolve(location.trim()));
    }
    final body = utf8.decode(
      await streamed.stream.toBytes(),
      allowMalformed: true,
    );
    return _decodeAppsScriptJson(status, body);
  }

  static bool _isRedirect(int status) =>
      status == 301 ||
      status == 302 ||
      status == 303 ||
      status == 307 ||
      status == 308;

  static String? _headerValue(Map<String, String> headers, String name) {
    final target = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target) return entry.value;
    }
    return null;
  }

  static Map<String, dynamic> _decodeAppsScriptJson(int status, String body) {
    final trimmed = body.trim();
    if (trimmed.startsWith('<!DOCTYPE') ||
        trimmed.startsWith('<html') ||
        trimmed.contains('accounts.google.com')) {
      throw const SharedListException(
        '無法存取共用清單（Google 回傳了登入頁）。'
        '請確認 Apps Script 部署網頁應用程式時，「誰可以存取」已選為「所有人（Anyone）」。',
      );
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) {
        if (decoded['ok'] == false) {
          throw SharedListException(
            decoded['error']?.toString() ?? '雲端共用清單回傳錯誤。',
          );
        }
        return decoded;
      }
    } on SharedListException {
      rethrow;
    } catch (_) {}
    throw SharedListException(
      '雲端回應格式異常（HTTP $status），請確認貼上的是「網頁應用程式 /exec」結尾的部署網址。',
    );
  }

  static List<SharedListPlace> _parsePlacesResponse(
    Map<String, dynamic> decoded,
  ) {
    final raw = decoded['places'];
    if (raw is! List) return [];
    final results = <SharedListPlace>[];
    for (var i = 0; i < raw.length; i++) {
      final entry = raw[i];
      if (entry is! Map<String, dynamic>) continue;
      final item = SharedListPlace.fromJson(entry, index: i);
      if (item.place.name.isNotEmpty) results.add(item);
    }
    return results;
  }
}
