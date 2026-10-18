# Perbaiki rendering editor: attachment hilang, scroll lompat, dan gaya code block

> Run with: `/swarm` — beberapa bug di render pipeline yang sama (attachment TextKit 2, scroll, styling) plus bug hunt; butuh diagnosis berbukti sebelum fix, lalu review.

## Goal
Saat dokumen `docs/fixtures/priority-1.md` dibuka dan diedit di Tulis.app, berikut harus selalu benar:
- checkbox task selalu tampil sebagai checkbox yang bisa diklik;
- tabel selalu tampil sebagai grid;
- posisi scroll tidak lompat ketika kursor pindah blok atau saat mengetik;
- fenced code block dan inline code tampil sebagai kotak rounded.

Semua perilaku ini dibuktikan oleh test otomatis yang ikut menggambar editor.

## Context
- Project: aplikasi macOS native "Tulis", editor Markdown mirip Typora. Swift Package (swift-tools 6.0, macOS 14+):
  - UI: SwiftUI `DocumentGroup` dan AppKit `NSTextView` di atas **TextKit 2**.
  - Parser: `swift-markdown`. Test: Swift Testing.
- Model: string Markdown adalah sumber kebenaran.
  - `NSTextView` hanya menampilkan *projection*: sintaks disembunyikan, sedangkan task, tabel, gambar, dan garis pemisah menjadi `NSTextAttachment`.
  - Edit dikirim sebagai `EditTransaction` dalam satuan UTF-16 `NSRange`, dengan undo.
- Relevant files:
  - `Sources/Tulis/MarkdownEditor.swift`: `Coordinator.refresh()`. Merender lalu menerapkan hasilnya ke storage lewat `applyIncrementally`, kemudian `setDisplaySelection`. Merender ulang setiap kali selection berubah (`textViewDidChangeSelection`) dan setiap kali teks berubah.
  - `Sources/Tulis/TextStorageDiff.swift`: `NSTextStorage.applyIncrementally(_:)`, diff per baris (`CollectionDifference`) plus sinkronisasi attribute-run. Baru ditambahkan di commit `405c9e8`.
  - `Sources/Tulis/EditorPresentation.swift`:
    - `render(...)` menyusun `NSAttributedString` tampilan.
    - `apply(_:range:to:)` memberi gaya `.codeBlock` / `.inlineCode` lewat `.backgroundColor`. Inilah penyebab latar hanya ada di belakang huruf.
    - `applyAttachments(...)` memakai ulang attachment per ordinal (cache `taskAttachments`, `tableAttachments`, `imageAttachments`, `ruleAttachments`).
  - `Sources/Tulis/MarkdownTaskAttachment.swift`: checkbox berupa `NSButton` di dalam `NSTextAttachmentViewProvider` (`allowsTextAttachmentView = true`). `image` tidak di-set.
  - `Sources/Tulis/MarkdownTableAttachment.swift`:
    - Grid tabel (`MarkdownTableGridView`) dimiliki oleh `MarkdownTableSession` dan dibungkus `TableHostView` per provider (`makeHostView()`).
    - Tinggi attachment = `MarkdownTableAttachment.height(for:)`.
    - `restoreFocus` memanggil `window?.makeFirstResponder`.
  - `Sources/Tulis/EditorTextView.swift`: subclass `NSTextView`. `init(usingTextLayoutManager:)` merakit graph TextKit 2 secara manual.
  - `Sources/TulisCore/MarkdownProjection.swift`: pemetaan source ↔ display. Sebuah blok aktif (berisi kursor) menampilkan sumber mentahnya; selain itu ditampilkan hasil render.
  - `docs/fixtures/priority-1.md`: fixture manual. Ia mereferensikan `sample.png`, yang **belum ada**.
  - `docs/priority-1-verification.md`: checklist verifikasi GUI manual.
- Patterns to follow:
  - `Tests/TulisTests/IncrementalRenderTests.swift`: harness in-process (`NSWindow` + `EditorTextView` + `Coordinator`) dan `EditRecorder` untuk merekam `editedRange`.
  - `Tests/TulisTests/EditorAcceptanceGapTests.swift`: helper `waitUntil` (polling, bukan sleep).
- Background:
  - Commit `405c9e8` mengganti `setAttributedString` (render penuh) dengan diff per baris dan memakai ulang attachment. Setelah itu user masih melihat bug berikut di app hasil `scripts/bundle.sh`:
    1. Checkbox task "Unchecked task" tampil sebagai **ikon dokumen generik** (ikon file putih), bukan checkbox.
    2. Area tabel kadang **kosong** (ruangnya ada, isinya tidak), kadang berupa **ikon dokumen raksasa** selebar tabel.
    3. Editor masih sering **scroll sendiri** (biasanya naik).
    4. Fenced code block hanya punya latar di belakang huruf per baris, bukan satu blok penuh.
  - Ikon dokumen generik adalah gambar default `NSTextAttachment` saat attachment digambar lewat jalur image, bukan lewat view provider. Artinya view provider kadang tidak dipakai. Ini belum didiagnosis.

## Design
Sudah disetujui user; anggap ini brief final, jangan di-brainstorm ulang.
- **Diagnosis dulu (wajib, sebelum fix attachment).** Buktikan kenapa jalur view provider tidak dipakai. Hipotesis yang harus diuji, dengan bukti:
  - (a) NSTextView diam-diam fallback ke TextKit 1. Cek `textView.textLayoutManager == nil` dan observasi `NSTextView.willSwitchToNSLayoutManagerNotification` selama skenario di Requirements 1.
  - (b) Siklus hidup view provider rusak saat attachment yang sama dipakai ulang di lokasi atau fragment baru.
  - (c) Hal lain yang ditemukan.
  - Tulis temuan root cause di pesan commit.
- **Checkbox task: tanpa view provider.**
  - Digambar sebagai image: render checkbox native, misalnya dengan `NSButtonCell` ke `NSImage`, dengan varian checked dan unchecked. Image di-set langsung di attachment.
  - Klik ditangani editor, misalnya lewat `textView(_:clickedOn:in:at:)` atau hit-test di `mouseDown`, lalu memanggil `onToggle`.
  - Tujuannya: checkbox tidak bergantung pada view provider, sehingga tidak mungkin lagi jadi ikon generik.
  - Pertahankan perilaku keyboard yang sudah ada: backspace atau delete di sebelah checkbox menghapus seluruh `[ ]`, dan caret dipertahankan.
- **Tabel: tetap grid interaktif (view provider), tetapi tidak boleh kosong atau jadi ikon.**
  - Perbaiki root cause dari diagnosis.
  - Sebagai jaring pengaman, attachment tabel diberi `image` hasil snapshot grid (atau gambar tabel statis), jadi jalur image pun menampilkan tabel, bukan ikon atau kosong.
- **Scroll anchoring.**
  - Sebelum menerapkan render di `Coordinator.refresh()`, catat posisi on-screen (y relatif terhadap `visibleRect`) dari baris caret. Kalau caret tidak terlihat, pakai fragment teratas yang terlihat.
  - Setelah render dan layout, geser clip view agar anchor itu kembali ke y yang sama.
  - Tujuannya: perubahan tinggi blok di atas viewport tidak menggeser yang terlihat. Contoh perubahan tinggi itu: tabel atau gambar yang kembali dari tampilan sumber ke tampilan jadi, atau pagar code block yang disembunyikan.
  - Juga pastikan `restoreFocus` / `makeFirstResponder` di grid tabel tidak memicu scroll-to-visible di text view luar.
- **Gaya code.**
  - Fenced code block (```): satu kotak rounded selebar text container, mencakup baris pagar pembuka dan penutup saat terlihat. Latar `NSColor.quaternarySystemFill`, sudut sekitar 6pt, dengan padding kiri-kanan.
  - Inline code (`` ` ``): kotak rounded kecil dengan warna yang sama, mengikuti lebar teksnya.
  - Hapus `.backgroundColor` untuk dua jenis ini.
  - Pendekatan yang disarankan: atribut kustom, misalnya `.tulisCodeBlock` dan `.tulisInlineCode`, lalu digambar oleh `NSTextLayoutFragment` kustom lewat `NSTextLayoutManagerDelegate.textLayoutManager(_:textLayoutFragmentFor:in:)`. Detail teknisnya diserahkan ke executor, asal tetap TextKit 2.
- **Fixture gambar.** Tambahkan `docs/fixtures/sample.png`, gambar PNG kecil yang valid, supaya baris `![Local sample](sample.png)` di fixture benar-benar menampilkan gambar.
- **Bug hunt.**
  - Setelah fix di atas, jalankan review menyeluruh (review-code + review-performance) atas `Sources/Tulis/*` dan render pipeline.
  - Laporkan bug lain yang ditemukan. Perbaiki yang jelas dan kecil; sisanya catat di `docs/feature-gaps.md`, bagian backlog.
- Rejected:
  - Kembali ke `setAttributedString` atau render penuh: itu penyebab flicker dan scroll awal.
  - Fallback ke TextKit 1 (`layoutManager`): tidak boleh.
  - Checkbox tetap `NSButton` di view provider: rapuh, dan justru inilah yang menghasilkan ikon generik.
  - Mengganti grid tabel dengan gambar statis permanen: tabel harus tetap bisa diedit.

## Requirements
1. Ada test otomatis yang **menggambar** editor ke bitmap tanpa butuh izin screen recording, misalnya `bitmapImageRepForCachingDisplay(in:)` + `cacheDisplay(in:to:)` pada view di `NSWindow` offscreen. Test ini memakai skenario berikut pada konten `docs/fixtures/priority-1.md` (atau potongannya yang berisi task, tabel, dan code block):
   - pindahkan caret bolak-balik antar blok sebanyak ≥ 20 kali, termasuk masuk ke dan keluar dari tabel serta task;
   - ketik beberapa karakter di paragraf;
   - toggle checkbox.

   Setelah tiap langkah, test memverifikasi:
   - `textLayoutManager` masih non-nil dan tidak pernah ada notifikasi switch ke TextKit 1;
   - setiap task attachment punya `image` checkbox, bukan nil dan bukan ikon generik;
   - setiap tabel yang tidak aktif punya view grid yang masuk hierarki view (`window != nil`, ukuran > 0), atau minimal image snapshot yang tidak kosong.
2. Akar masalah "ikon dokumen generik / tabel kosong" teridentifikasi dengan bukti dari Requirement 1, dan dijelaskan di pesan commit.
3. Checkbox task digambar sebagai image (checked dan unchecked). Klik pada checkbox men-toggle `[ ]` ↔ `[x]` di source dengan satu langkah undo. Backspace dan delete di sebelahnya tetap menghapus seluruh `[ ]`.
4. Tabel yang tidak aktif selalu tampil sebagai grid yang bisa diedit. Kalau view gagal dimuat, yang tampil adalah image tabel, bukan ikon atau ruang kosong.
5. Scroll anchoring: test yang men-scroll text view (di dalam `NSScrollView` setinggi ~480pt) ke tengah dokumen panjang dengan tabel, gambar, dan code block di atas viewport, lalu memindahkan caret antar blok yang terlihat, membuktikan bahwa posisi y on-screen baris caret dan origin clip view berubah ≤ 1pt kecuali karena caret sendiri keluar layar.
6. Fenced code block tampil sebagai satu kotak rounded selebar container, termasuk baris kosong di dalamnya dan pagar saat terlihat. Inline code tampil sebagai kotak rounded kecil. Tidak ada lagi `.backgroundColor` untuk `.codeBlock` / `.inlineCode`.
7. `docs/fixtures/sample.png` ada, dan gambar tampil inline saat fixture dibuka. Tambahkan test yang merender fixture dengan `documentURL` di `docs/fixtures/` dan menemukan `MarkdownImageAttachment`.
8. Bug lain dari review menyeluruh ditangani: yang kecil diperbaiki, sisanya dicatat di `docs/feature-gaps.md` dengan langkah reproduksi.
9. Semua test lama tetap lulus (saat ini 128 test).

## Constraints / Out of scope
- Tetap TextKit 2: jangan pernah mengakses `NSTextView.layoutManager` atau `textContainer.layoutManager`.
- Source Markdown tetap satu-satunya sumber kebenaran. Render tidak boleh mengubah source atau menambah undo.
- Jangan kembali ke render penuh (`setAttributedString`). `applyIncrementally` boleh diperbaiki, tetapi tidak boleh diganti dengan render penuh.
- **RAM:** jangan pernah menjalankan beberapa build Swift paralel; ini pernah membuat RAM host naik sampai 50 GB.
  - Satu build atau test dalam satu waktu, pakai `.build` bersama, `--jobs 4`, tanpa `--scratch-path`.
  - Executor swarm dijalankan berurutan, bukan paralel.
- Mesin hanya punya Command Line Tools (tanpa Xcode). Selalu jalankan test lewat `scripts/test.sh`, jangan `swift test` langsung.
- Jangan sentuh App Sandbox, packaging, atau fitur Prioritas 2.
- Jangan push.

## Acceptance criteria
- [ ] Test render-bitmap (Requirement 1) ada dan lulus. Test itu gagal di `main @ 405c9e8` untuk minimal salah satu kasus (checkbox atau tabel). Buktikan dengan menjalankannya sebelum fix.
- [ ] Root cause attachment tertulis di pesan commit, dengan bukti.
- [ ] Checkbox: image-based dan bisa diklik untuk toggle; undo satu langkah; backspace/delete di sebelahnya tetap benar.
- [ ] Tabel: tidak pernah kosong atau berupa ikon di skenario test.
- [ ] Test scroll anchoring lulus.
- [ ] Code block dan inline code berupa kotak rounded; diverifikasi dengan test yang mengecek atribut kustom, dan dengan sampel piksel bitmap di area kotak (piksel latar di kanan teks baris code block ≠ warna latar editor).
- [ ] `docs/fixtures/sample.png` ditambahkan dan test gambar fixture lulus.
- [ ] Hasil bug hunt dilaporkan; bug kecil diperbaiki, sisanya ada di `docs/feature-gaps.md`.
- [ ] `scripts/test.sh --jobs 4` lulus semua.
- [ ] `scripts/bundle.sh` sukses menghasilkan `build/Tulis.app`.
- [ ] `docs/priority-1-verification.md` diperbarui dengan langkah cek manual: checkbox klik, tabel saat kursor bolak-balik, scroll stabil, dan tampilan code block.

## Verify
```sh
cd /Volumes/dityath-workspace/Projects/Tulis
scripts/test.sh --jobs 4                       # full suite; jangan paralel dengan build lain
scripts/test.sh --jobs 4 --filter IncrementalRender
scripts/bundle.sh                              # release build -> build/Tulis.app
open -a "$PWD/build/Tulis.app" docs/fixtures/priority-1.md   # cek manual oleh user
```

## Assumptions
- Ikon dokumen generik berasal dari jalur image default `NSTextAttachment`, bukan dari view provider. Ini disimpulkan dari tampilan di screenshot user; belum dibuktikan di kode.
- Scroll lompat disebabkan perubahan tinggi blok (source ↔ rendered) dan/atau `makeFirstResponder` di grid tabel. Ini masih dugaan; konfirmasi lewat test Requirement 5 sebelum dan sesudah fix.
- Proses headless/offscreen `cacheDisplay` diasumsikan ikut menggambar attachment view dan layout fragment kustom TextKit 2. Kalau ternyata tidak, laporkan dan gunakan inspeksi hierarki view sebagai bukti pengganti.
