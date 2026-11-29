# Design brief

Captured on 29 November 2026 with headless Playwright at 1512x982, 2x. Screenshots of other sites stay local and are
not committed.

## What the references do

| Site | Hero headline | How fast it says what the product does | What sits beside or under the headline |
|---|---|---|---|
| coinbase.com | "The future of finance is here." 80px, weight 400 | The one-line subline: "Buy, sell and trade crypto on a platform you can trust." | A real phone UI with real prices on a soft grey rounded panel, one blue pill CTA |
| coinbase.com/advanced-trade | "Unlock the power of pro trading" 49px, centred | The subline lists what you trade and the fees | The full trading screen, cut by the fold |
| base.org | "The blockchain for global finance." 72px, -0.04em | In the headline: category plus who it is for | Two pills, one filled blue, one outlined; "Trusted by 1,000+ businesses" under it |
| stripe.com | "Financial infrastructure to grow your revenue." 48px, then the same sentence goes on in a muted colour | The muted second half of the headline is the "how" | A live ticker above the headline ("Global GDP running on Stripe: 1.757…%"), logos under it |
| morpho.org | "Open infrastructure for global credit" 65px, weight 300 | The subline: "Lend, borrow, and build onchain…" | Two live totals on the right (deposits, loans) |
| linear.app | "The product development system for teams and agents" 64px, Inter 510, -0.022em | In the headline | The real app, full width, under a one-line subline |
| ethena.fi | "Digital Dollars for the Internet Economy" 66px | In the headline | Three live numbers in a row inside the fold, "Launch App" in the nav |
| uniswap.org | "Swap anytime, anywhere." 64px | In the headline | The swap widget itself |

## Principles we follow

1. The headline names what the product does, in 12 words or fewer. Category and verb first, as in Base ("The blockchain
   for global finance") and Linear. The problem comes second.
2. One subline, two sentences at most, that says how. Stripe's muted second half is the model.
3. Show the real product in the hero, with real numbers: Coinbase's phone, Linear's app, Uniswap's widget. For Referee
   that is a card of live verdicts read from the chain, next to the 3D R.
4. Live numbers are the trust signal, set large and quiet: Ethena's three figures, Morpho's totals, Stripe's ticker. Every
   number comes from the chain or `evidence/RESULTS.md`.
5. One accent colour, Coinbase blue `#0052ff`, for primary actions and the real position. Everything else is greyscale,
   plus green for a win and red for a loss.
6. Soft filled surfaces with 28 to 40px radii and almost no borders, the way Coinbase frames its product. No dot grids,
   glows, step counters or stock icons.
7. Type: Inter Display at 72 to 80px for the hero, weight 500, tracking about -0.04em, line height near 1.0. Section
   titles 48 to 56px. Body 17 to 20px in the secondary grey. Numbers tabular.
8. Section rhythm: each section has a short title, one or two sentences and one visual. Text and visual alternate sides,
   as on Coinbase and Morpho, with a different background on every other band. 120px or more between sections.
9. Two calls to action at most: a filled pill and a quiet pill. Repeat the main one in a closing band, as Coinbase and
   Stripe do.
10. Motion only where it explains something: the R turns, the race draws itself, sections rise in once. All of it stops
    for reduced motion.

## Sources

- https://www.coinbase.com/
- https://www.coinbase.com/advanced-trade
- https://www.base.org/
- https://stripe.com/
- https://morpho.org/
- https://linear.app/
- https://ethena.fi/
- https://uniswap.org/
