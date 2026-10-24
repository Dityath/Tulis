# IME aman saat komposisi

> Run with: `/quick-change` — satu area (`Coordinator` di editor), bug sudah terdiagnosis, dan perbaikannya kecil plus test regresi.

## Workspace
Kerjakan semuanya di git worktree, jangan di checkout utama.
- Branch: `prompt-2/1-ime-komposisi`
- Base: `main`. Base ini harus sudah memuat commit performa (Stage 0 + diff v4) setelah `19cce68`.
  Kalau `git -C <repo> status --short` di checkout utama masih menampilkan
  `Sources/Tulis/TextStorageDiff.swift` sebagai modified, berhenti dan laporkan.
- Setup, dari root repo:
  ```sh
  grep -qxF '.worktrees/' "$(git rev-parse --git-common-dir)/info/exclude" || echo '.worktrees/' >> "$(git rev-parse --git-common-dir)/info/exclude"
  git worktree add .worktrees/prompt-2-1 -b prompt-2/1-ime-komposisi main
  ```
  Lalu bekerja di dalam `.worktrees/prompt-2-1`. Swift Package mengunduh dependensi sendiri saat
  build pertama. Tidak ada file `.env`.
- Kalau sudah selesai: commit di branch ini. Jangan merge, push, atau menghapus worktree.

## Goal
Selama komposisi IME aktif (marked text), tidak ada jalur lain yang boleh mengubah sumber Markdown.
Teks komposisi harus selalu di-commit di posisi tempat komposisi itu dimulai.

## Context
- Project: aplikasi macOS native "Tulis", editor Markdown mirip Typora. Swift Package
  (swift-tools 6.0, macOS 14+), SwiftUI `DocumentGroup` + AppKit `NSTextView` di atas TextKit 2,
  parser `swift-markdown`, test Swift Testing.
- Model: string Markdown adalah sumber kebenaran. `NSTextView` hanya menampilkan proyeksi. Edit
  dikirim sebagai `TextEdit`/`EditTransaction` dalam `NSRange` UTF-16.
- Relevant files:
  - `Sources/Tulis/MarkdownEditor.swift`: `Coordinator`. Bagian yang terkait:
    - `beginMarkedText` (~baris 315) menyimpan `markedSourceRange`.
    - `commitMarkedText` (~baris 322) memakai range itu lagi.
    - `refresh()` (~baris 160) langsung return saat `isComposing`.
    - Jalur edit lain: `perform(_:)` (~517, menu Format/Paragraph dan shortcut), `replaceSource(_:_:expectedRevision:)` (~397, checkbox task dan edit tabel), `importImage` (~524), `restore` (~612, Undo/Redo), `synchronize(source:documentURL:)` (~139, penggantian dokumen dari SwiftUI), dan `apply`/`commit` (~582–610).
  - `Sources/Tulis/EditorTextView.swift`: override `setMarkedText`, `unmarkText`, `insertText`,
    `cancelOperation` (~baris 80–160) yang memanggil handler `beginMarkedText`, `commitMarkedText`,
    dan `cancelMarkedText`.
  - `Tests/TulisTests/EditorNativeAcceptanceTests.swift`: harness `NativeEditorHarness` dan test IME
    yang sudah ada (~baris 278–310). Ikuti pola ini.
- Background: bug ini sudah direproduksi dengan test sementara.
  - Sumber `hello world`, caret di display offset 6.
  - `view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))`.
  - `coordinator.perform(.heading(1))`, lalu `view.unmarkText()`.
  - Hasilnya sumber `# hellかなo world`. Seharusnya tidak ada heading, karena perintahnya ditolak, dan sumbernya `hello かなworld`.
  - Selama komposisi, tampilan juga tidak sinkron dengan sumber, karena `refresh()` diblok.
  - Varian lain: `coordinator.synchronize(source: "XYZ", documentURL: nil)` di tengah komposisi membuat teks komposisi hilang dan tampilan tetap `hello world`.

## Design
Sudah disetujui user. Anggap ini brief final, jangan dibahas ulang.
- Pendekatan yang dipilih:
  - Saat komposisi aktif, semua perintah yang mengubah sumber dari luar alur IME **ditolak** (no-op; boleh `NSSound.beep()`). Ini mencakup menu/shortcut format, toggle checkbox task, edit tabel, dan impor gambar (paste/drop). Komposisi berjalan terus tanpa gangguan.
  - Penggantian dokumen dari luar (`synchronize` dengan sumber berbeda) di tengah komposisi: **batalkan komposisi dulu** (state marked dibersihkan di coordinator dan di `EditorTextView`), baru terapkan sumber baru dan render. Teks komposisi boleh hilang. Sumber, tampilan, dan state IME harus konsisten.
  - Undo/Redo di tengah komposisi sudah konsisten (komposisi hilang, sumber dan tampilan sama). Pertahankan perilaku itu dan kunci dengan test.
- Rejected: meng-commit komposisi otomatis sebelum perintah dijalankan. Alasannya, cara ini mengubah state IME user tanpa diminta, dan range-nya tetap harus dipetakan ulang.

## Requirements
1. Selama `isComposing`/`markedSourceRange != nil`, panggilan berikut tidak boleh mengubah `Coordinator.source`, binding `text`, atau undo stack: `perform(_:)`, `replaceSource(...)`, dan `importImage(...)`, termasuk jalur pending import.
2. Setelah perintah ditolak, `unmarkText()` meng-commit teks komposisi di posisi awal komposisi, dan hasilnya satu langkah Undo seperti sekarang.
3. `synchronize(source:documentURL:)` dengan sumber berbeda saat komposisi aktif membatalkan komposisi, lalu menerapkan sumber baru. Setelah itu `view.string` sama dengan proyeksi sumber baru, `hasMarkedText()` false, dan ketikan berikutnya masuk dengan benar.
4. Penolakan diletakkan di satu titik pusat (misalnya `apply`/`commit` atau sebuah guard bersama) bila memungkinkan, supaya jalur edit baru tidak lolos. `commitMarkedText` sendiri tetap harus bisa meng-commit.
5. Test regresi baru di `Tests/TulisTests/` (file baru atau ditambahkan ke `EditorNativeAcceptanceTests.swift`), satu test per skenario:
   - perintah menu (`perform(.heading(1))` dan `perform(.bold)`) di tengah komposisi → sumber akhir `hello かなworld`;
   - toggle task di tengah komposisi (sumber berisi `- [ ] task`) → marker checkbox tidak berubah, komposisi ter-commit di posisi yang benar;
   - edit tabel lewat `replaceSource` di tengah komposisi → ditolak;
   - `synchronize` dengan sumber baru di tengah komposisi → sumber dan tampilan konsisten, tidak ada marked text;
   - Undo di tengah komposisi → sumber dan tampilan konsisten.
6. Test IME yang sudah ada tetap lulus tanpa diubah maknanya.

## Constraints / Out of scope
- Jangan mengubah `TextStorageDiff.swift`, `TulisCore`, tabel, encoding file, atau dokumen performa.
- Jangan mengubah perilaku IME normal: commit, cancel, `insertText` setelah `unmarkText`.
- Jangan menambah dependensi.

## Acceptance criteria
- [ ] Skenario `hello world` + `かな` + `perform(.heading(1))` menghasilkan sumber `hello かなworld`.
- [ ] Kelima test regresi di Requirement 5 ada dan lulus.
- [ ] Seluruh suite lulus (sebelumnya 142 test, sekarang 142 + test baru).
- [ ] `git diff --check` bersih.

## Verify
```sh
./scripts/test.sh --filter EditorNativeAcceptance
./scripts/test.sh
git diff --check
```

## Laporan akhir (untuk reviewer)
Laporkan: nama branch dan SHA commit, daftar file yang diubah, titik guard yang dipilih dan
alasannya, nama test baru, ringkasan output `./scripts/test.sh` (jumlah test dan status), serta
penyimpangan apa pun dari prompt ini.

## Assumptions
- `NSSound.beep()` saat menolak bersifat opsional. Tidak ada UI lain yang diminta.
- Pengujian IME sungguhan (input method Jepang/Cina di app hidup) tetap bagian checklist manual
  `docs/priority-1-verification.md` langkah 14, bukan bagian prompt ini.
