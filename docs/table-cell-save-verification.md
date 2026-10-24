# Verifikasi sel tabel saat save

Tanggal: 2026-10-24. Branch: `prompt-2/2-sel-tabel-save`.
Base: `2d60e5e`, sudah mencakup commit performa `6593fbd` setelah `19cce68`.
Implementasi dikerjakan di `.worktrees/prompt-2-2`.

## Investigasi dan mekanisme

`MarkdownDocument` adalah value-type `FileDocument`; `fileWrapper(configuration:)`
menulis `text` pada snapshot yang diberikan SwiftUI. Dokumentasi Apple menyatakan
serialisasi ini berjalan di background. Mengakses atau mengakhiri field editor dari
`fileWrapper` terlalu terlambat dan tidak aman untuk AppKit. API publik FileDocument
juga tidak memberikan hook sebelum pengambilan snapshot untuk semua jalur save,
autosave, dan close. Urutan internal SwiftUI terhadap `NSDocument.save`/close serta
apakah menu Cmd-S mengakhiri field editor belum diuji pada app hidup; implementasi
ini tidak bergantung pada urutan tersebut.

Referensi: [Apple: FileDocument.fileWrapper(configuration:)](https://developer.apple.com/documentation/swiftui/filedocument/filewrapper(configuration:)).

Hook yang dipilih adalah `controlTextDidChange`: isi sel diserialisasi menggunakan
`MarkdownTable.serialized()` yang sudah ada, lalu hanya rentang tabel pada sumber
diganti dan binding dokumen diperbarui secara sinkron. Snapshot setelah callback
ini sudah mengandung teks terbaru, sekalipun field editor masih aktif. Perubahan
binding merupakan mekanisme dirty milik DocumentGroup; tidak ada penghitungan dirty
manual tambahan yang berisiko menggandakan change count.

Parsing, render, dan pembaruan text storage ditunda sampai sesi edit berakhir.
Tidak ada timer debounce atau flush bergantung pada fokus saat save. Satu Undo
sumber didaftarkan pada perubahan pertama sesi, kemudian ketikan berikutnya
memperbarui rentang tabel yang sama. Native field-editor undo tetap dipertahankan.
Render yang tertunda juga mencegah perubahan URL saat save pertama mereset caret.
Callback tanpa perubahan isi tidak membuat Undo tambahan. Aksi struktural tabel,
perintah yang mengubah sumber, Undo/Redo, dan pelepasan editor dari window
menyelesaikan sesi edit sebelum memakai rentang sumber terbaru.

## File yang diubah

- `Sources/Tulis/MarkdownTableAttachment.swift`: callback perubahan sel, publikasi
  model tanpa rebuild, penyelesaian sesi, dan pemeriksaan perubahan semantik.
- `Sources/Tulis/MarkdownEditor.swift`: publikasi binding tanpa render per ketikan,
  pengelolaan rentang/revisi dan Undo sesi, penundaan render, komentar investigasi.
- `Tests/TulisTests/TableCellSaveTests.swift`: tujuh tes baru di bawah.
- `Tests/TulisTests/EditorReviewRegressionTests.swift`: grup Undo eksplisit pada tes
  Tab dimulai sebelum mengetik karena sumber sekarang berubah saat mengetik.
- Dokumen verifikasi ini.

Tidak mengubah TextStorageDiff, TulisCore, encoding, alur IME, atau DocumentGroup.
Tidak menambahkan dependensi.

## Tes otomatis

Tes memakai NSTextField dan field editor AppKit yang aktif; `insertText` mengirim
notifikasi native. Tidak memanggil `controlTextDidEndEditing` secara manual.

- `activeCellPublishesBeforeSaveAndEscapesPipe`: snapshot MarkdownDocument dan
  binding berisi teks terbaru dengan `\\|`; field editor, selection/caret, dan
  attributed text storage tetap sama, termasuk setelah perubahan URL dokumen.
- `firstKeystrokeChangesDocumentBeforeEndEditing`: setter binding terpanggil sejak
  perubahan pertama; snapshot berikutnya memuat teks berikutnya saat sel aktif.
- `repeatedSavesStillHaveOneDocumentUndoPerCellSession`: beberapa snapshot dan
  ketikan tetap satu Undo dokumen; Redo mengembalikan hasil terakhir.
- `subsequentCellSessionUsesCurrentSourceRangeAndOwnUndo`: rentang berubah panjang,
  teks setelah tabel tetap utuh, dua sesi dapat dibatalkan terpisah.
- `menuCommandDuringCellEditKeepsSourceAndProjectionConsistent`: perintah Heading 1
  di antara dua perubahan sel tidak merusak tabel dan proyeksi ikut diperbarui.
- `detachingAndReattachingEditorDoesNotFreezeRendering`: sesi aktif diselesaikan
  saat editor dilepas sehingga render dan perintah berikutnya tetap berfungsi.
- `undoDuringCellEditRestoresSourceFocusAndCaret`: Undo saat sel aktif memulihkan
  sumber, fokus field editor, dan posisi caret; ketikan berikutnya masuk di posisi
  yang benar.

`./scripts/test.sh`: **lulus**, 70 tes Tulis dalam 13 suite dan 79 tes TulisCore
(149 tes total). Tes Tab native yang sudah ada juga lulus.

`./scripts/bundle.sh`: **lulus** dan menghasilkan `build/Tulis.app`.
`codesign --verify --strict build/Tulis.app`: **lulus** (exit 0).
`git diff --check`: **bersih**.

Tes snapshot memeriksa nilai dokumen yang akan diserialisasi, bukan membuka menu
Save atau menunggu autosave macOS. Indikasi dirty diuji sebagai pembaruan binding;
indikator jendela SwiftUI dan prompt close belum diuji lewat UI.

## Verifikasi manual pada app hasil bundle

Status: **belum dijalankan**; hasil otomatis tidak dianggap sebagai bukti UI.

1. Salin `docs/fixtures/priority-1.md` ke lokasi sementara. Buka salinan dengan
   `build/Tulis.app` dari worktree ini.
2. Ketik teks unik beserta `|` di sel tabel tanpa keluar dari sel. Periksa indikator
   dokumen berubah, tekan Cmd-S, lalu lanjut mengetik untuk memeriksa caret/fokus.
3. Simpan lagi, tutup, dan buka salinan tersebut. Pastikan isi terbaru ada dan
   sumber Markdown mengandung pipe yang di-escape.
4. Ulangi dengan teks unik lain, lalu langsung tutup window tanpa Cmd-S. Pastikan
   teks tersimpan atau dialog simpan muncul; pilih Save, lalu buka kembali.
5. Ulangi dengan menunggu autosave saat sel masih aktif. Periksa isi file/versi
   terbaru. Periksa Undo/Redo setelah sesi edit sel selesai.
6. Tekan Cmd-Z saat sel masih aktif. Pastikan fokus dan caret tetap di sel, lalu
   lanjutkan mengetik untuk memeriksa posisi pemulihan secara visual.

## Penyimpangan dan batas bukti

Mekanisme menggunakan publikasi sumber langsung tanpa parsing/render per ketikan,
bukan debounce atau intersepsi save. Ini mengikuti kebebasan mekanisme pada brief;
commit penuh disertai render per ketikan tidak digunakan. Verifikasi manual dan
pengukuran ulang latency dokumen besar belum dijalankan. Worktree dipertahankan;
tidak merge atau push.
