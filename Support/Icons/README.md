# Tulis icon

Generated with the built-in imagegen tool on 2026-10-25. The master is a light serif
**T** on a dark rounded tile, with transparency outside the tile. The exact prompt
is saved in [generation-prompt.txt](generation-prompt.txt).

- `tulis-source.png`: original generated master, preserved with alpha.
- `../Tulis.icns`: multi-resolution macOS application icon.
- `tulis-16.png`, `tulis-32.png`, `tulis-48.png`: favicon exports.
- `tulis-180.png`, `tulis-192.png`, `tulis-512.png`: larger web/app exports.

Regenerate distribution sizes on macOS with `./scripts/icons.sh`, then run
`./scripts/bundle.sh`. Export uses `sips` and `iconutil`; no generation API key is
needed. The bundle copies the ICNS into Resources and references it in Info.plist.

Tulis currently has no web frontend. To use the PNG favicon on a website, copy it
into that site's public assets and add:

```html
<link rel="icon" type="image/png" sizes="32x32" href="/tulis-32.png">
```

Fully quit and reopen the rebuilt app to use the new bundle. Finder/Dock may retain
an older icon until their cache refreshes; rebuilding does not restart the app.
