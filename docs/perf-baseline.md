# Baseline performa dokumen besar

Pengukuran latensi ketik dan perpindahan caret pada fixture dokumen besar, supaya
dampak re-projection menyeluruh punya angka yang bisa dibandingkan antar commit.

Ini **baseline pengukuran**, bukan laporan bug produksi: tidak ada complaint, tidak
ada reproduksi dari app yang sedang dipakai user. nilainya tetap dipakai sebagai
titik acuan regresi.

## Cara menjalankan

```sh
scripts/perf.sh
```

Suite harus jalan sendiri. Swift Testing mengeksekusi suite secara paralel, jadi
mengukur suite ini bersama suite lain hanya merekam kontensi CPU, bukan biaya editor.
Terbukti: saat dijalankan bersama suite lain, median ketikan tetap stabil (201,5 ms)
tapi ekornya melebar — p95 293 ms dan maks 471,8 ms, dibanding p95 221 ms dan maks
238 ms saat sendirian. Angka di bawah selalu dari run sendirian.

## Apa yang diukur

| Metrik | Definisi |
| :--- | :--- |
| `open + first render + layout` | Merakit view + window offscreen, `Coordinator.refresh()` pertama pada dokumen penuh, lalu layout viewport. |
| `keystroke` | Satu `EditorTextView.insertText` yang melewati jalur edit sumber → `refresh()` proyeksi → `layoutSubtreeIfNeeded()` text view dan clip view. Warm-up 5 ketikan dibuang. |
| `caret move` | Satu `setSelectedRange` yang memicu `textViewDidChangeSelection` → `refresh()` → layout. |
| `process footprint` | `task_info(TASK_VM_INFO).phys_footprint` dari proses test, sebelum dan sesudah pengukuran. |

Fixture dibuat oleh `Tests/TulisTests/LargeDocumentFixture.swift` (deterministik,
SplitMix64 berbenturan tetap), berisi 1.200 paragraf dengan emphasis, inline code,
fenced block, list, task item, 3 tabel, dan 3 gambar lokal `sample.png`. Ketikan
dilakukan di tengah dokumen (paragraf 600) supaya tabel, gambar, dan code block di
atas caret ikut ter-proyeksi ulang tiap ketikan — kondisi mengetik yang sebenarnya.
Perpindahan caret diuji di paragraf 1.000.

## Lingkungan baseline

| | |
| :--- | :--- |
| Commit | `c53642b` (branch `main`) |
| Perangkat | MacBook Air, Apple M2, 8 core (4P+4E), 16 GB |
| OS | macOS 26.6.2 (25G83) |
| Build | `swift test` debug, lewat `scripts/perf.sh` |
| Fixture | 244.553 B sumber Markdown → 237.004 unit UTF-16 proyeksi, 3 tabel, 58 task |

## Hasil

Dua run berturut-turut pada mesin dan commit yang sama:

| Metrik | Run 1 | Run 2 |
| :--- | ---: | ---: |
| `open + first render + layout` | 503,0 ms | 470,5 ms |
| `keystroke` median (n=30) | 206,0 ms | 197,8 ms |
| `keystroke` p95 | 222,3 ms | 221,5 ms |
| `keystroke` maks | 231,2 ms | 238,3 ms |
| `caret move` median (n=30) | 0,5 ms | 0,5 ms |
| `caret move` p95 | 0,7 ms | 0,6 ms |
| `caret move` maks | 93,5 ms | 94,4 ms |
| Footprint proses | 5,4 MB → 98,4 MB | 5,4 MB → 96,5 MB |

## Hasil setelah Stage 0 (parse tunggal)

Stage 0 menyatukan `Document(parsing:)` dan `SourceLocator` yang sebelumnya dibangun
dua kali — sekali untuk span, sekali untuk analisis — menjadi satu parse dan satu
locator yang dibagikan. Satu run `scripts/perf.sh` setelah perubahan:

| Metrik | Sebelum | Sesudah |
| :--- | ---: | ---: |
| `open + first render + layout` | 503,0 / 470,5 ms | 345,7 ms |
| `keystroke` median (n=30) | 206,0 / 197,8 ms | **151,6 ms** |
| `keystroke` p95 | 222,3 / 221,5 ms | 157,3 ms |
| `keystroke` maks | 231,2 / 238,3 ms | 159,8 ms |
| `caret move` median (n=30) | 0,5 ms | 0,5 ms |
| Footprint proses | 5,4 MB → 96,5 MB | 5,3 MB → 103,4 MB |

Median ketikan turun ~50 ms (~25%). Memori yang lebih tinggi adalah efek samping
parse tunggal yang menahan `Document` selama analisis berjalan.

## Distribusi biaya per tahap

Untuk memastikan ke mana ~200 ms per ketikan pergi, `Coordinator.refresh()` diberi
instrumentasi sementara (env `TULIS_PROFILE=1`, log ke stderr) lalu dijalankan lewat
`scripts/perf.sh`. Kolom "sesudah" adalah setelah Stage 0 (parse tunggal). Angka dari
36 refresh penuh pada jalur ketikan:

| Tahap | Sebelum | Sesudah | Porsi sesudah |
| :--- | ---: | ---: | ---: |
| `analysis` — `MarkdownHighlighter.spans(in:)` + `MarkdownAnalysis` | 113,3 ms | 70,7 ms | ~44% |
| `render` — `EditorPresentation.render(...)` | 43,6 ms | 43,7 ms | ~27% |
| `apply-incrementally` — diff proyeksi ke `NSTextStorage` | 42,7 ms | 43,5 ms | ~27% |
| `code-scan` | 0,11 ms | 0,10 ms | <1% |
| `anchor-capture` + `anchor-restore-layout` | 0,96 ms | 0,93 ms | <1% |
| `selection-focus` | 0,40 ms | 0,39 ms | <1% |
| **`refresh-total`** | **201,0 ms** | **159,0 ms** | 100% |

Refresh yang lolos lewat short-circuit `makeRenderKey` (perubahan selection saja)
berbiaya 0,46 ms, jadi seluruh biaya ketikan memang ada di tiga tahap di atas.

Temuan penting: `analysis` **tidak pernah** kena cache saat mengetik. `updateNSView`
mereset `analysisCache = nil` dan menaikkan `sourceRevision` pada setiap perubahan
sumber, sehingga dokumen 237 ribu unit UTF-16 diparse ulang penuh per karakter.
Satu-satunya refresh dengan `analysis` ~0 ms adalah refresh re-entrant setelah
`onAssetsReady`, yang memakai cache.

Stage 0 memangkas `analysis` 113,3 → 70,7 ms (−37,6%); `render` dan
`apply-incrementally` tidak tersentuh (~43,6/43,5 ms). Sisa 70,7 ms adalah satu parse
penuh + satu `SourceLocator` + kolektor, jadi re-analisis inkremental (Stage 2) masih
punya ruang di sini, sementara `render` + `apply` menyumbang ~55% berikutnya. Optimasi
diff proyeksi di bagian berikutnya memangkas `apply-incrementally` ke 27,42 ms median.

## Hasil setelah optimasi diff proyeksi (v4)

`TextStorageDiff` sebelumnya mem-build daftar baris lama dan baru, lalu menjalankan
`CollectionDifference` (Myers) atas seluruh dokumen untuk setiap ketikan. v4 menggantinya
dengan pemangkasan prefix/suffix berbasis baris pada buffer `[unichar]`, satu splice
delete+insert, dan Myers hanya sebagai fallback malas ketika ada lebih dari 64 baris
berubah. `syncAttributes` sekarang berjalan sebagai satu walk gabungan yang membandingkan
`(current as NSDictionary).isEqual(to: wanted)`.

Instrumentasi `TULIS_PROFILE=1` pada 37 refresh ketikan (jalur direct replacement aktif
34/37, satu fallback Myers):

| Tahap `applyIncrementally` | Median | Rata-rata | Maks |
| :--- | ---: | ---: | ---: |
| `sp-scan` | 1,47 ms | 1,42 ms | 1,60 ms |
| `sp-align` | 0,01 ms | 0,14 ms | 1,76 ms |
| `sp-diff` | 0,05 ms | 1,75 ms | 25,97 ms |
| `sp-splice` | 0,02 ms | 0,22 ms | 7,35 ms |
| `sp-syncattrs` | 25,05 ms | 25,12 ms | 26,67 ms |
| `sp-endedit` | 0,64 ms | 0,78 ms | 5,51 ms |
| **`sp-total`** | **27,42 ms** | **29,43 ms** | **65,57 ms** |

`sp-total` median turun dari 39,84 ms (build v3, instrumentasi yang sama) ke **27,42 ms**
(−31%). `sp-diff` median hanya 0,05 ms; satu-satunya 25,97 ms adalah fallback Myers.
Sisa biaya didominasi `sp-syncattrs` (~91% dari total): enumerasi atribut + perbandingan
kamus, bukan lagi diffing.

Satu run `scripts/perf.sh` tanpa instrumentasi setelah v4:

| Metrik | Sebelum (Stage 0) | Sesudah (v4) |
| :--- | ---: | ---: |
| `open + first render + layout` | 345,7 ms | 438,3 ms\* |
| `keystroke` median (n=30) | 151,6 ms | **141,5 ms** |
| `keystroke` p95 | 157,3 ms | 144,2 ms |
| `keystroke` maks | 159,8 ms | 144,4 ms |
| `caret move` median (n=30) | 0,5 ms | 0,5 ms |
| `caret move` maks | ~94 ms | 90,0 ms |
| Footprint proses | 5,3 MB → 103,4 MB | 5,4 MB → 105,1 MB |

\* `open + first render` tidak melewati jalur diff, jadi selisih ini adalah variasi run
(run instrumentasi sebelumnya 367,4 ms), bukan regresi. Dibanding baseline awal,
median ketikan turun dari 206,0 ms ke 141,5 ms (−31%).

## Cara membaca

- **Perpindahan caret sehat.** Median 0,5 ms; lonjakan ~94 ms terjadi sekali dan
  sudah tertangani oleh scroll anchoring yang sama di `docs/priority-1-verification.md`.
- **Ketikan masih linear terhadap ukuran dokumen.** Setelah optimasi diff, ~141 ms per
  karakter pada 1.200 paragraf (median), turun dari ~206 ms baseline. Penyebab yang
  tersisa tetap sama: `Coordinator.refresh()` membangun analisis Markdown dan proyeksi
  ulang untuk seluruh dokumen pada setiap ketikan ([Styling incremental](feature-gaps.md)).
  Stage 0 dan v4 baru memangkas parse ganda serta diff proyeksi; re-analisis dan render
  masih penuh per karakter.
- **Memori ≈ 100 MB** untuk proyeksi 237 ribu unit UTF-16 beserta attachment dan
  structure TextKit. Ini footprint proses test (runner, harness, window), bukan
  footprint bersih aplikasi.
- **Plafon dalam test adalah penjaga regresi, bukan target.** `LargeDocumentPerformanceTests`
  memakai plafon 400 ms untuk median ketikan dan perpindahan caret, cukup longgar
  untuk absorbsi variasi mesin tapi tetap menangkap regresi berordean.

## Batas pengukuran ini

- Hanya mengukur window offscreen dalam proses test; runloop app, menggambar frame,
  dan interaksi window server tidak termasuk.
- Satu perangkat dan satu commit; belum ada komparasi lintas mesin atau lintas versi macOS.
- Teks yang diketik adalah karakter ASCII tunggal pada paragraf biasa; IME, paste,
  dan edit multibyte belum diukur.
- Angka berasal dari build debug. Build release lebih cepat; ini bukan perbandingan.
