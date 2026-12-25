# Dokumentasi Lapangan — Build APK Otomatis via GitHub Actions

Paket ini memungkinkan Anda menghasilkan file **`app-release.apk`** siap install di HP Android **tanpa perlu menginstal Flutter atau Android Studio di PC**.

## Struktur Folder Proyek

```text
dok_lapangan/
├── .github/
│   └── workflows/
│       └── build_apk.yml      # Otomatis buat scaffold Android, tambah izin, & build APK
├── apps_script/
│   └── Code.js                # Backend Google Apps Script (tempel ke Code.gs)
├── lib/
│   └── main.dart              # Kode aplikasi Flutter (Kamera, Watermark GPS, SQLite)
├── pubspec.yaml               # Daftar package Flutter
└── README.md
```

## Langkah Cepat Mendapatkan File `.apk` (5 Menit)

1. **Deploy Google Apps Script dulu (`apps_script/Code.js`)**
   - Tempel isi `apps_script/Code.js` ke `Code.gs` di Google Apps Script, ubah `CONFIG.API_KEY`, lalu **Deploy → Web app** (*Execute as: Me*, *Who has access: Anyone*).
   - Salin **Web app URL** (`https://script.google.com/macros/s/.../exec`).

2. **Buat Repositori GitHub Pribadi**
   - Buka [github.com/new](https://github.com/new), beri nama misalnya `dok-lapangan-apk`, pilih **Private**, lalu klik **Create repository**.

3. **Unggah Isi ZIP & Isi URL Apps Script**
   - Ekstrak `dok_lapangan_github_ready.zip` di komputer Anda.
   - Pastikan folder tersembunyi **`.github`** ikut terunggah ke repositori (atau unggah lewat Git / GitHub Desktop / menu *Add file → Upload files* di GitHub).
   - Buka file **`lib/main.dart`** di GitHub (klik ikon pensil *Edit*), isi `kAppsScriptUrl` dengan Web App URL Anda dan samakan `kApiKey` dengan `CONFIG.API_KEY`, lalu klik **Commit changes**.

4. **Unduh File `app-release.apk`**
   - Klik tab **Actions** di repositori GitHub Anda.
   - Tunggu proses **Build Android APK (Flutter)** selesai (±3–4 menit sampai centang hijau).
   - Klik run yang selesai → gulir ke bagian **Artifacts** di bawah → unduh **`dok-lapangan-android-apk`**.
   - Ekstrak ZIP artifact tersebut untuk mendapatkan **`app-release.apk`**, pindahkan ke HP Android, lalu install.

> **Catatan:** Jika Anda mengubah daftar proyek/item atau kode di `lib/main.dart`, setiap kali Anda klik **Commit changes** (atau klik **Run workflow** di tab Actions), GitHub otomatis membuatkan file APK versi terbaru.
