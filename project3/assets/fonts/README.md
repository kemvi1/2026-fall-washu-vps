# Fonts

## Resolved — the countdown

The countdown no longer needs a font file. It is set from the digits
sliced out of the supplied glyph strip, so the numerals on screen are
the design's own artwork. See `assets/glyphs/` and
`tools/slice-glyphs.swift`.

## Still needed — the clock

| File | Used for |
|---|---|
| `Inter-Medium.woff2` (or `.woff` / `.ttf`) | The time-of-day readout in the top-right corner |

The clock reads `2:25 pm` — letters as well as digits — and the glyph
strip supplies digits only, so it cannot be set the same way. Until a
real Inter is here the clock stays hidden and the printed time shows
instead, so no substitute face ever appears.

The app already computes the correct local time; only the drawing is
waiting. Two ways to finish it:

1. Drop an `Inter-Medium` file into this folder. Nothing else changes —
   `css/styles.css` declares it and `js/app.js` checks for it at startup.
2. Send a second glyph strip in Inter containing `0123456789`, `:`,
   `a`, `p` and `m`, and the clock can be set from artwork exactly as
   the countdown is.
