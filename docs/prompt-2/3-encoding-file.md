# Encoding file terdeteksi dan dipertahankan

> Run with: `/quick-change` — satu area (pembacaan/penulisan dokumen) plus helper murni yang mudah dites.

## Workspace
Kerjakan semuanya di git worktree, jangan di checkout utama.
- Branch: `prompt-2/3-encoding-file`
- Base: `main`. Base ini harus sudah memuat commit performa (Stage 0 + diff v4) setelah `19cce68`.
  Kalau checkout utama masih menampilkan `Sources/Tulis/TextStorageDiff.swift` sebagai modified
  di `git status --short`, berhenti dan laporkan.
- Setup, dari root repo:
  ```sh
  grep -qxF '.worktrees/' "$(git rev-parse --git-common-dir)/info/exclude" || echo '.worktrees/' >> "$(git rev-parse --git-common-dir)/info/exclude"
  git worktree add .worktrees/prompt-2-3 -b prompt-2/3-encoding-file main
  ```
  Lalu bekerja di dalam `.worktrees/prompt-2-3`. Tidak ada file `.env`.
- Kalau sudah selesai: commit di branch ini. Jangan merge, push, atau menghapus worktree.

## Goal
Tulis membuka file `.md`/`.txt` dalam encoding apa pun yang terdeteksi tanpa mengganti byte secara
diam-diam. File yang dibuka lalu disimpan tanpa diedit harus identik byte-per-byte. File yang diedit
disimpan kembali dalam encoding dan BOM aslinya.

## Context
- Project: aplikasi macOS native "Tulis", editor Markdown. Swift Package (swift-tools 6.0,
  macOS 14+), target `Tulis` (app) dan `TulisCore` (logika murni), test Swift Testing.
- Relevant files:
  - `Sources/Tulis/MarkdownDocument.swift`:
    - `FileDocument` membaca dengan `String(decoding: data, as: UTF8.self)` (baris 22). Cara ini mengganti byte invalid dengan U+FFFD dan menyimpan BOM UTF-8 sebagai karakter U+FEFF di teks.
    - Penulisan memakai `Data(text.utf8)` (baris 26).
    - Tipe yang bisa dibaca dan ditulis: `.markdown` (`net.daringfireball.markdown`) dan `.plainText`.
  - `Sources/TulisCore/MarkdownAssetStore.swift`: contoh helper murni di `TulisCore` beserta testnya di `Tests/TulisCoreTests/MarkdownAssetStoreTests.swift`. Ikuti pola ini.
- Background: sudah dibuktikan bahwa byte Latin-1 `63 61 66 E9` (`café`) terbaca sebagai `caf�` dan
  tersimpan sebagai `63 61 66 EF BF BD`. Kerusakan ini terjadi diam-diam, tanpa error.

## Design
Sudah disetujui user. Anggap ini brief final, jangan dibahas ulang.
- Pendekatan yang dipilih:
  - Buat helper murni di `TulisCore`, misalnya `TextFileEncoding`, dengan dua operasi: `decode(Data) -> (text, info)` dan `encode(text, info) -> Data`. `MarkdownDocument` menyimpan `info` (encoding + ada/tidaknya BOM) sebagai properti, lalu memakainya di `fileWrapper`.
  - Urutan deteksi:
    1. BOM: UTF-8 `EF BB BF`, UTF-16 LE/BE, UTF-32 LE/BE.
    2. UTF-8 strict (gagal kalau ada byte invalid).
    3. Deteksi bawaan Foundation (`NSString.stringEncoding(for:encodingOptions:convertedString:usedLossyConversion:)` dengan lossy dimatikan), misalnya Windows-1252/MacRoman.
    4. Fallback akhir ISO Latin-1, yang memetakan setiap byte sehingga round-trip selalu lossless.
  - Setiap kandidat dari langkah 3 hanya diterima kalau `encode(decode(data))` menghasilkan byte yang **sama persis**. Kalau tidak, lanjut ke kandidat berikutnya.
  - BOM tidak masuk ke teks editor. BOM ditambahkan kembali saat menulis.
  - Saat menyimpan: kalau teks bisa di-encode lossless ke encoding aslinya, pakai encoding itu. Kalau tidak (misalnya emoji di file Latin-1), simpan sebagai **UTF-8 tanpa BOM**, dan simpan-simpan berikutnya memakai UTF-8.
  - Dokumen baru dan file kosong: UTF-8 tanpa BOM.
- Rejected: menolak membuka file non-UTF-8. User memilih file tetap bisa dibuka.

## Requirements
1. Helper `TextFileEncoding` (nama boleh lain) di `Sources/TulisCore/`, publik seperlunya untuk dipakai target `Tulis`, tanpa dependensi AppKit/SwiftUI.
2. Round-trip byte-identik tanpa edit untuk:
   - UTF-8 tanpa BOM;
   - UTF-8 dengan BOM;
   - UTF-16 LE dengan BOM;
   - UTF-16 BE dengan BOM;
   - Windows-1252/Latin-1 (`63 61 66 E9`);
   - byte acak yang bukan UTF-8 valid;
   - file berisi CRLF;
   - file kosong.
3. Teks hasil decode tidak pernah mengandung U+FFFD kecuali byte aslinya memang memuat U+FFFD yang valid, dan tidak pernah diawali U+FEFF yang berasal dari BOM.
4. `MarkdownDocument.init(configuration:)` dan `fileWrapper(configuration:)` memakai helper ini dan
   menyimpan info encoding. `init(text:)` (dokumen baru) memakai UTF-8 tanpa BOM.
5. Saat menyimpan teks yang tidak bisa di-encode ke encoding asli, hasilnya UTF-8 tanpa BOM yang
   valid dan memuat teks lengkap. Info dokumen berganti ke UTF-8.
6. Test di `Tests/TulisCoreTests/` (file baru, misalnya `TextFileEncodingTests.swift`) untuk setiap kasus Requirement 2, 3, dan 5, plus edit kecil pada file Latin-1 yang tetap tersimpan sebagai Latin-1.

## Constraints / Out of scope
- Jangan menambah UI untuk memilih atau menampilkan encoding. Tidak ada alert.
- Jangan mengubah editor, `TextStorageDiff.swift`, tabel, atau IME.
- Jangan mengubah daftar UTType yang bisa dibaca/ditulis.
- Jangan menambah dependensi.

## Acceptance criteria
- [ ] Semua test Requirement 6 lulus.
- [ ] Seluruh suite `./scripts/test.sh` lulus.
- [ ] `./scripts/bundle.sh` berhasil.
- [ ] `git diff --check` bersih.

## Verify
```sh
./scripts/test.sh --filter TextFileEncoding
./scripts/test.sh
./scripts/bundle.sh
git diff --check
```

## Laporan akhir (untuk reviewer)
Laporkan: nama branch dan SHA commit, file yang diubah dan ditambah, urutan deteksi final (kalau
menyimpang dari Design, sertakan alasannya), daftar test, ringkasan output test, dan penyimpangan apa
pun dari prompt ini.

## Assumptions
- `FileDocument.ReadConfiguration` tidak bisa dibuat di test, jadi pengujian difokuskan pada helper
  murni. `MarkdownDocument` cukup menjadi pembungkus tipis.
- Deteksi Foundation bisa salah menebak antara encoding 8-bit yang mirip. Itu bisa diterima selama
  round-trip tetap byte-identik.
