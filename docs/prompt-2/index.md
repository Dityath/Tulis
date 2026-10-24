# Perbaikan correctness pasca-Prioritas 1 — prompt set

Base: `main` @ commit performa (Stage 0 + diff v4) yang dibuat **setelah** `19cce68`.

> Saat prompt ini ditulis, perubahan performa di `Sources/Tulis/TextStorageDiff.swift`,
> `Sources/TulisCore/MarkdownAnalysis.swift`, `Sources/TulisCore/MarkdownHighlighter.swift`, dan
> `docs/perf-baseline.md` belum di-commit. Commit itu dulu di `main` sebelum menjalankan prompt
> mana pun. Worktree tidak bisa melihat perubahan yang belum di-commit.

| # | Prompt | Run with | Depends on | Branch |
|---|---|---|---|---|
| 1 | [IME aman saat komposisi](1-ime-komposisi.md) | `/quick-change` | — | `prompt-2/1-ime-komposisi` |
| 2 | [Sel tabel tidak kehilangan ketikan](2-sel-tabel-save.md) | sesi biasa | — | `prompt-2/2-sel-tabel-save` |
| 3 | [Encoding file terdeteksi dan dipertahankan](3-encoding-file.md) | `/quick-change` | — | `prompt-2/3-encoding-file` |
| 4 | [Test diff incremental + sinkronisasi dokumen](4-test-diff-docs.md) | `/quick-change` | — | `prompt-2/4-test-diff-docs` |

## Run order
- Langkah 0: commit perubahan performa di `main`, lalu cek `git status --short`. Keempat file
  di atas tidak boleh lagi tampil sebagai modified.
- Prompt 1–4 independen dan boleh dijalankan paralel, masing-masing di sesi terpisah.
- Setiap prompt berakhir dengan commit di branch-nya sendiri, tanpa merge dan tanpa push.
  Setelah itu, minta review dari sesi orkestrator, lalu baru merge.

## Shared contracts
- Markdown string adalah satu-satunya sumber kebenaran. `MarkdownEditor.Coordinator.source` adalah
  nilai yang bisa diedit. `NSTextView` hanya menampilkan proyeksi.
- Semua range memakai `NSRange` UTF-16.
- Semua edit sumber melewati `Coordinator.apply(_:)` / `commit(_:selection:)` di
  `Sources/Tulis/MarkdownEditor.swift`, dan setiap edit menjadi satu langkah Undo.
- Test memakai Swift Testing (`import Testing`, `@Test`, `#expect`) dan dijalankan lewat
  `./scripts/test.sh`. Jangan jalankan `swift test` langsung.

## Overlap file
- Prompt 1 dan 2 bisa sama-sama menyentuh `Sources/Tulis/MarkdownEditor.swift`. Saat merge kedua,
  selesaikan konflik dengan mempertahankan kedua perubahan, lalu jalankan ulang `./scripts/test.sh`.
- Prompt 3 hanya menyentuh `MarkdownDocument.swift` dan file baru di `TulisCore`.
- Prompt 4 hanya menyentuh `Tests/` dan dokumentasi.

## Merge order
Tidak ada dependensi, jadi urutannya bebas. Yang disarankan: 4 → 3 → 1 → 2 ke `main`, dari yang
paling kecil risikonya. Jalankan `./scripts/test.sh` setelah setiap merge.
