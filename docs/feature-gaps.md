# Fitur yang Belum Ada (dibanding Typora)

Daftar fitur yang ada di Typora tapi belum ada di Tulis v0.1.
Sumber pembanding: fitur publik Typora dan hasil studi bundle di
[typora-architecture-study.md](typora-architecture-study.md).

Dokumen ini hanya memuat pekerjaan yang masih terbuka. Fitur yang tersedia ada di
[README](../README.md); pengujian manual yang belum selesai ada di
[checklist verifikasi](priority-1-verification.md).

## Prioritas 2 — Workspace & navigasi

- [ ] **Sidebar outline**: daftar heading, klik untuk lompat
- [ ] **Buka folder** sebagai library (daftarkan `public.folder` di Info.plist)
- [ ] File tree / file list di sidebar
- [ ] **Quick Open** (⌘⇧O) untuk mencari file di folder
- [ ] **Pencarian di seluruh folder** (ripgrep atau pencarian native)
- [ ] **Word count**, jumlah karakter, dan waktu baca di status bar
- [ ] **Focus mode** — pudarkan semua kecuali paragraf aktif
- [ ] **Typewriter mode** — baris aktif selalu di tengah layar
- [ ] Klik link ke file `.md` lain atau ke heading (`#anchor`)
- [ ] **Mode source code** (⌘/) — tampilkan Markdown mentah tanpa styling

## Prioritas 3 — Output & kustomisasi

- [ ] **Ekspor HTML**
- [ ] **Ekspor PDF** dengan bookmark / outline
- [ ] Print
- [ ] Ekspor & impor via **Pandoc** (Word, EPUB, LaTeX, RTF, dll.)
- [ ] **Tema kustom** di luar mode terang/gelap bawaan
- [ ] Font & ukuran font kustom
- [ ] Jendela **Preferences**
- [ ] **Smart paste**: paste HTML dari web → otomatis jadi Markdown
- [ ] Copy sebagai HTML / Markdown
- [ ] Shortcut kustom
- [ ] Lokalisasi (minimal Inggris & Indonesia)
- [ ] Auto-update (Sparkle)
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
- [ ] **Validasi GUI terpaket: klik checkbox dan lifecycle tabel** — buka app hasil build dengan fixture Prioritas 1; kirim klik mouse nyata ke checkbox task dalam kedua keadaan (`[ ]` dan `[x]`), pastikan toggle dan satu langkah Undo. Gerakkan caret masuk/keluar tabel, lalu klik Edit/Selesai dan amati preview secara visual. Tes otomatis saat ini menguji hit-test `EditorTextView.mouseDown` dan callback delegate in-process, bukan klik OS/window-server; `cacheDisplay` offscreen juga tidak membuktikan piksel subview provider tertangkap. Gunakan observasi hierarki view dan visual pada app hidup. Langkah manual terkait: [checklist Prioritas 1, langkah 3 dan 10](priority-1-verification.md). Ini validasi yang masih terbuka, bukan bug produksi yang sudah diketahui.
