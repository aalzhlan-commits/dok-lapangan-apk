/**
 * Dokumentasi Lapangan -> Google Drive & Google Sheets
 * Mendukung 2 jalur sekaligus:
 * 1. Web App HTML5 (doGet -> index.html)
 * 2. Aplikasi Android / Flutter APK (doPost -> JSON API)
 *
 * Tempelkan seluruh isi file ini ke Code.gs di Google Apps Script.
 */

const CONFIG = {
  ROOT_FOLDER_NAME: 'Dokumentasi_Lapangan',
  // Kosongkan '' jika script terikat ke Google Sheet, atau isi ID Spreadsheet tujuan.
  SPREADSHEET_ID: '',
  SHEET_LOG_NAME: 'Log_Dokumentasi',
  SHEET_MASTER_NAME: 'Master_Data',
  TIMEZONE: 'Asia/Makassar', // WITA (ubah ke Asia/Jakarta untuk WIB atau Asia/Jayapura untuk WIT)
  // Ganti dengan kunci rahasia Anda sendiri, lalu samakan dengan konstanta API_KEY di Flutter.
  API_KEY: 'GANTI_KUNCI_RAHASIA_PROYEK_2026',
  DEFAULT_PROJECTS: [
    'Proyek_Jalan_Lingkungan',
    'Proyek_Gedung_Utama',
    'Proyek_Drainase_Kawasan'
  ],
  DEFAULT_ITEMS: [
    'Pekerjaan_Persiapan',
    'Pekerjaan_Tanah_Pondasi',
    'Pekerjaan_Struktur_Beton',
    'Pekerjaan_Arsitektur',
    'Pekerjaan_MEP',
    'Pekerjaan_Finishing'
  ]
};

/**
 * Entry point Web App HTML5 (browser HP).
 * Jika dipanggil dengan ?action=master&apiKey=..., mengembalikan JSON daftar dropdown untuk Flutter.
 */
function doGet(e) {
  if (e && e.parameter && e.parameter.action === 'master') {
    if (CONFIG.API_KEY && e.parameter.apiKey !== CONFIG.API_KEY) {
      return jsonResponse_({ ok: false, error: 'API key tidak valid.' });
    }
    return jsonResponse_(getMasterOptions());
  }

  return HtmlService.createTemplateFromFile('index')
    .evaluate()
    .setTitle('Dokumentasi Lapangan')
    .addMetaTag('viewport', 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no')
    .setXFrameOptionsMode(HtmlService.XFrameOptionsMode.ALLOWALL);
}

/**
 * Entry point REST API (JSON) untuk aplikasi Flutter / Android APK.
 * Body JSON: { apiKey, project, item, progress, petugas, notes, lat, lon, accuracy, capturedAt, imageBase64 }
 */
function doPost(e) {
  try {
    if (!e || !e.postData || !e.postData.contents) {
      return jsonResponse_({ ok: false, error: 'Body JSON kosong.' });
    }
    const payload = JSON.parse(e.postData.contents);

    if (CONFIG.API_KEY && payload.apiKey !== CONFIG.API_KEY) {
      return jsonResponse_({ ok: false, error: 'API key tidak valid.' });
    }

    if (payload.action === 'master') {
      return jsonResponse_(getMasterOptions());
    }

    const result = uploadDocumentation(payload);
    return jsonResponse_(result);
  } catch (err) {
    return jsonResponse_({
      ok: false,
      error: err && err.message ? err.message : String(err)
    });
  }
}

/**
 * Mengambil daftar dropdown Proyek & Item dari sheet Master_Data (atau default).
 */
function getMasterOptions() {
  try {
    const ss = getOrCreateSpreadsheet_();
    const sheet = getOrCreateMasterSheet_(ss);
    const values = sheet.getDataRange().getValues();
    const projects = [];
    const items = [];

    for (let i = 1; i < values.length; i++) {
      const p = String(values[i][0] || '').trim();
      const it = String(values[i][1] || '').trim();
      if (p && projects.indexOf(p) === -1) projects.push(p);
      if (it && items.indexOf(it) === -1) items.push(it);
    }

    return {
      ok: true,
      projects: projects.length ? projects : CONFIG.DEFAULT_PROJECTS,
      items: items.length ? items : CONFIG.DEFAULT_ITEMS,
      timezone: CONFIG.TIMEZONE
    };
  } catch (err) {
    return {
      ok: true,
      projects: CONFIG.DEFAULT_PROJECTS,
      items: CONFIG.DEFAULT_ITEMS,
      timezone: CONFIG.TIMEZONE,
      warning: err.message
    };
  }
}

/**
 * Menyimpan foto base64 ke folder tersusun di Google Drive & mencatat log di Google Sheets.
 */
function uploadDocumentation(payload) {
  if (!payload || !payload.imageBase64) {
    throw new Error('Data gambar tidak ditemukan.');
  }

  const now = new Date();
  const tz = CONFIG.TIMEZONE;

  const projectRaw = String(payload.project || 'Umum').trim();
  const itemRaw = String(payload.item || 'Dokumentasi').trim();
  const progressRaw = String(payload.progress || 'Umum').trim();
  const petugasRaw = String(payload.petugas || 'Petugas').trim();
  const notesRaw = String(payload.notes || '').trim();
  const lat = payload.lat !== null && payload.lat !== undefined && payload.lat !== '' ? Number(payload.lat) : '';
  const lon = payload.lon !== null && payload.lon !== undefined && payload.lon !== '' ? Number(payload.lon) : '';
  const accuracy = payload.accuracy !== null && payload.accuracy !== undefined && payload.accuracy !== '' ? Math.round(Number(payload.accuracy)) : '';
  const capturedAt = String(payload.capturedAt || Utilities.formatDate(now, tz, 'dd/MM/yyyy HH:mm:ss'));

  const projectSlug = sanitizeName_(projectRaw, 40);
  const itemSlug = sanitizeName_(itemRaw, 40);
  const progressSlug = sanitizeName_(progressRaw, 20);
  const petugasSlug = sanitizeName_(petugasRaw, 18);

  const monthFolder = Utilities.formatDate(now, tz, 'yyyy-MM');
  const dateStamp = Utilities.formatDate(now, tz, 'yyyyMMdd_HHmm');

  const folderChain = [
    CONFIG.ROOT_FOLDER_NAME,
    projectSlug,
    monthFolder,
    itemSlug,
    progressSlug
  ];
  const targetFolder = getOrCreateFolderPath_(folderChain);
  const folderPathText = folderChain.join('/');

  const baseName = `${dateStamp}_${itemSlug}_${progressSlug}_${petugasSlug}`;
  const finalFileName = getUniqueFileName_(targetFolder, baseName, '.jpg');

  const cleanBase64 = payload.imageBase64.replace(/^data:image\/\w+;base64,/, '');
  const bytes = Utilities.base64Decode(cleanBase64);
  const blob = Utilities.newBlob(bytes, 'image/jpeg', finalFileName);
  const savedFile = targetFolder.createFile(blob);

  savedFile.setDescription(
    `Proyek: ${projectRaw}\nItem: ${itemRaw}\nProgress: ${progressRaw}\nPetugas: ${petugasRaw}\nWaktu: ${capturedAt}\nGPS: ${lat}, ${lon}\nCatatan: ${notesRaw}`
  );

  const ss = getOrCreateSpreadsheet_();
  const logSheet = getOrCreateLogSheet_(ss);
  const mapsUrl = (lat !== '' && lon !== '') ? `https://maps.google.com/?q=${lat},${lon}` : '';

  logSheet.appendRow([
    Utilities.formatDate(now, tz, 'yyyy-MM-dd HH:mm:ss'),
    capturedAt,
    projectRaw,
    itemRaw,
    progressRaw,
    petugasRaw,
    lat,
    lon,
    accuracy,
    mapsUrl,
    finalFileName,
    folderPathText,
    savedFile.getUrl(),
    notesRaw
  ]);

  return {
    ok: true,
    fileName: finalFileName,
    folderPath: folderPathText,
    fileUrl: savedFile.getUrl(),
    folderUrl: targetFolder.getUrl(),
    sheetUrl: ss.getUrl(),
    sizeKb: Math.round(bytes.length / 1024)
  };
}

/* ==================== HELPER INTERNAL ==================== */

function jsonResponse_(obj) {
  return ContentService
    .createTextOutput(JSON.stringify(obj))
    .setMimeType(ContentService.MimeType.JSON);
}

function getOrCreateFolderPath_(segments) {
  let parent = DriveApp.getRootFolder();
  for (let i = 0; i < segments.length; i++) {
    const name = segments[i];
    const iter = parent.getFoldersByName(name);
    parent = iter.hasNext() ? iter.next() : parent.createFolder(name);
  }
  return parent;
}

function getUniqueFileName_(folder, baseName, ext) {
  let candidate = baseName + ext;
  let counter = 1;
  while (folder.getFilesByName(candidate).hasNext()) {
    const suffix = String(counter).padStart(2, '0');
    candidate = `${baseName}_${suffix}${ext}`;
    counter++;
  }
  return candidate;
}

function sanitizeName_(str, maxLen) {
  const cleaned = String(str || '')
    .normalize('NFKD')
    .replace(/[^\w\s-]/g, '')
    .trim()
    .replace(/[\s-]+/g, '_');
  const safe = cleaned || 'Tanpa_Nama';
  return safe.substring(0, maxLen || 40);
}

function getOrCreateSpreadsheet_() {
  if (CONFIG.SPREADSHEET_ID) {
    return SpreadsheetApp.openById(CONFIG.SPREADSHEET_ID);
  }
  try {
    const active = SpreadsheetApp.getActiveSpreadsheet();
    if (active) return active;
  } catch (e) {}

  const rootFolder = getOrCreateFolderPath_([CONFIG.ROOT_FOLDER_NAME]);
  const ssName = 'Log_Dokumentasi_Lapangan';
  const existing = rootFolder.getFilesByName(ssName);
  if (existing.hasNext()) {
    return SpreadsheetApp.openById(existing.next().getId());
  }

  const newSs = SpreadsheetApp.create(ssName);
  DriveApp.getFileById(newSs.getId()).moveTo(rootFolder);
  return newSs;
}

function getOrCreateLogSheet_(ss) {
  let sheet = ss.getSheetByName(CONFIG.SHEET_LOG_NAME);
  if (!sheet) sheet = ss.insertSheet(CONFIG.SHEET_LOG_NAME);
  if (sheet.getLastRow() === 0) {
    const headers = [
      'Timestamp_Server', 'Waktu_Foto', 'Proyek', 'Item_Pekerjaan',
      'Progress', 'Petugas', 'Latitude', 'Longitude', 'Akurasi_GPS_m',
      'Link_Maps', 'Nama_File', 'Path_Folder', 'Link_Foto_Drive', 'Catatan'
    ];
    sheet.appendRow(headers);
    sheet.getRange(1, 1, 1, headers.length).setFontWeight('bold').setBackground('#e8f0fe');
    sheet.setFrozenRows(1);
  }
  return sheet;
}

function getOrCreateMasterSheet_(ss) {
  let sheet = ss.getSheetByName(CONFIG.SHEET_MASTER_NAME);
  if (!sheet) {
    sheet = ss.insertSheet(CONFIG.SHEET_MASTER_NAME);
    sheet.appendRow(['Daftar_Proyek', 'Daftar_Item_Pekerjaan']);
    sheet.getRange(1, 1, 1, 2).setFontWeight('bold').setBackground('#e6f4ea');
    const rows = Math.max(CONFIG.DEFAULT_PROJECTS.length, CONFIG.DEFAULT_ITEMS.length);
    for (let i = 0; i < rows; i++) {
      sheet.appendRow([CONFIG.DEFAULT_PROJECTS[i] || '', CONFIG.DEFAULT_ITEMS[i] || '']);
    }
    sheet.setFrozenRows(1);
  }
  return sheet;
}
