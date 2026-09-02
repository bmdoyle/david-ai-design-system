# Public fundraising pages

Two pages, built on the DAVID AI brand system (Brand Guide, Volume I), for running a
raise in the open:

| Page | Ships as | What it is |
|---|---|---|
| `live.html` | `getdavid.ai/live` | The public data room. Operating numbers, updated from source. |
| `deck.html` | `getdavid.ai/deck` | The public deck. Narrative, traction, the ask. |

Both are static. No build step, no dependencies. Drop the folder behind your router
and the pages work.

---

## The one file you edit

**`data/metrics.json`.** Everything on `/live` reads from it — hero figure, stat grid,
both charts, both tables, the outcome cards. There is no second source. To update the
dashboard, edit the JSON; do not touch the HTML.

### The publication gate

Every figure carries a `verified` flag, and the file carries a top-level `draft` flag.

- **`"draft": true`** — a red banner appears; unverified figures render with a bronze
  `⚬` marker so you can see the layout while the real numbers are still being pulled.
- **`"draft": false`** — the page **refuses to render any figure whose `verified` is not
  `true`**. Stat tiles fall back to an em dash, charts are replaced by a "withheld"
  panel, and the console lists every blocking key by name.

This is deliberate. Placeholder numbers cannot reach a public URL by accident. The only
way to publish a figure is to reconcile it and mark it verified.

Currently verified: `hero` (MRR $150,000), `stats.arr`, `stats.months`, and the three
`outcomes` rows. Everything else is a placeholder awaiting real data.

### What still needs filling in

Ranked by how much it moves the valuation:

1. **`mrr.months[].recurring` / `.services`** — the recurring-vs-services split, month by
   month. This is the number that decides whether you are priced at a software multiple
   or a services multiple. Nothing else on either page matters as much.
2. **`stats.conc`** and `concentration.rows` — client concentration. Under 25% for the
   largest logo is the number worth publishing.
3. **`stats.gm`** — blended gross margin, and ideally split by line.
4. **`stats.mom`** — compute it from the series once the series is real.
5. **`stats.logos`** — count of live production systems.
6. **`round`** — confirm **pre vs post** on the $40M before it goes anywhere public.

On `deck.html`, every unconfirmed claim is wrapped in `<span class="pl">`, which renders
in bronze with a dotted underline. Search the file for `class="pl"` to find all of them.
They must all be filled or deleted before the URL is shared.

---

## Design notes

**Colour.** The brand is 60/30/10 — Obsidian canvas, Carrara type, Florentine red accent
used "like blood, never as paint." The charts respect that: the two revenue series are
Carrara `#F4F1EC` (recurring — the marble, the thing the chisel reveals) and Patina
Bronze `#A67C52` (services). Red appears nowhere inside a chart, both because of the
one-drop rule and because the guide forbids bronze alongside red; the "GTM begins"
annotation is drawn in Stone instead.

That pair was validated against the Obsidian surface: CVD separation ΔE 34.2 (deutan) /
34.6 (tritan), normal-vision ΔE 34.8, contrast ≥ 3:1 on both — roughly four times the
readability floor. A palette validator will flag both colours for low chroma; that is
inherent to a deliberately monochrome brand and does not affect legibility, which is
what the separation checks measure.

**Accessibility.** Both charts carry a legend, a hover tooltip, and a table view behind
the "View as table" toggle, so no value is reachable by colour alone. The remainder row
in Figure II is drawn in Stone so it reads as a residual rather than as the largest
client.

**Fonts** load from Google Fonts (Cinzel, Cormorant Garamond, Inter, JetBrains Mono),
matching the brand guide. Every stack has a real fallback.

---

## Local preview

```sh
python3 -m http.server 8000 --directory pages
# http://localhost:8000/live.html
# http://localhost:8000/deck.html
```

`live.html` fetches its JSON, so it needs to be served over HTTP — opening the file
directly with `file://` will leave the figures blank.

Both pages carry `<meta name="robots" content="noindex">`. Remove it when you want them
indexed.
