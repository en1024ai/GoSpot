/**
 * 踩點趣（GoSpot）多人共用清單後端 — Google 試算表 Apps Script
 *
 * 【設定步驟（約 3 分鐘，只需做一次）】
 * 1. 建立一份全新的 Google 試算表（例如命名為「踩點趣共用清單」）。
 * 2. 點上方選單「擴充功能」→「Apps Script」。
 * 3. 把編輯器裡原本的程式碼全選刪除，整份貼上這支檔案的內容，按上方磁碟片圖示儲存。
 * 4. （選填）如果想加一層通行碼保護，請修改下方的 PASSCODE，例如 const PASSCODE = '2026';
 * 5. 點右上角「部署」→「新增部署作業」：
 *    - 類型點齒輪選「網頁應用程式」
 *    - 執行身分選「我」
 *    - 誰可以存取選「所有人」（非常重要，否則 App 會無法存取）
 *    - 點「部署」，授權存取你的試算表。
 * 6. 複製產生的「網頁應用程式網址」（結尾是 /exec），
 *    貼進 App「共用清單」→「建立／連結試算表清單」即可開始多人共用！
 */

// 選填通行碼：留空 '' 代表不設密碼；若有設定，App 連線設定也需填相同的通行碼
const PASSCODE = '';
const SHEET_NAME = 'SharedPlaces';

const HEADERS = [
  'room',
  'key',
  'name',
  'category',
  'region',
  'address',
  'phone',
  'hours',
  'notes',
  'sourceUrl',
  'sourceName',
  'sourceType',
  'latitude',
  'longitude',
  'addedBy',
  'updatedAt',
];

function doGet(e) {
  try {
    const params = (e && e.parameter) || {};
    const check = verifyPasscode_(params.passcode || '');
    if (!check.ok) return jsonOutput_(check);

    const room = normalizeRoom_(params.room);
    const sheet = getOrCreateSheet_();
    const places = readRoomPlaces_(sheet, room);
    return jsonOutput_({ ok: true, room: room, places: places });
  } catch (err) {
    return jsonOutput_({ ok: false, error: '讀取失敗：' + err.message });
  }
}

function doPost(e) {
  const lock = LockService.getScriptLock();
  lock.waitLock(15000);
  try {
    const raw = e && e.postData && e.postData.contents ? e.postData.contents : '{}';
    const body = JSON.parse(raw);

    const check = verifyPasscode_(body.passcode || '');
    if (!check.ok) return jsonOutput_(check);

    const action = String(body.action || 'upsert');
    const room = normalizeRoom_(body.room);
    const sender = String(body.sender || '').trim();
    const sheet = getOrCreateSheet_();

    if (action === 'delete') {
      const targetKey = String(body.key || '').trim();
      if (targetKey) {
        deleteRoomPlace_(sheet, room, targetKey);
      }
      return jsonOutput_({
        ok: true,
        room: room,
        places: readRoomPlaces_(sheet, room),
      });
    }

    if (action === 'upsert') {
      const incoming = Array.isArray(body.places) ? body.places : [];
      const result = upsertRoomPlaces_(sheet, room, incoming, sender);
      return jsonOutput_({
        ok: true,
        room: room,
        added: result.added,
        updated: result.updated,
        places: readRoomPlaces_(sheet, room),
      });
    }

    return jsonOutput_({ ok: false, error: '不支援的操作：' + action });
  } catch (err) {
    return jsonOutput_({ ok: false, error: '寫入失敗：' + err.message });
  } finally {
    lock.releaseLock();
  }
}

function verifyPasscode_(incoming) {
  if (!PASSCODE) return { ok: true };
  if (String(incoming || '').trim() !== PASSCODE) {
    return { ok: false, error: '通行碼不正確，請確認共用清單通行碼設定。' };
  }
  return { ok: true };
}

function normalizeRoom_(room) {
  const r = String(room || '').trim();
  return r || 'default';
}

function getOrCreateSheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sheet = ss.getSheetByName(SHEET_NAME);
  if (!sheet) {
    sheet = ss.insertSheet(SHEET_NAME);
  }
  if (sheet.getLastRow() === 0) {
    sheet.appendRow(HEADERS);
    sheet.setFrozenRows(1);
  }
  return sheet;
}

function readRoomPlaces_(sheet, room) {
  const lastRow = sheet.getLastRow();
  if (lastRow <= 1) return [];
  const values = sheet.getRange(2, 1, lastRow - 1, HEADERS.length).getValues();
  const list = [];
  for (let i = 0; i < values.length; i++) {
    const row = values[i];
    if (String(row[0] || '').trim() !== room) continue;
    const name = String(row[2] || '').trim();
    if (!name) continue;
    list.push({
      key: String(row[1] || '').trim(),
      name: name,
      category: String(row[3] || '美食').trim(),
      region: String(row[4] || '').trim(),
      address: String(row[5] || '').trim(),
      phone: String(row[6] || '').trim(),
      hours: String(row[7] || '').trim(),
      notes: String(row[8] || '').trim(),
      sourceUrl: String(row[9] || '').trim(),
      sourceName: String(row[10] || '').trim(),
      sourceType: String(row[11] || '').trim(),
      latitude: row[12] === '' ? null : Number(row[12]),
      longitude: row[13] === '' ? null : Number(row[13]),
      addedBy: String(row[14] || '').trim(),
      updatedAt: String(row[15] || '').trim(),
    });
  }
  // 依更新時間由新到舊排序
  list.sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
  return list;
}

function upsertRoomPlaces_(sheet, room, incoming, sender) {
  const lastRow = sheet.getLastRow();
  const existingMap = {};
  if (lastRow > 1) {
    const values = sheet.getRange(2, 1, lastRow - 1, HEADERS.length).getValues();
    for (let i = 0; i < values.length; i++) {
      const r = String(values[i][0] || '').trim();
      const k = String(values[i][1] || '').trim();
      if (r === room && k) {
        existingMap[k] = { rowNumber: i + 2, row: values[i] };
      }
    }
  }

  const nowIso = new Date().toISOString();
  let added = 0;
  let updated = 0;
  const rowsToAppend = [];

  for (let i = 0; i < incoming.length; i++) {
    const p = incoming[i] || {};
    const name = String(p.name || '').trim();
    if (!name) continue;
    const address = String(p.address || '').trim();
    const key = String(p.key || (name + '|' + address)).trim();
    const lat = p.latitude !== '' && p.latitude !== null && p.latitude !== undefined ? Number(p.latitude) : '';
    const lng = p.longitude !== '' && p.longitude !== null && p.longitude !== undefined ? Number(p.longitude) : '';

    const hit = existingMap[key];
    if (hit) {
      const old = hit.row;
      const mergedRow = [
        room,
        key,
        name,
        String(p.category || old[3] || '美食').trim(),
        String(p.region || old[4] || '').trim(),
        address || String(old[5] || '').trim(),
        String(p.phone || old[6] || '').trim(),
        String(p.hours || old[7] || '').trim(),
        String(p.notes || old[8] || '').trim(),
        String(p.sourceUrl || old[9] || '').trim(),
        String(p.sourceName || old[10] || '').trim(),
        String(p.sourceType || old[11] || '').trim(),
        lat !== '' ? lat : old[12],
        lng !== '' ? lng : old[13],
        String(old[14] || sender || '').trim(),
        nowIso,
      ];
      sheet.getRange(hit.rowNumber, 1, 1, HEADERS.length).setValues([mergedRow]);
      updated++;
    } else {
      rowsToAppend.push([
        room,
        key,
        name,
        String(p.category || '美食').trim(),
        String(p.region || '').trim(),
        address,
        String(p.phone || '').trim(),
        String(p.hours || '').trim(),
        String(p.notes || '').trim(),
        String(p.sourceUrl || '').trim(),
        String(p.sourceName || '').trim(),
        String(p.sourceType || '').trim(),
        lat,
        lng,
        sender,
        nowIso,
      ]);
      existingMap[key] = { rowNumber: -1, row: [] };
      added++;
    }
  }

  if (rowsToAppend.length > 0) {
    sheet
      .getRange(sheet.getLastRow() + 1, 1, rowsToAppend.length, HEADERS.length)
      .setValues(rowsToAppend);
  }

  return { added: added, updated: updated };
}

function deleteRoomPlace_(sheet, room, targetKey) {
  const lastRow = sheet.getLastRow();
  if (lastRow <= 1) return;
  const values = sheet.getRange(2, 1, lastRow - 1, 2).getValues();
  // 由下往上刪除，避免列號位移
  for (let i = values.length - 1; i >= 0; i--) {
    if (
      String(values[i][0] || '').trim() === room &&
      String(values[i][1] || '').trim() === targetKey
    ) {
      sheet.deleteRow(i + 2);
    }
  }
}

function jsonOutput_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(
    ContentService.MimeType.JSON
  );
}
