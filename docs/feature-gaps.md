# Fitur yang Belum Ada (dibanding Typora)

Daftar fitur yang ada di Typora tapi belum ada di Tulis v0.1.
Sumber pembanding: fitur publik Typora dan hasil studi bundle di
[typora-architecture-study.md](typora-architecture-study.md).

**Baseline v0.1:** buka/simpan/baru `.md` & `.txt` (autosave, versi, tab bawaan macOS),
styling langsung untuk heading, tebal, miring, coret, kode inline, code block, link,
kutipan, garis pemisah, dan mode terang/gelap. Implementasi P1 beserta status verifikasinya
dicatat di bawah.

---

## Prioritas 1 — Inti pengalaman mengetik

Implementasi sumber untuk seluruh item P1 sudah tersedia. Status ini mencatat adanya
implementasi, bukan kelulusan penerimaan GUI: pengujian editor native dan pemeriksaan
manual pada aplikasi macOS masih perlu dicatat. Ikuti [checklist verifikasi](priority-1-verification.md)
dan [fixture](fixtures/priority-1.md).

- [x] **Sembunyikan simbol Markdown** (`#`, `**`, fence, dll.) saat kursor di luar blok tersebut
- [x] **List** bullet, bernomor, dan bersarang — styling + indent
- [x] Lanjut otomatis item list saat Enter; Enter di item kosong mengakhiri list
- [x] Tab / Shift+Tab untuk indent / outdent item list; outdent item root yang tidak valid tidak mengubah sumber
- [x] **Task list** `- [ ]` / `- [x]` dengan checkbox yang bisa diklik
- [x] **Shortcut format**: ⌘B tebal, ⌘I miring, ⌘K link, ⌘1–6 heading, ⌘0 paragraf
- [x] Menu **Format** dan **Paragraph** di menu bar
- [x] **Syntax highlighting** untuk Swift, JavaScript (JS, ECMAScript), TypeScript (TS), JSON, Python (PY), Bash (Shell, SH); bahasa tak dikenal memakai styling kode biasa
- [x] **Gambar lokal tampil inline**; path relatif diselesaikan terhadap dokumen. Gambar remote tidak diambil.
- [x] Paste / drag-drop gambar ke dokumen tersimpan → disalin ke `<nama-dokumen>.assets/` sebelum sintaks disisipkan. Dokumen yang belum tersimpan meminta lokasi simpan; kegagalan impor tidak mengubah sumber. Undo menghapus referensi Markdown tetapi mempertahankan aset hasil salinan.
- [x] **Tabel** tampil sebagai grid
- [x] Edit sel tabel, tambah/hapus baris atau kolom terakhir, atur perataan kolom
- [x] **Find & Replace** dengan find bar native pada sumber Markdown
- [x] Auto-pair delimiter Markdown dan kurung yang didukung

## Prioritas 2 — Workspace & navigasi

- [ ] **Sidebar outline**: daftar heading, klik untuk lompat
- [ ] **Buka folder** sebagai library (daftarkan `public.folder` di Info.plist)
- [ ] File tree / file list di sidebar
- [ ] **Quick Open** (⌘⇧O) untuk mencari file di folder
- [ ] **Pencarian di seluruh folder** (ripgrep atau pencarian native)
- [ ] **Word count**, jumlah karakter, dan waktu baca di status bar
- [ ] **Focus mode** — pudarkan semua kecuali paragraf aktif
- [ ] **Typewriter mode** — baris aktif selalu di tengah layar
- [x] **Lebar baris terbaca** — kolom teks di tengah dengan lebar maksimum 720 pt; jendela sempit memakai margin minimum 28 pt
- [ ] Klik link ke file `.md` lain atau ke heading (`#anchor`)
- [ ] **Mode source code** (⌘/) — tampilkan Markdown mentah tanpa styling

## Prioritas 3 — Output & kustomisasi

- [ ] **Ekspor HTML**
- [ ] **Ekspor PDF** dengan bookmark / outline
- [ ] Print
- [ ] Ekspor & impor via **Pandoc** (Word, EPUB, LaTeX, RTF, dll.)
- [ ] **Tema** (terang, gelap, dll.) + dukungan tema kustom
- [ ] Font & ukuran font kustom
- [ ] Jendela **Preferences**
- [ ] **Smart paste**: paste HTML dari web → otomatis jadi Markdown
- [ ] Copy sebagai HTML / Markdown
- [ ] Shortcut kustom
- [ ] Lokalisasi (minimal Inggris & Indonesia)
- [ ] Auto-update (Sparkle)
- [ ] App icon
- [ ] Perintah CLI `tulis file.md`

## Prioritas 4 — Sintaks lanjutan

- [ ] **Rumus inline** `$...$` dan **blok** `$$...$$` (perlu parser tambahan; render native, mis. SwiftMath)
- [ ] **Diagram Mermaid** / flowchart / sequence (belum ada renderer native — WKWebView offscreen → gambar, atau ditunda)
- [ ] Footnote `[^1]`
- [ ] Highlight `==teks==`
- [ ] Superscript `^x^` / subscript `~x~`
- [ ] Emoji `:smile:` dengan autocomplete
- [ ] YAML front matter
- [ ] `[toc]` — daftar isi otomatis
- [ ] HTML inline

## Teknis / non-fitur

- [ ] **Styling incremental** — dokumen masih di-parse ulang setiap ketikan. Sudah terukur: median **141,5 ms per karakter**, turun dari 206 ms, pada fixture 1.200 paragraf, sementara perpindahan caret hanya 0,5 ms — lihat [baseline performa dokumen besar](perf-baseline.md).
- [ ] **Normalisasi font fallback TextKit** — `NSTextStorage` dapat mengganti font emoji/CJK dengan font fallback, sedangkan target render tetap memakai font tema. Perbandingan kamus atribut di `TextStorageDiff.syncAttributes` kemudian menganggap run tersebut selalu berbeda dan menulis ulang atribut pada setiap refresh. Isi Markdown tetap aman, tetapi dokumen dengan banyak emoji/CJK dapat membayar invalidasi layout dan penulisan atribut berulang. Perlu perbandingan terhadap font hasil resolusi TextKit/CoreText tanpa menutupi perubahan atribut eksplisit, plus pengukuran performa tersendiri.
- [ ] Aktifkan **spell check** secara eksplisit
- [x] **Profil performa dokumen besar** — selesai. Fixture deterministik 1.200 paragraf (3 tabel, 3 gambar, 6 fenced block), diukur lewat `scripts/perf.sh`; konfigurasi, lingkungan, hasil dua run, dan batas pengukurannya dicatat di [perf-baseline.md](perf-baseline.md), dengan penjaga regresi longgar di `LargeDocumentPerformanceTests`.
- [ ] **Validasi GUI terpaket: klik checkbox dan lifecycle tabel** — buka app hasil build dengan fixture Prioritas 1; kirim klik mouse nyata ke checkbox task dalam kedua keadaan (`[ ]` dan `[x]`), pastikan toggle dan satu langkah Undo. Gerakkan caret masuk/keluar tabel dan amati grid atau fallback secara visual. Tes otomatis saat ini menguji hit-test `EditorTextView.mouseDown` dan callback delegate in-process, bukan klik OS/window-server; `cacheDisplay` offscreen juga tidak membuktikan piksel subview provider tertangkap. Gunakan observasi hierarki view dan visual pada app hidup. Langkah manual terkait: [checklist Prioritas 1, langkah 3 dan 10](priority-1-verification.md). Ini validasi yang masih terbuka, bukan bug produksi yang sudah diketahui.

---

**Catatan:** tabel, gambar, dan rumus adalah bagian tersulit di TextKit 2 (butuh
`NSTextAttachment` atau custom layout fragment) — sebaiknya dikerjakan setelah
Prioritas 1 lainnya stabil.
