# Arsitektur editor

Tulis adalah aplikasi dokumen SwiftUI dengan editor AppKit TextKit 2. `TulisCore`
menangani analisis Markdown, pemetaan rentang, operasi edit, tabel, aset, dan encoding.
`Sources/Tulis` menangani dokumen, tampilan, interaksi native, dan menu.

## Sumber dan tampilan

String Markdown adalah sumber kebenaran. `MarkdownAnalysis` memakai swift-markdown;
`MarkdownProjection` memetakan rentang UTF-16 sumber ke tampilan. Sintaks inline
tersembunyi di luar seleksi. Attachment merupakan tampilan, bukan isi dokumen.

`EditorPresentation` membentuk attributed text. `TextStorageDiff` menerapkan perubahan
lokal dan mempertahankan attachment yang tidak berubah. `ScrollAnchor` mengompensasi
perubahan layout. Parsing/proyeksi dokumen masih menyeluruh saat edit; angka performa
historis dan metode pengukuran ada di [baseline](perf-baseline.md).

## Blok dan sel tabel

Tabel, gambar, dan kode dirender melalui attachment dengan kontrol overlay pada
`EditorTextView`. Ikon Markdown membuka sumber blok secara eksplisit; Selesai kembali
ke preview. Mode edit tetap terbuka ketika sintaks sementara tidak valid.

Klik sel tabel membuka satu `TableCellEditor` native di atas sel. Perubahan yang telah
dikomit IME langsung memperbarui rentang tabel di sumber dan binding dokumen; render
penuh ditunda selama sesi sel. Satu sesi mencatat satu Undo sumber. Tab/Shift+Tab
berpindah sel, sementara perubahan struktur tabel dilakukan lewat Markdown.

`TableCellTextView` meneruskan aksi Undo/Redo ke dokumen tanpa membuat riwayat Undo
native kedua. Rentang dan revisi sumber dijaga saat sesi berakhir atau blok berpindah.

## Dokumen dan input

`MarkdownDocument` adalah `FileDocument`: save menulis snapshot nilai, sehingga edit
sel harus dipublikasikan saat mengetik, sebelum save/autosave mengambil snapshot.
`TextFileEncoding` mempertahankan encoding/BOM; teks yang tidak dapat ditulis dalam
encoding asal disimpan sebagai UTF-8. Dokumen baru memakai UTF-8 tanpa BOM.

Komposisi IME menunda proyeksi dan menolak mutasi sumber dari perintah lain. Penggantian
sumber eksternal membatalkan komposisi sebelum merender sumber baru. Impor gambar lokal
menyalin aset ke folder pendamping dokumen; Undo menghapus referensi, bukan file aset.

## Verifikasi

Jalankan `scripts/test.sh` untuk suite core dan native, `scripts/perf.sh` untuk pengukuran
performa terisolasi, dan `scripts/bundle.sh` untuk aplikasi terpaket. Tes memakai
harness AppKit; hasilnya tidak menggantikan [pengujian manual](priority-1-verification.md)
untuk save, close, autosave, input IME nyata, dan perpindahan aplikasi.
