# Sel tabel tidak kehilangan ketikan saat save/close

> Run with: sesi biasa — perlu investigasi perilaku save SwiftUI `DocumentGroup` sebelum memilih mekanisme, tapi areanya sempit (tabel + coordinator).

## Workspace
Kerjakan semuanya di git worktree, jangan di checkout utama.
- Branch: `prompt-2/2-sel-tabel-save`
- Base: `main`. Base ini harus sudah memuat commit performa (Stage 0 + diff v4) setelah `19cce68`.
  Kalau checkout utama masih menampilkan `Sources/Tulis/TextStorageDiff.swift` sebagai modified
  di `git status --short`, berhenti dan laporkan.
- Setup, dari root repo:
  ```sh
  grep -qxF '.worktrees/' "$(git rev-parse --git-common-dir)/info/exclude" || echo '.worktrees/' >> "$(git rev-parse --git-common-dir)/info/exclude"
  git worktree add .worktrees/prompt-2-2 -b prompt-2/2-sel-tabel-save main
  ```
  Lalu bekerja di dalam `.worktrees/prompt-2-2`. Tidak ada file `.env`.
- Kalau sudah selesai: commit di branch ini. Jangan merge, push, atau menghapus worktree.

## Goal
Teks yang sedang diketik di sel tabel (field editor masih aktif) selalu masuk ke Markdown dan ikut
tersimpan saat Cmd-S, saat window ditutup, dan saat autosave. Dokumen juga ditandai berubah sejak
ketikan pertama di sel.

## Context
- Project: aplikasi macOS native "Tulis", editor Markdown mirip Typora. Swift Package
  (swift-tools 6.0, macOS 14+), SwiftUI `DocumentGroup` + AppKit `NSTextView` di atas TextKit 2,
  test Swift Testing.
- Relevant files:
  - `Sources/Tulis/MarkdownTableAttachment.swift`:
    - Grid tabel berisi `NSTextField` per sel.
    - Isi sel baru masuk ke model **hanya** di `controlTextDidEndEditing` (~baris 400) → `commit(updated)` → `MarkdownTableSession.commit` (~185) → `onReplaceSource`.
    - Tidak ada `controlTextDidChange`.
    - `MarkdownTableSession.update` (~167) mempertahankan kontrol live kalau isi sel tidak berubah.
  - `Sources/Tulis/MarkdownEditor.swift`:
    - `Coordinator.replaceSource(_:_:expectedRevision:)` (~397) menerapkan edit tabel ke sumber.
    - `commit(_:selection:)` (~598) menulis binding `text.wrappedValue`.
    - `importImage` (~531) sudah memberi contoh cara mendapatkan `NSDocument` lewat `NSDocumentController.shared.document(for: window)`.
  - `Sources/Tulis/MarkdownDocument.swift`: `FileDocument`. `fileWrapper` (~baris 25) menulis `text` apa adanya.
  - `Sources/Tulis/TulisApp.swift`: `DocumentGroup(newDocument: MarkdownDocument())` mengikat `file.$document.text` ke editor.
  - `Tests/TulisTests/EditorAcceptanceGapTests.swift` dan `Tests/TulisTests/IncrementalRenderTests.swift`: contoh harness editor dengan tabel (`MarkdownTableAttachment`, `TableCellFocusToken`). Ikuti polanya.
- Background: risikonya ditemukan lewat review kode, belum direproduksi di app hidup.
  - Selama user mengetik di sel, sumber Markdown dan binding dokumen belum berubah.
  - Akibatnya dokumen tidak dirty: menutup window bisa tidak memunculkan prompt simpan.
  - Kalau save terjadi sebelum field editor berakhir, `fileWrapper` menulis isi lama.

## Design
Sudah disetujui user. Anggap ini brief final, jangan dibahas ulang.
- Pendekatan: mekanisme diserahkan ke agent, dengan syarat semua Requirement terpenuhi. Mulai
  dengan investigasi singkat:
  - kapan SwiftUI `DocumentGroup` mengambil snapshot `MarkdownDocument`/memanggil `fileWrapper`, dibanding `NSDocument.save`/`autosave`/`close`;
  - apakah field editor sel berakhir dengan sendirinya pada momen-momen itu.

  Kandidat yang boleh dipakai:
  - flush edit sel aktif (`window.makeFirstResponder`, `NSWindow.endEditing(for:)`, atau commit eksplisit dari sesi tabel) sebelum save/close;
  - menandai dokumen dirty saat ketikan pertama di sel (mis. `controlTextDidChange` → `NSDocument.updateChangeCount(.changeDone)` atau mekanisme setara);
  - commit ke sumber yang di-debounce.
- Rejected: commit penuh ke sumber + render ulang seluruh dokumen **di setiap ketikan sel**. Biayanya ~141 ms per ketikan pada dokumen besar (lihat `docs/perf-baseline.md`), dan fokus/caret sel berisiko hilang.

## Requirements
1. Saat field editor sel masih aktif dan user menekan Cmd-S, file yang tertulis memuat teks sel terbaru, dengan pipe di-escape seperti `MarkdownTable.serialized()` sekarang.
2. Menutup window/dokumen saat sel masih aktif tidak kehilangan teks itu: tersimpan, atau dokumen dianggap dirty sehingga muncul prompt simpan.
3. Autosave versi macOS juga memuat teks sel terbaru.
4. Dokumen menjadi dirty sejak ketikan pertama di sel, sebelum sel kehilangan fokus.
5. Setelah flush, fokus dan caret sel tetap di sel yang sama bila window masih terbuka, dan edit
   sel tetap satu langkah Undo per sesi edit sel, seperti sekarang.
6. Test otomatis di `Tests/TulisTests/`:
   - flush sebelum save menghasilkan sumber/binding dengan teks sel terbaru, tanpa harus `controlTextDidEndEditing` dipicu manual oleh test;
   - indikasi dirty muncul setelah ketikan pertama di sel;
   - teks sel dengan `|` tetap ter-escape benar.
   Test boleh memanggil titik hook yang sama yang dipakai jalur save/close.
7. Catat hasil investigasi (kapan snapshot diambil, hook yang dipilih) dalam komentar singkat di
   kode, di tempat hook dipasang.

## Constraints / Out of scope
- Jangan mengubah `TextStorageDiff.swift`, `TulisCore` (kecuali `MarkdownTable` memang perlu), encoding file, atau alur IME.
- Jangan mengganti `DocumentGroup`/`FileDocument` dengan `NSDocument` kustom kecuali investigasi membuktikan tidak ada jalan lain. Kalau memang begitu, **berhenti dan laporkan** sebelum mengerjakannya.
- Jangan menambah dependensi.

## Acceptance criteria
- [ ] Test Requirement 6 ada dan lulus.
- [ ] Seluruh suite `./scripts/test.sh` lulus.
- [ ] `./scripts/bundle.sh` berhasil dan `codesign --verify --strict build/Tulis.app` lolos.
- [ ] Laporan memuat langkah verifikasi manual di app hasil `./scripts/bundle.sh`, dan hasilnya kalau sempat dijalankan. Langkahnya: buka `docs/fixtures/priority-1.md` (salinan), ketik di sel tanpa keluar sel, Cmd-S, tutup, buka lagi → teks ada. Ulangi dengan langsung menutup window.
- [ ] `git diff --check` bersih.

## Verify
```sh
./scripts/test.sh
./scripts/bundle.sh && codesign --verify --strict build/Tulis.app
git diff --check
```

## Laporan akhir (untuk reviewer)
Laporkan: nama branch dan SHA commit, hasil investigasi snapshot/save, mekanisme yang dipilih
beserta alasannya, file yang diubah, nama test baru, ringkasan output test, hasil (atau status
belum-dijalankan) verifikasi manual, dan penyimpangan apa pun dari prompt ini.

## Assumptions
- Belum dipastikan apakah AppKit sudah mengakhiri field editor sendiri saat Cmd-S lewat menu.
  Kalau investigasi membuktikan Requirement 1 sudah terpenuhi tanpa perubahan, buktikan dengan test
  dan kerjakan sisanya (dirty, close, autosave).
