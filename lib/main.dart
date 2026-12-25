import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// Ganti dengan Web App URL hasil Deploy Google Apps Script Anda
const String kAppsScriptUrl = 'https://script.google.com/macros/s/PASTE_DEPLOYMENT_ID_ANDA/exec';

/// Samakan persis dengan CONFIG.API_KEY di Code.gs
const String kApiKey = 'GANTI_KUNCI_RAHASIA_PROYEK_2026';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DokLapanganApp());
}

class DokLapanganApp extends StatelessWidget {
  const DokLapanganApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Dokumentasi Lapangan',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1A73E8)),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

/* ==================== MODEL & DATABASE SQLITE ==================== */

class QueuedPhoto {
  final int? id;
  final String filePath;
  final String project;
  final String item;
  final String progress;
  final String petugas;
  final String notes;
  final double? lat;
  final double? lon;
  final int? accuracy;
  final String capturedAt;
  final int sizeKb;

  QueuedPhoto({
    this.id,
    required this.filePath,
    required this.project,
    required this.item,
    required this.progress,
    required this.petugas,
    required this.notes,
    required this.lat,
    required this.lon,
    required this.accuracy,
    required this.capturedAt,
    required this.sizeKb,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'filePath': filePath,
        'project': project,
        'item': item,
        'progress': progress,
        'petugas': petugas,
        'notes': notes,
        'lat': lat,
        'lon': lon,
        'accuracy': accuracy,
        'capturedAt': capturedAt,
        'sizeKb': sizeKb,
      };

  factory QueuedPhoto.fromMap(Map<String, dynamic> m) => QueuedPhoto(
        id: m['id'] as int?,
        filePath: m['filePath'] as String,
        project: m['project'] as String,
        item: m['item'] as String,
        progress: m['progress'] as String,
        petugas: m['petugas'] as String,
        notes: (m['notes'] ?? '') as String,
        lat: (m['lat'] as num?)?.toDouble(),
        lon: (m['lon'] as num?)?.toDouble(),
        accuracy: m['accuracy'] as int?,
        capturedAt: m['capturedAt'] as String,
        sizeKb: (m['sizeKb'] ?? 0) as int,
      );
}

class OfflineQueueDb {
  static Database? _db;

  static Future<Database> get instance async {
    if (_db != null) return _db!;
    final dbPath = p.join(await getDatabasesPath(), 'dok_lapangan_queue.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE photo_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            filePath TEXT NOT NULL,
            project TEXT NOT NULL,
            item TEXT NOT NULL,
            progress TEXT NOT NULL,
            petugas TEXT NOT NULL,
            notes TEXT,
            lat REAL,
            lon REAL,
            accuracy INTEGER,
            capturedAt TEXT NOT NULL,
            sizeKb INTEGER NOT NULL
          )
        ''');
      },
    );
    return _db!;
  }

  static Future<int> insert(QueuedPhoto photo) async {
    final db = await instance;
    return db.insert('photo_queue', photo.toMap());
  }

  static Future<List<QueuedPhoto>> getAll() async {
    final db = await instance;
    final rows = await db.query('photo_queue', orderBy: 'id ASC');
    return rows.map(QueuedPhoto.fromMap).toList();
  }

  static Future<void> delete(int id) async {
    final db = await instance;
    await db.delete('photo_queue', where: 'id = ?', whereArgs: [id]);
  }
}

/* ==================== WATERMARK ENGINE (ISOLATE) ==================== */

class WatermarkRequest {
  final String srcPath;
  final String dstPath;
  final List<String> lines;
  WatermarkRequest(this.srcPath, this.dstPath, this.lines);
}

/// Diproses di background isolate agar UI HP tetap halus tanpa lag.
Future<int> _stampAndCompressIsolate(WatermarkRequest req) async {
  final bytes = await File(req.srcPath).readAsBytes();
  img.Image? decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw Exception('Gagal membaca file gambar.');
  }

  // Perbaiki orientasi EXIF kamera HP
  decoded = img.bakeOrientation(decoded);

  // Resize sisi terpanjang ke maksimal 1600 px
  const maxSide = 1600;
  if (decoded.width > maxSide || decoded.height > maxSide) {
    decoded = decoded.width >= decoded.height
        ? img.copyResize(decoded, width: maxSide)
        : img.copyResize(decoded, height: maxSide);
  }

  final font = img.arial24;
  const lineHeight = 30;
  const padX = 20;
  const padY = 16;
  final barHeight = padY * 2 + req.lines.length * lineHeight;
  final barTop = (decoded.height - barHeight).clamp(0, decoded.height);

  // Gambar pita gelap semi-transparan di bagian bawah foto
  img.fillRect(
    decoded,
    x1: 0,
    y1: barTop,
    x2: decoded.width,
    y2: decoded.height,
    color: img.ColorRgba8(15, 23, 42, 190),
  );

  // Garis aksen biru tipis di atas pita
  img.fillRect(
    decoded,
    x1: 0,
    y1: barTop,
    x2: decoded.width,
    y2: (barTop + 4).clamp(0, decoded.height),
    color: img.ColorRgb8(59, 130, 246),
  );

  // Tulis teks watermark (ASCII-safe untuk bitmap font bawaan package:image)
  for (int i = 0; i < req.lines.length; i++) {
    final safeText = req.lines[i].replaceAll(RegExp(r'[^\x20-\x7E]'), '-');
    img.drawString(
      decoded,
      safeText,
      font: font,
      x: padX,
      y: barTop + padY + i * lineHeight,
      color: i == 0 ? img.ColorRgb8(255, 255, 255) : img.ColorRgb8(226, 232, 240),
    );
  }

  final jpgBytes = img.encodeJpg(decoded, quality: 82);
  await File(req.dstPath).writeAsBytes(jpgBytes, flush: true);
  return (jpgBytes.length / 1024).round();
}

/* ==================== UPLOADER KE GOOGLE APPS SCRIPT ==================== */

class AppsScriptUploader {
  static Future<Map<String, dynamic>> upload(QueuedPhoto photo) async {
    final file = File(photo.filePath);
    if (!await file.exists()) {
      throw Exception('File lokal tidak ditemukan.');
    }
    final base64Img = base64Encode(await file.readAsBytes());

    final body = jsonEncode({
      'apiKey': kApiKey,
      'project': photo.project,
      'item': photo.item,
      'progress': photo.progress,
      'petugas': photo.petugas,
      'notes': photo.notes,
      'lat': photo.lat,
      'lon': photo.lon,
      'accuracy': photo.accuracy,
      'capturedAt': photo.capturedAt,
      'imageBase64': base64Img,
    });

    final client = http.Client();
    try {
      final req = http.Request('POST', Uri.parse(kAppsScriptUrl))
        ..headers['Content-Type'] = 'application/json'
        ..body = body
        ..followRedirects = false;

      final streamed = await client.send(req).timeout(const Duration(seconds: 45));
      http.Response res;

      // Tangani 302 redirect khas Google Apps Script Web App
      if (streamed.statusCode == 302 || streamed.statusCode == 301) {
        final loc = streamed.headers['location'];
        if (loc == null) throw Exception('Redirect URL tidak ditemukan.');
        res = await client.get(Uri.parse(loc)).timeout(const Duration(seconds: 45));
      } else {
        res = await http.Response.fromStream(streamed);
      }

      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}');
      }

      final parsed = jsonDecode(res.body) as Map<String, dynamic>;
      if (parsed['ok'] != true) {
        throw Exception(parsed['error'] ?? 'Gagal menyimpan di server.');
      }
      return parsed;
    } finally {
      client.close();
    }
  }
}

/* ==================== HALAMAN UTAMA ==================== */

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _picker = ImagePicker();
  final _petugasCtrl = TextEditingController(text: 'RH');
  final _notesCtrl = TextEditingController();

  final List<String> _projects = [
    'Proyek_Jalan_Lingkungan',
    'Proyek_Gedung_Utama',
    'Proyek_Drainase_Kawasan',
  ];
  final List<String> _items = [
    'Pekerjaan_Persiapan',
    'Pekerjaan_Tanah_Pondasi',
    'Pekerjaan_Struktur_Beton',
    'Pekerjaan_Arsitektur',
    'Pekerjaan_MEP',
  ];
  final List<String> _progressList = [
    '0_Persen',
    '25_Persen',
    '50_Persen',
    '75_Persen',
    '100_Persen',
    'Temuan_Lapangan',
  ];

  late String _selectedProject = _projects.first;
  late String _selectedItem = _items.first;
  String _selectedProgress = '50_Persen';

  bool _isOnline = true;
  bool _isBusy = false;
  bool _isSyncing = false;
  double? _lat;
  double? _lon;
  int? _accuracy;
  String _gpsText = 'GPS: Mencari...';
  String _statusMsg = '';
  int _syncDone = 0;
  int _syncTotal = 0;

  List<QueuedPhoto> _queue = [];
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  @override
  void initState() {
    super.initState();
    _initConnectivity();
    _refreshGps();
    _loadQueue();
  }

  @override
  void dispose() {
    _connSub?.cancel();
    _petugasCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _initConnectivity() async {
    final res = await Connectivity().checkConnectivity();
    setState(() => _isOnline = !res.contains(ConnectivityResult.none));
    _connSub = Connectivity().onConnectivityChanged.listen((list) {
      if (!mounted) return;
      setState(() => _isOnline = !list.contains(ConnectivityResult.none));
    });
  }

  Future<void> _refreshGps() async {
    setState(() => _gpsText = 'GPS: Mencari...');
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        setState(() => _gpsText = 'GPS: Izin ditolak');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      setState(() {
        _lat = double.parse(pos.latitude.toStringAsFixed(6));
        _lon = double.parse(pos.longitude.toStringAsFixed(6));
        _accuracy = pos.accuracy.round();
        _gpsText = 'GPS +/-${_accuracy}m';
      });
    } catch (_) {
      setState(() => _gpsText = 'GPS: Gagal (ketuk)');
    }
  }

  Future<void> _loadQueue() async {
    final items = await OfflineQueueDb.getAll();
    if (!mounted) return;
    setState(() => _queue = items);
  }

  /// Memanggil kamera bawaan HP (Camera Intent), memberi watermark,
  /// langsung kirim jika online, atau otomatis masuk antrean SQLite.
  Future<void> _capturePhoto() async {
    if (_isBusy) return;
    final picked = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 88,
    );
    if (picked == null) return;

    setState(() {
      _isBusy = true;
      _statusMsg = 'Memproses kompresi & watermark GPS...';
    });

    try {
      final nowStr = DateFormat('dd/MM/yyyy HH:mm:ss').format(DateTime.now());
      final petugas = _petugasCtrl.text.trim().isEmpty ? 'Petugas' : _petugasCtrl.text.trim();
      final notes = _notesCtrl.text.trim();
      final gpsLine = (_lat != null && _lon != null)
          ? 'GPS: $_lat, $_lon (+/-${_accuracy ?? 0} m)'
          : 'GPS: Belum terkunci';

      final lines = <String>[
        '${_selectedProject.replaceAll('_', ' ')} - ${_selectedItem.replaceAll('_', ' ')} (${_selectedProgress.replaceAll('_', ' ')})',
        'Waktu: $nowStr | Petugas: $petugas',
        gpsLine,
        if (notes.isNotEmpty) 'Catatan: ${notes.length > 70 ? notes.substring(0, 70) : notes}',
      ];

      final appDir = await getApplicationDocumentsDirectory();
      final outPath = p.join(appDir.path, 'dok_${DateTime.now().millisecondsSinceEpoch}.jpg');

      final sizeKb = await compute(
        _stampAndCompressIsolate,
        WatermarkRequest(picked.path, outPath, lines),
      );

      final item = QueuedPhoto(
        filePath: outPath,
        project: _selectedProject,
        item: _selectedItem,
        progress: _selectedProgress,
        petugas: petugas,
        notes: notes,
        lat: _lat,
        lon: _lon,
        accuracy: _accuracy,
        capturedAt: nowStr,
        sizeKb: sizeKb,
      );

      if (_isOnline) {
        setState(() => _statusMsg = 'Mengunggah ke Google Drive ($sizeKb KB)...');
        try {
          final res = await AppsScriptUploader.upload(item);
          // Hapus file sementara jika langsung berhasil terkirim
          final f = File(outPath);
          if (await f.exists()) await f.delete();
          _notesCtrl.clear();
          setState(() {
            _statusMsg = 'Terkirim: ${res['fileName']} (${res['folderPath']})';
          });
        } catch (err) {
          await OfflineQueueDb.insert(item);
          await _loadQueue();
          _notesCtrl.clear();
          setState(() {
            _statusMsg = 'Unggah gagal ($err). Foto diamankan ke Antrean Offline SQLite.';
          });
        }
      } else {
        await OfflineQueueDb.insert(item);
        await _loadQueue();
        _notesCtrl.clear();
        setState(() {
          _statusMsg = 'Mode Offline: Foto ($sizeKb KB) disimpan ke Antrean SQLite.';
        });
      }
    } catch (err) {
      setState(() => _statusMsg = 'Error memproses foto: $err');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// Kirim massal semua foto yang tersimpan di SQLite ke Google Apps Script.
  Future<void> _syncAllQueue() async {
    if (_isSyncing || !_isOnline || _queue.isEmpty) return;

    setState(() {
      _isSyncing = true;
      _syncDone = 0;
      _syncTotal = _queue.length;
      _statusMsg = 'Menyinkronkan ${_queue.length} foto ke Google Drive...';
    });

    int okCount = 0;
    int failCount = 0;
    final snapshot = List<QueuedPhoto>.from(_queue);

    for (final item in snapshot) {
      try {
        await AppsScriptUploader.upload(item);
        if (item.id != null) await OfflineQueueDb.delete(item.id!);
        final f = File(item.filePath);
        if (await f.exists()) await f.delete();
        okCount++;
      } catch (_) {
        failCount++;
      }
      if (!mounted) return;
      setState(() => _syncDone++);
      await _loadQueue();
    }

    if (!mounted) return;
    setState(() {
      _isSyncing = false;
      _statusMsg = 'Sinkronisasi selesai: $okCount berhasil, $failCount gagal.';
    });
  }

  Future<void> _deleteQueued(QueuedPhoto item) async {
    if (item.id != null) await OfflineQueueDb.delete(item.id!);
    final f = File(item.filePath);
    if (await f.exists()) await f.delete();
    await _loadQueue();
  }

  @override
  Widget build(BuildContext context) {
    final totalKb = _queue.fold<int>(0, (s, e) => s + e.sizeKb);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dokumentasi Lapangan'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Chip(
              label: Text(_isOnline ? 'Online' : 'Offline', style: const TextStyle(fontSize: 12)),
              backgroundColor: _isOnline ? Colors.green.shade100 : Colors.red.shade100,
              side: BorderSide.none,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: ActionChip(
              label: Text(_gpsText, style: const TextStyle(fontSize: 12)),
              onPressed: _refreshGps,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    value: _selectedProject,
                    decoration: const InputDecoration(labelText: 'Proyek / Lokasi', border: OutlineInputBorder()),
                    items: _projects
                        .map((e) => DropdownMenuItem(value: e, child: Text(e.replaceAll('_', ' '))))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedProject = v!),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _selectedItem,
                    decoration: const InputDecoration(labelText: 'Item Pekerjaan', border: OutlineInputBorder()),
                    items: _items
                        .map((e) => DropdownMenuItem(value: e, child: Text(e.replaceAll('_', ' '))))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedItem = v!),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _selectedProgress,
                          decoration: const InputDecoration(labelText: 'Progress', border: OutlineInputBorder()),
                          items: _progressList
                              .map((e) => DropdownMenuItem(value: e, child: Text(e.replaceAll('_', ' '))))
                              .toList(),
                          onChanged: (v) => setState(() => _selectedProgress = v!),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _petugasCtrl,
                          decoration: const InputDecoration(labelText: 'Petugas / Inisial', border: OutlineInputBorder()),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Catatan Singkat (Opsional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: _isBusy ? null : _capturePhoto,
                    icon: const Icon(Icons.camera_alt),
                    label: Text(_isBusy ? 'Memproses...' : 'Ambil Foto (Kamera Bawaan)'),
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                  ),
                  if (_statusMsg.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(_statusMsg, style: const TextStyle(fontSize: 13)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Antrean Offline (SQLite)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                      Text('${_queue.length} foto · $totalKb KB', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_isSyncing) ...[
                    LinearProgressIndicator(value: _syncTotal > 0 ? _syncDone / _syncTotal : null),
                    const SizedBox(height: 6),
                    Text('Mengirim $_syncDone dari $_syncTotal foto...', style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 10),
                  ],
                  if (_queue.isEmpty)
                    const Text(
                      'Belum ada foto tertunda. Saat offline, semua foto otomatis tersimpan rapi di sini.',
                      style: TextStyle(fontSize: 13, color: Colors.grey),
                    )
                  else ...[
                    ..._queue.map((q) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.file(
                              File(q.filePath),
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Icon(Icons.broken_image),
                            ),
                          ),
                          title: Text('${q.project.replaceAll('_', ' ')} - ${q.item.replaceAll('_', ' ')}',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                          subtitle: Text('${q.progress.replaceAll('_', ' ')} · ${q.capturedAt} · ${q.sizeKb} KB',
                              style: const TextStyle(fontSize: 11.5)),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.red),
                            onPressed: _isSyncing ? null : () => _deleteQueued(q),
                          ),
                        )),
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      onPressed: (_isOnline && !_isSyncing) ? _syncAllQueue : null,
                      icon: const Icon(Icons.cloud_upload),
                      label: Text(_isOnline ? 'Kirim Semua (${_queue.length} Foto)' : 'Menunggu Sinyal...'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
