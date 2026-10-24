# Test diff incremental + sinkronisasi dokumen performa

> Run with: `/quick-change` — hanya menambah test dan memperbarui dokumentasi, tanpa mengubah kode produksi.

## Workspace
Kerjakan semuanya di git worktree, jangan di checkout utama.
- Branch: `prompt-2/4-test-diff-docs`
- Base: `main`. Base ini **harus** sudah memuat commit performa (Stage 0 + diff v4) setelah
  `19cce68`, karena commit itulah yang diuji di sini. Cek dengan
  `git log --oneline -3 main -- Sources/Tulis/TextStorageDiff.swift`: harus ada commit yang lebih
  baru dari `405c9e8`/`19cce68`, dan `TextStorageDiff.swift` di `main` harus memuat
  `maxDirectLineReplacement`. Kalau tidak, berhenti dan laporkan.
- Setup, dari root repo:
  ```sh
  grep -qxF '.worktrees/' "$(git rev-parse --git-common-dir)/info/exclude" || echo '.worktrees/' >> "$(git rev-parse --git-common-dir)/info/exclude"
  git worktree add .worktrees/prompt-2-4 -b prompt-2/4-test-diff-docs main
  ```
  Lalu bekerja di dalam `.worktrees/prompt-2-4`. Tidak ada file `.env`.
- Kalau sudah selesai: commit di branch ini. Jangan merge, push, atau menghapus worktree.

## Goal
`NSTextStorage.applyIncrementally(_:)` dijaga oleh test regresi langsung yang deterministik untuk
kedua jalurnya (penggantian langsung dan fallback diff baris). Dokumentasi performa juga menampilkan
angka terbaru.

## Context
- Project: aplikasi macOS native "Tulis", editor Markdown. Swift Package (swift-tools 6.0,
  macOS 14+), test Swift Testing.
- Relevant files:
  - `Sources/Tulis/TextStorageDiff.swift`: `applyIncrementally(_:)` bekerja dalam beberapa langkah.
    - Memangkas prefix/suffix UTF-16 yang sama, lalu memperluas ke batas baris.
    - Kalau jumlah baris yang berubah ≤ 64 (`maxDirectLineReplacement`), melakukan satu splice delete+insert.
    - Kalau lebih, fallback ke `CollectionDifference` per baris.
    - Terakhir, `syncAttributes` menyamakan atribut. Attachment dibandingkan berdasarkan identitas objek.
  - `Tests/TulisTests/IncrementalRenderTests.swift`: test lewat editor nyata (harness `IncrementalHarness`). Contohnya caret pindah tidak mengganti attachment, dan mengetik hanya mengedit satu baris. Ikuti pola harness ini untuk test lintas tabel, gambar, dan code block.
  - `Tests/TulisTests/RenderDiagnosticsTests.swift` (~baris 197): contoh pemanggilan `storage.applyIncrementally(rendered)` langsung.
  - `README.md` baris 54 dan `docs/feature-gaps.md` baris 81 masih menulis **206 ms** per karakter.
  - `docs/perf-baseline.md`: angka terbaru. Median ketikan **141,5 ms** setelah Stage 0 + v4, turun dari 206,0 ms (−31%). Perpindahan caret 0,5 ms.
- Background: sebuah fuzz sementara (tidak ada di repo) sudah menjalankan 20.000 edit acak, dengan nol kegagalan.
  - Potongan teksnya: `a`, `b`, `\n`, `\r\n`, `# `, `**`, `é`, `😀`, `\n\n`, `x\ny\nz\n`.
  - Setiap iterasi melakukan 0–3 replace acak. Setiap iterasi ke-50 menyisipkan 80 baris supaya jalur fallback terpakai.
  - Atribut berupa run acak `.foregroundColor`.
  - Catatan penting: `NSTextStorage.isEqual(to:)` memberi hasil **false palsu** walaupun string dan atribut sama. Bandingkan string dan atribut per run secara manual.

## Design
Sudah disetujui user. Anggap ini brief final, jangan dibahas ulang.
- Pendekatan yang dipilih:
  - Buat file test baru `Tests/TulisTests/TextStorageDiffTests.swift` (`@testable import Tulis`) berisi:
    - fuzz deterministik dengan RNG ber-seed buatan sendiri (mis. SplitMix64), supaya kegagalan bisa direproduksi;
    - test kasus tetap untuk tiap edge case.
  - Test lintas tabel, gambar, dan code block lewat harness editor, mengikuti `IncrementalRenderTests.swift`.
  - Perbarui angka di dua dokumen.
- Rejected: memakai `isEqual(to:)` pada `NSTextStorage` sebagai oracle, karena memberi false negative.

## Requirements
1. Fuzz deterministik: seed tetap, minimal 2.000 iterasi, dan selesai di bawah ~2 detik. Fuzz mencakup jalur langsung dan fallback >64 baris. Oracle-nya: string sama, dan untuk setiap indeks, kamus atribut storage sama dengan target (`NSDictionary.isEqual`, attachment dibandingkan per identitas). Kalau gagal, pesan error mencantumkan seed/iterasi serta string lama dan baru.
2. Test kasus tetap:
   - teks kosong → teks;
   - teks → kosong;
   - append di akhir tanpa newline;
   - edit yang mengubah panjang di tengah (mis. heading marker `# ` hilang);
   - CRLF;
   - emoji/surrogate pair di batas edit;
   - perubahan atribut saja (string sama);
   - paste 100 baris (fallback).
3. Identitas attachment: storage berisi beberapa `NSTextAttachment` di baris berbeda. Setelah edit di
   satu baris lain, attachment di luar area edit tetap objek yang sama (`===`). Uji untuk jalur
   langsung **dan** jalur fallback.
4. Lewat harness editor: mengetik di paragraf yang diapit tabel, gambar lokal (`docs/fixtures/sample.png` atau gambar buatan test), dan fenced code block tidak mengganti objek attachment tabel/gambar. Sumber akhir harus sesuai harapan.
5. `README.md` baris ~54 dan `docs/feature-gaps.md` baris ~81 diperbarui ke angka terbaru: median ~141,5 ms per karakter pada fixture 1.200 paragraf (turun dari 206 ms), caret 0,5 ms, dengan rujukan ke `docs/perf-baseline.md`. Item "Styling incremental" tetap belum dicentang. README dalam Bahasa Inggris, `feature-gaps.md` dalam Bahasa Indonesia, mengikuti bahasa masing-masing file.
6. Tidak ada perubahan di `Sources/`.

## Constraints / Out of scope
- Jangan mengubah kode produksi, termasuk `TextStorageDiff.swift`. Kalau ada test yang menemukan
  bug, **jangan diperbaiki**. Tandai test itu dengan `withKnownIssue` atau nonaktifkan dengan
  komentar, lalu laporkan input yang gagal secara rinci.
- Jangan mengubah `docs/perf-baseline.md` atau plafon di `LargeDocumentPerformanceTests`.

## Acceptance criteria
- [ ] `TextStorageDiffTests` lulus dan deterministik: dijalankan dua kali, hasilnya sama.
- [ ] Test Requirement 2–4 ada dan lulus.
- [ ] Seluruh suite `./scripts/test.sh` lulus.
- [ ] `git diff --stat main` hanya menampilkan `Tests/`, `README.md`, dan `docs/feature-gaps.md`.
- [ ] `grep -n "206" README.md docs/feature-gaps.md` hanya menampilkan 206 sebagai angka "sebelum", bukan angka saat ini.
- [ ] `git diff --check` bersih.

## Verify
```sh
./scripts/test.sh --filter TextStorageDiff
./scripts/test.sh --filter IncrementalRender
./scripts/test.sh
git diff --stat main
git diff --check
```

## Laporan akhir (untuk reviewer)
Laporkan: nama branch dan SHA commit, nama test baru, seed fuzz, jumlah iterasi dan durasinya,
ringkasan output test, bug yang ditemukan (kalau ada) beserta input-nya, dan penyimpangan apa pun
dari prompt ini.
