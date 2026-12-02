# Pomodoro Plant Timer

A focus timer where a plant grows while you work. Landscape, 874 × 402.

## Running it

It's a static site with no build step and no dependencies.

```bash
cd "/Users/kevin/VPS Project 3"
python3 -m http.server 8777
```

It lives outside `~/Documents` on purpose: macOS restricts that folder,
and the editor's built-in preview cannot read a project kept there.

Then open <http://localhost:8777/>.

Opening `index.html` directly with `file://` will not work — the page
loads its own stylesheet, script and screen images, which browsers block
over that protocol.

## How the screens are built

Each design page is rendered to PNG and used as the screen's background,
so the artwork on screen is the reference itself rather than a rebuild
of it. Controls are transparent hit areas positioned in the design's own
874 × 402 coordinate space, so they track the artwork at every size.
Only values that genuinely change — the countdown and the clock — are
drawn on top, and only once their real typeface is available.

Held upright, the whole stage rotates rather than the layout reflowing,
so the landscape composition is never rearranged.

## Layout

```
index.html              screens, hit areas and overlays
css/styles.css          stage scaling, rotation, hit areas, font gates
js/app.js               state, navigation, timing, persistence
assets/screens/*.png    design pages rendered at 3x
assets/fonts/           the two font files still needed — see its README
tools/render-pages.swift  regenerates assets/screens from the PDFs
tools/measure.swift       measures element positions off a rendered page
tools/colour-spans.swift  locates controls that sit flush together
```

To regenerate a screen after a design change:

```bash
swift tools/render-pages.swift "/path/to/L Home.pdf" assets/screens 3 home
```

## Light and dark

Every screen has both pages, and each carries two sampled values: the
flat colour behind the countdown (`--cover`) and the colour its digits
are printed in (`--ink`). The dark pages are not the light ones
inverted, so the pairs differ per screen:

| Screen | Light cover / ink | Dark cover / ink |
|---|---|---|
| Home | `#8DDFFF` / near-black | `#584F6D` / `#FFFFFF` |
| Active timer, completion | `#8DDFFF` / near-black | `#5F5674` / `#FFFFFF` |
| Settings card | `#F7F7F7` / near-black | `#B6B6B6` / `#000000` |
| Confirmation sliver | `#507F91` / near-black | `#3B3548` / `#93909B` |

The sliced glyphs serve both themes: each is used as a CSS mask filled
with `--ink`, so the shape stays the design's and only the fill follows
the theme. Note that a `url()` inside a custom property resolves against
the **stylesheet**, not the document, so the glyph paths are made
absolute in `js/app.js` — a relative one is looked for under `css/`.

> The two Settings exports disagree. The dark card is the same size but
> sits **3 units left** of the light one (light `x 216–665`, dark
> `x 213–662`), measured on a scanline through its middle. Everything
> inside the card moves with it; the Timer control outside does not. The
> code follows whichever page is on screen, via `--dx` on the card's hit
> areas and `darkDx` on its countdown. If the exports are ever
> reconciled, delete both.

## The carousel

Three exports of the selection screen, one per plant centred and
highlighted. Each prints the previous plant on its left and the next on
its right, which fixes the cycle:

```
Sunflower  ->  bean  ->  Baby's-breath  ->  Sunflower
```

Rotating swaps the whole page between those three frames — nothing is
composited, cropped or moved. The arrows, the arrow keys and the two
side cards all rotate; the centre card confirms.

| Centre | File |
|---|---|
| Sunflower | `select-sunflower.png` |
| bean | `select.png` |
| Baby's-breath | `select-babys-breath.png` |

## Session flow

```
Home --start--> Active timer --exit--> Exit confirmation
                     |                   |  save your plant -> garden, Home
                     |                   |  exit            -> discard,  Home
                     |                   |  dismiss         -> back, still running
                  reaches 0:00
                     |
                 L Done  --1.5s-->  L Done Opt
                                      |  Add to garden! -> garden, Home
                                      |  More time!     -> plant selection -> new session
```

The confirmation does not pause the timer: the session runs underneath
and the sliver of countdown beside the modal keeps ticking, dimmed to
match. A plant can only be collected once per session, so repeated taps
on Add to garden cannot duplicate it.

## Settings

Minutes and seconds have their own triangle pairs — left column minutes,
right column seconds. Arithmetic runs on the total, so taking a second
off `25:00` gives `24:59` rather than stopping at the column edge. The
range is `0:01` to `99:59`, which keeps the string five characters wide,
the width the design prints.

Edits are provisional: Settings holds a draft, Home keeps showing the
committed value, and only **save** commits it. **Timer** discards the
draft. Saving never disturbs a session already running — it keeps its
original deadline, and the new duration applies to the next one.

The gear is printed inside the card but carries no hit area, since Timer
is now the way back.

> Re-rendering a screen to its existing filename leaves browsers serving
> the cached copy. Hard-refresh after running `tools/render-pages.swift`.

## The Garden

Decorative, by decision. The plants in `L Garden.pdf` are printed into
the scene, and the artwork has no flat region to paint over — even bare
grass carries over a thousand distinct colours in a small patch — so
collected plants cannot be drawn on it without a plant-free export of
the same scene.

Collection still works and is still stored; the screen just doesn't
depict it. The Garden page reports its contents to screen readers so the
data isn't completely unreachable, which adds nothing on screen.

To revisit: export the scene without plants, decide where plants sit
(marked slots, or an agreed grid), and supply growth-stage art so a
part-grown plant doesn't read as finished.

## State

Duration, theme, selected plant, the active session and the garden are
kept in `localStorage`. The timer is deadline-based, so a backgrounded
tab or a reload cannot make it drift, pause or reset.
