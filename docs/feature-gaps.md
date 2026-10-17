# Fitur yang Belum Ada (dibanding Typora)

Daftar fitur yang ada di Typora tapi belum ada di Tulis v0.1.
Sumber pembanding: fitur publik Typora dan hasil studi bundle di
[typora-architecture-study.md](typora-architecture-study.md).

**Sudah ada di v0.1:** buka/simpan/baru `.md` & `.txt` (autosave, versi, tab bawaan macOS),
styling langsung untuk heading, tebal, miring, coret, kode inline, code block, link,
kutipan, garis pemisah; simbol Markdown dipudarkan; mode terang/gelap.

---

## Prioritas 1 — Inti pengalaman mengetik

- [ ] **Sembunyikan simbol Markdown** (`#`, `**`, fence, dll.) saat kursor di luar blok tersebut — sekarang hanya dipudarkan
- [ ] **List** bullet, bernomor, dan bersarang — styling + indent
- [ ] Lanjut otomatis item list saat Enter; Enter di item kosong mengakhiri list
- [ ] Tab / Shift+Tab untuk indent / outdent item list
- [ ] **Task list** `- [ ]` / `- [x]` dengan checkbox yang bisa diklik
- [ ] **Shortcut format**: ⌘B tebal, ⌘I miring, ⌘K link, ⌘1–6 heading, ⌘0 paragraf
- [ ] Menu **Format** dan **Paragraph** di menu bar
- [ ] **Syntax highlighting** di code block sesuai bahasa (info string)
- [ ] **Gambar tampil inline** (`NSTextAttachment`)
- [ ] Paste / drag-drop gambar → otomatis disalin ke folder aset + sisipkan sintaks
- [ ] **Tabel** tampil sebagai grid
- [ ] Edit tabel: tambah/hapus baris & kolom, atur perataan
- [ ] **Find & Replace** (aktifkan `usesFindBar` di `NSTextView`)
- [ ] Auto-pair simbol dan kurung (`**`, `` ` ``, `(`, `[`, `"`)

## Prioritas 2 — Workspace & navigasi

- [ ] **Sidebar outline**: daftar heading, klik untuk lompat
- [ ] **Buka folder** sebagai library (daftarkan `public.folder` di Info.plist)
- [ ] File tree / file list di sidebar
- [ ] **Quick Open** (⌘⇧O) untuk mencari file di folder
- [ ] **Pencarian di seluruh folder** (ripgrep atau pencarian native)
- [ ] **Word count**, jumlah karakter, dan waktu baca di status bar
- [ ] **Focus mode** — pudarkan semua kecuali paragraf aktif
- [ ] **Typewriter mode** — baris aktif selalu di tengah layar
- [ ] **Lebar baris terbaca** — kolom teks di tengah dengan lebar maksimum (sekarang inset tetap 48pt)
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

- [ ] **Styling incremental** — sekarang seluruh dokumen di-parse ulang tiap ketikan; perlu hanya blok yang berubah agar cepat di dokumen besar
- [ ] Aktifkan **spell check** secara eksplisit
- [ ] Test untuk layer editor (bukan hanya `TulisCore`)

---

**Catatan:** tabel, gambar, dan rumus adalah bagian tersulit di TextKit 2 (butuh
`NSTextAttachment` atau custom layout fragment) — sebaiknya dikerjakan setelah
Prioritas 1 lainnya stabil.
