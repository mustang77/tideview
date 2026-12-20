# H2O Mail

Webmail ala Gmail untuk **mail.h2olaundry.com** (Stalwart), dibangun dengan
Flutter Web + JMAP API. Login pakai akun email Stalwart biasa (mis.
`yogi@h2olaundry.com`).

Fitur v0.1: daftar folder (badge unread), inbox dengan pagination, baca email
(HTML dirender di iframe sandbox / plain text), lampiran (download), tandai
belum dibaca, hapus (pindah ke Trash), tulis & balas email (plain text, dikirim
via EmailSubmission dan tersimpan di Sent). Layout responsif: 3 panel di layar
lebar, drawer + halaman penuh di HP.

## WAJIB sekali saja: izinkan CORS di Stalwart

Flutter web berjalan di origin berbeda dari server mail, jadi Stalwart harus
mengizinkan CORS. Di admin UI (`https://mail.h2olaundry.com/admin`):

1. Tekan `Ctrl+K` (kotak pencarian settings), cari **CORS**.
2. Aktifkan **Permissive CORS** (atau isi allowed origins dengan URL tempat app
   ini di-host, plus `http://localhost:*` untuk development).
3. Restart Stalwart: `systemctl restart stalwart`.

Tanpa ini, login akan gagal dengan error koneksi/CORS.

## Development (di laptop)

```powershell
cd h2omail
flutter pub get
flutter run -d chrome
```

## Build & deploy (host di server Webuzo / subdomain sendiri)

```powershell
flutter build web --release --no-web-resources-cdn
python tool/stamp_web.py
```

`stamp_web.py` WAJIB setelah build: Cloudflare / LiteSpeed menyimpan
flutter_bootstrap.js dan main.dart.js sampai setahun, jadi tanpa ini HP tetap
menjalankan versi lama setelah upload. Script memberi URL baru tiap build
(`?v=<hash>`, folder `canvaskit-<engine>/`). `--no-web-resources-cdn` = mesin
gambar ikut di-upload, tidak dari gstatic.com (kadang diblokir ISP Indonesia).

Upload isi `build/web/` ke subdomain mana pun (mis. `webmail.h2olaundry.com`
di server Webuzo, atau Cloudflare Pages). App ini murni file statis — tidak
butuh backend sendiri; semua data langsung dari JMAP `mail.h2olaundry.com`.

## Build APLIKASI ANDROID (untuk HP sendiri)

Login tersimpan di perangkat ("Ingat saya", default aktif) — buka app langsung
masuk inbox, seperti app Gmail.

Satu kali saja, generate folder android/ (tidak menyentuh lib/):

```powershell
cd h2omail
flutter create --platforms=android .
flutter pub get
```

Lalu tambahkan izin internet untuk build release: buka
`android/app/src/main/AndroidManifest.xml` dan tambahkan baris ini tepat di
atas `<application`:

```xml
<uses-permission android:name="android.permission.INTERNET"/>
```

Jalankan ke HP (USB debugging aktif):

```powershell
flutter run -d <deviceId>
```

APK permanen untuk dipasang di HP:

```powershell
flutter build apk --release
```

Hasil: `build\app\outputs\flutter-apk\app-release.apk` — kirim ke HP dan
install. Catatan: kredensial disimpan polos di SharedPreferences perangkat —
wajar untuk perangkat pribadi, jangan dipakai di HP orang lain.

## Build H2O MAIL / WCA MAIL (Android)

Build Android DEFAULT-nya H2O Mail (server mail.h2olaundry.com):

```powershell
flutter build apk --release --dart-define=BRAND=h2o
```

Nama launcher: `android/app/src/main/AndroidManifest.xml` ->
`android:label="H2O Mail"`.

Varian WCA Mail (server terkunci ke mail.worldcruiseacademy.co.id):
`--dart-define=BRAND=wca` dan ganti label menjadi `android:label="WCA Mail"`.

Catatan build: aktifkan `isCoreLibraryDesugaringEnabled = true` +
`coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")` di
`android/app/build.gradle.kts` (dibutuhkan plugin notifikasi), dan izin
INTERNET + POST_NOTIFICATIONS di manifest.

Tanpa `--dart-define`, build menghasilkan H2O Mail seperti biasa. Web build
tidak butuh penanda — branding web mengikuti hostname secara runtime.
Catatan: kedua varian memakai applicationId yang sama, jadi satu HP hanya
bisa memasang salah satu; kalau butuh keduanya terpasang bersamaan, tambahkan
product flavors di build.gradle (sesi terpisah).

## Brand per hostname

Satu build web melayani beberapa merek; `lib/util/brand.dart` (`_brands`) +
skrip di `web/index.html` memilih nama, warna, ikon PWA dan logo tanda tangan
dari hostname, dan nama pengirim per akun dari domain e-mailnya
(`Brand.defFor`).

| Hostname | Merek | Server |
|---|---|---|
| webmail.worldcruiseacademy.co.id | WCA Mail | mail.worldcruiseacademy.co.id |
| webmail.westlakeresortjogja.com | Westlake Mail | mail.worldcruiseacademy.co.id |
| webmail.aveonhoteljogja.com | Aveon Mail | mail.worldcruiseacademy.co.id |
| webmail.klubbungaresort.com | Klub Bunga Mail | mail.worldcruiseacademy.co.id |
| webmail.moschahotelsurabaya.com | Moscha Mail | mail.worldcruiseacademy.co.id |
| webmail.mayaresortsubud.com | Maya Resort Mail | mail.h2olaundry.com |
| lainnya | H2O Mail | mail.h2olaundry.com |

Logo Westlake (`assets/westlake_logo_160.png`, `web/icons/westlake-*.png`)
= logo resmi The Westlake (bulat, cincin emas); ikon = logo di atas putih.
Logo Aveon (`assets/aveon_logo_160.png`, `web/icons/aveon-*.png`) = logo resmi
Aveon Hotel (emas/perak di atas hitam).
Logo Klub Bunga (`assets/klubbunga_logo_160.png`, `web/icons/klubbunga-*.png`)
= logo resmi Klub Bunga Butik Resort (dari klien, tanpa strip bunga bawah),
di atas putih. Ikon PWA maskable terpisah (`klubbunga-512-maskable.png`,
logo 66% lebar) karena logonya lebar: launcher Android memotong ke lingkaran
80%; brand lain tanpa `mask` memakai p512 seperti biasa.
Logo Moscha (`assets/moscha_logo_160.png`, `web/icons/moscha-*.png`) = logo resmi
Moscha Hotel (dari klien: kotak navy #203245, tanda M + MOSCHA HOTEL emas); sumbernya
hanya 168 px, jadi ikon 512 sedikit lembut: ganti dengan file lebih besar bila ada.

## Arsitektur

- `lib/jmap/jmap_client.dart` — klien JMAP (session, Mailbox/get, Email/query,
  Email/get, Email/set, EmailSubmission/set, Identity/get). Basic auth via
  HTTPS; kredensial hanya disimpan di memori (tidak ada localStorage).
- `lib/screens/` — login, home (3-panel responsif), pembaca pesan, compose.
- `lib/widgets/html_view.dart` — render HTML email dalam iframe `sandbox`
  (script diblokir) via `dart:ui_web` platform view. **Web-only**; untuk build
  Android/iOS nanti perlu pengganti berbasis WebView.

## Roadmap

- Push/refresh otomatis (JMAP EventSource / polling `Email/changes`).
- Kirim lampiran (blob upload) & HTML compose.
- Multi-akun + "remember me" (simpan kredensial terenkripsi).
- Versi Android/iOS (ganti html_view dengan webview_flutter).

## Password berubah di tempat lain (2026-12-16)

Login tersimpan per perangkat. Kalau password diganti (mis. admin mengganti password akun hotel setelah spam 12 Des),
auto-login di HP lama ditolak server (401). Sekarang kolom password dikosongkan dan pesannya "Password untuk <email>
sudah berubah. Masukkan password baru." (bukan "email atau password salah" dengan password lama masih di kotak);
pindah akun di menu juga bilang "sudah berubah" + tombol Masuk ulang. Password yang DIKETIK lalu ditolak tetap
"email atau password salah" + petunjuk huruf kecil, tanpa spasi. Test: `flutter test test/login_saved_password_test.dart`.
Mata di kolom password (2026-12-16, user: "add eyes on webmail browser so we know what we are pasting"):
`login-eye` (Lihat / Sembunyikan password); kolom email dan password tanpa autocorrect / saran keyboard (HP
mengubah "hrm" jadi "Hrm"). Test yang sama (3 test).

## Tampilan baru ala Gmail + mode terang / gelap (2026-12-20)

User: "i want to create much better look on my email. like google" (pratinjau `preview/gmail-look.html`), lalu "build,
add dark and light mode".
- `lib/util/look.dart`: `ThemeController` (Terang / Gelap / Sistem, disimpan di perangkat, kunci `themeMode`) dan
  `MailLook` (warna latar halaman #f6f8fc, kartu putih, baris sudah dibaca, garis; versi gelap #1b1c1f / #26272b).
  Warna aksen tetap per merek (`Brand.seed`). Tombol bulan / matahari di bar atas (komputer), pilihan Terang / Gelap /
  Sistem di menu samping (HP) dan di menu akun.
- Komputer (lebar >= 900): bar atas (menu, logo + nama merek, kotak "Cari email", mode, muat ulang, akun), tombol
  Tulis, daftar folder dengan pil terpilih (menu bisa dilipat jadi ikon), kartu bulat berisi daftar satu baris per
  email (bintang, pengirim, subjek – cuplikan, lampiran, jam; arahkan mouse = Arsipkan / Hapus / Tandai dibaca) atau
  email yang dibuka. Tulis / Balas / Teruskan = jendela kecil di kanan bawah (`ComposeScreen.onClose`).
- HP: kotak cari berisi menu + avatar, baris dengan avatar berwarna, tombol Tulis yang mengecil saat di-scroll.
- Baru: bintang (`$flagged`, folder "Berbintang" = semua email berbintang kecuali Sampah / Spam), Arsipkan (hanya bila
  server punya folder Arsip), Teruskan (teks asli dikutip; lampiran tidak ikut), Urungkan setelah hapus / arsip
  (`setMailboxIds`), nama folder standar dalam Bahasa Indonesia (Kotak Masuk, Draf, Terkirim, Arsip, Spam, Sampah).
- Tidak dibuat (ada di pratinjau): tab Utama / Siswa / Promosi, Ditunda, label, centang banyak email.
- Test: `flutter test` (test/new_look_test.dart + login). Dicek di build web dengan server JMAP tiruan (Playwright):
  terang, gelap, HP, membaca, Teruskan, Berbintang. Belum dicek di server Stalwart asli / HP sungguhan.

## 2FA (verifikasi dua langkah) + login token (2026-12-20)

User (429 di login, lalu): "much better use 2FA than this methods", "Add 2FA".
- Server Stalwart versi baru punya halaman masuk sendiri (`/login`) yang memanggil `POST /api/auth`
  (`{type:"authCode", accountName, accountSecret, clientId, redirectUri, codeChallenge(S256), mfaToken?}` ->
  `authenticated` + `client_code` | `mfaRequired` | `failure`). `JmapClient.signIn` melakukan hal yang sama, lalu
  menukar `client_code` di `/auth/token` (PKCE, client_id `webmail`, redirect = origin webmail / `stalwart://auth`
  di Android) dengan access + refresh token. Semua request JMAP memakai `Bearer`; token diperbarui sendiri
  (60 detik sebelum habis, sekali coba ulang saat 401). CORS `/api/auth` dan `/auth/token` sudah terbuka.
- Login: akun dengan 2FA -> kotak "Kode 2FA" (6 angka dari aplikasi authenticator) + Verifikasi / Batal.
- Yang disimpan di perangkat sekarang refresh token, bukan password (`SavedAccount.refreshToken`); token yang
  diputar server disimpan lagi (`AccountsStore.updateToken`). Akun lama dengan password tersimpan tetap masuk.
- Fallback: server tanpa `/api/auth`, atau yang menolak client `webmail` tanpa kode, tetap memakai password per
  request seperti dulu (akun tanpa 2FA tidak terkunci karena ini).
- Lampiran pada login token: diunduh dengan token lalu disimpan lewat browser (`util/save_file_web.dart`); di app
  Android dibuka di webview dengan header login (belum dicek di HP).
- Polling email baru berhenti saat server menolak password / token (dulu mencoba tiap menit = IP diblokir, 429).
- Test: `flutter test test/two_factor_test.dart`. Dicek di build web dengan server tiruan. Belum dicek di Stalwart
  asli: client_id `webmail` tanpa registrasi diasumsikan diterima (seperti klien OAuth lain).
- 2026-12-20 live: login + new look work on mail.worldcruiseacademy.co.id. A phone's Chrome still ran a very old
  cached copy (no eye) that auto-logged in with the old password and got the phone's network banned; fix = the
  sliders icon left of the address -> Cookies and site data -> delete, reload (on an allowed network).
