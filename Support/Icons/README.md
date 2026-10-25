# Tulis icon

Generated with the built-in imagegen tool on 2026-10-25. The master is a light serif
**T** on a dark rounded tile, with transparency outside the tile. The exact prompt
is saved in [generation-prompt.txt](generation-prompt.txt).

- `tulis-source.png`: original generated master, preserved with alpha.
- [`AppIcon.icon`](../AppIcon.icon/icon.json): the app icon in Icon Composer format: the tile color as the fill and
  the T, extracted from the master by `scripts/icon-glyph.swift`, as its only layer. macOS 26
  places icons that are not in this format on a gray plate, so the bundle compiles it with
  Xcode's `actool` into `Assets.car`, named by `CFBundleIconName`.
- [`Tulis.icns`](../Tulis.icns): multi-resolution fallback for older macOS, rendered from `AppIcon.icon`
  by `actool`.
- `tulis-16.png`, `tulis-32.png`, `tulis-48.png`: favicon exports.
- `tulis-180.png`, `tulis-192.png`, `tulis-512.png`: larger web/app exports.

## Regenerate assets

From the repository root on macOS:

```sh
scripts/icons.sh
scripts/bundle.sh
```

The icon script rewrites the glyph, ICNS, and PNG exports; inspect the generated
files before committing them. Both scripts use Xcode's compatible `actool` when it is
installed; without it the ICNS is exported from the master with `sips` and `iconutil`, and
macOS 26 shows that icon on a plate. No generation API key is needed.

Tulis currently has no web frontend. To use the PNG favicon on a website, copy it
into that site's public assets and add:

```html
<link rel="icon" type="image/png" sizes="32x32" href="/tulis-32.png">
```

Fully quit and reopen the rebuilt app to use the new bundle. Finder/Dock may retain
an older icon until their cache refreshes; rebuilding does not restart the app.
