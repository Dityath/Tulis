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

## Cara membaca

- **Perpindahan caret sehat.** Median 0,5 ms; lonjakan ~94 ms terjadi sekali dan
  sudah tertangani oleh scroll anchoring yang sama di `docs/priority-1-verification.md`.
- **Ketikan mahal dan linear terhadap ukuran dokumen.** ~200 ms per karakter pada
  1.200 paragraf, artinya sekitar 5 ketikan/detik. Penyebabnya sudah diketahui dan
  tercatat di backlog: `Coordinator.refresh()` membangun analisis Markdown dan
  proyeksi ulang untuk seluruh dokumen pada setiap ketikan
  ([Styling incremental](feature-gaps.md)). Angka di sini finally mengukurnya.
- **Memori ≈ 93 MB** untuk proyeksi 237 ribu unit UTF-16 beserta attachment dan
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
