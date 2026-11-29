# Validation record: V14 atomic checkout (2026-11-29, this round)

Results as run; logs are in `docs/validation/*-v14.txt`. "Simulated" means a local model or a local Mainnet fork.
Nothing was signed or broadcast on Mainnet.

| Check | Result |
|---|---|
| `bash contracts/checkout.sh` with `FORK_URL` | 17/17: 15 unit/fuzz tests against a line-for-line model of the verified Intake, plus 2 Mainnet-fork tests (real Intake job completed by the real writer; deployment at the predicted CREATE2 address) |
| `node --test tests/checkout.test.mjs` with `ANVIL_URL` (anvil Mainnet fork) | 7/7. The SDK deploys, quotes, approves exactly, buys (Swarm +0.5, burn +0.75, developers +0.375 each for 14 events), is refused a second charge, reads the writer's `Completed` log and recovers the order from storage |
| `npm run build`, `tsc --noEmit` (site, Worker, server) | ok / clean |
| `node scripts/i18n-check.mjs` | PASS, 651 strings × 9 languages (new catalogue `web/src/i18n-ui/v18.ts`) |
| Full web suite | 107 passed, 0 failed, 1 skipped (the anvil end-to-end test without `ANVIL_URL`) |
| Design probe `taste.mjs --out test/scratch/taste` | **16/16** at 320, 390 and 1440 (`artifacts/taste-results.txt`). The Playwright module was in `$TMPDIR`, and the Chromium 1248 libraries were extracted from Ubuntu .debs into `$TMPDIR`. The 390 screenshot was opened: the logo, language, Connect, the nav, "Beyond the Odds.", the slogan, the one-line description and **Select events** are on the first screen |
| Browser walk (Playwright on `dist/`) | `#/`, `#/sports`, `#/picks`, `#/mine`, `#/record`, `#/swap`, `#/how`, `#/admin` at 390 and 1440: `scrollWidth` equals the viewport width, and there are no page errors |

Not performed: a live Mainnet purchase (the contract is not deployed). The open checkout sheet was not clicked through in a
browser: ESPN was unreachable in the sandbox browser, so no event could be added, and the operator-gated `#/admin` card needs
a wallet signature. The sheet's logic was covered by typecheck and by the SDK fork test, which uses the same functions.
No screen reader, physical device or native-speaker review was used.

## Better Interface review (six domains) of the V14 checkout

Coverage: the guide's contents, the `better-interface` workflow and the core principles of all six domains were applied
to `web/src/atomic.tsx` (AtomicCheckout, JobProgress, ActivationCard) while building. The rendered checks are the probe and
the walk above.

| Domain | Finding (file:line) | Fix / state |
|---|---|---|
| Accessibility | The checkout states (not deployed, code mismatch, Intake price changed) must be announced — web/src/atomic.tsx:107-110 | `role="alert"` for blocking states, `role="status"` for checking; the dialog keeps `role="dialog"`, `aria-modal` and `aria-labelledby` (web/src/atomic.tsx:105) and the shared focus trap (`useDialog`) |
| Accessibility | Job progress updates every 20 s — web/src/atomic.tsx:39 | One `role="status"` region. It is not `alert`, so polling does not interrupt |
| Layout | Long selections push the pay button down at 390 | Reuses `.sel-list` (scrolls inside, max 12rem) and `.facts`; the probe found no overflow |
| Writing | Each blocked state says what happened and that nothing was charged. The pay button names its outcome ("Pay 2 IMD and start the Swarm") | The split and the no-refund terms are two plain sentences before payment — web/src/atomic.tsx:131-132 |
| Writing | Finding: the home pause note and the CTA labels were tied to the old build flag `PAID_RESEARCH_OPEN`, which can never be true without the Worker — web/src/main.tsx:69-70, web/src/games.tsx:477 | Now driven by the live on-chain check (`paidOpen()`, web/src/live.ts), so the labels change when the contract appears |
| Typography / colours | No new sizes, families or colours | Existing `.note`, `.err`, `.fine`, `.btn`, `.num` tokens |
| UI | One primary action at a time (connect → switch → approve exact → pay), disabled until every check holds — web/src/atomic.tsx:126-127 | A paid selection shows its job and report link instead of a pay button (no double charge) |

Remaining limitations: the translations are the worker's own. The admin activation card is English only, like the other
operator cards.

---

# Validation record: V11 revision (2026-11-29, this round)

| Check | Command (from `web/` unless noted) | Result |
|---|---|---|
| Production build | `npm run build` | ok. `tsc --noEmit` is clean; Vite wrote `dist/` (`index-CoFRcusM.js`; the existing >500 kB chunk warning) |
| Typecheck: Worker, server | `npx tsc --noEmit -p worker`, `npx tsc --noEmit -p server` | clean (server after the `node-shim.d.ts` `listen` fix) |
| Translations | `node scripts/i18n-check.mjs` | PASS, 643 strings in 9 non-English languages |
| Worker bundle | `node worker/build.mjs` | `web/worker/dist/worker.js` 393,983 bytes |
| Unit and simulated tests | `node --test worker/test/*.test.mjs tests/*.test.mjs server/indexer.test.mjs` | **101 passed, 0 failed** (`artifacts/unit-results.txt`) |
| New regressions vs the previous source | `tests/revision-v11.test.mjs` run against `git show HEAD:` copies of `swarm.ts` and `i18n.ts` | 4 of 4 failed before the fix and 4 of 4 pass after it |
| Design probe | `node .imd/reads/skills/design-critic/scripts/taste.mjs --out test/scratch/taste` (repo root, Playwright outside the repo) | 16/16 checks passed at 320, 390 and 1440 (`artifacts/taste-results.txt`). The 390 screenshot shows the logo, nav, "Beyond the Odds.", the one-line description and **Select events** on the first screen |
| Browser interactions | Chromium on `dist/` at 390×844 (`test/scratch/browser-check.mjs`, not submitted) | fr-FR and ja-JP first visits give English; a saved `fr` gives French. With ESPN aborted, Select events opens Sports with the outage alert and Retry, no "No upcoming events" claim, every chip shows "–" ("Schedule unavailable"), and there are no page errors |

Better Interface review of the changed UI (six domains):
- Accessibility: the unavailable count has screen-reader text and a `title` (`web/src/games.tsx:398`). The alert stays `role="alert"` and Retry is a real button. `html lang` follows the language used (en by default).
- Layout: chip widths shrink ("–" instead of a number). The probe found no horizontal overflow at 320, 390 or 1440.
- Writing: "Schedule unavailable" states only what is known. The empty-slate sentence is no longer shown when it would be untrue.
- Typography and colours: no new sizes or colours. The "–" reuses `.count`.
- UI: the primary action is unchanged. The language default is English with the explicit choice persisted.
- Remaining limitations: the probe does not measure text over images (28 boxes). The live ESPN feed was unreachable from this sandbox, so a page with real events was not rendered this round. Every Worker and payment result is **simulated**; nothing was run live on Mainnet.

# Validation record: deployed-contract integration (2026-11-29, previous round)

Actual results; logs under `docs/validation/*-integration.txt`, `deployment-verification-mainnet.txt`,
`backend-check-results.txt`.

| Check | Result |
|---|---|
| `contracts/verify-deployment.sh` (read-only, Mainnet) | all checks passed: bytecode identical outside immutables (11,765 / 6,464 bytes), constructor args, token, treasury, recipients, all 14 event counts, block 26,517,914, tx 0x663752c3…1221e |
| `contracts/test.sh` offline | 167 passed, 0 failed, 15 skipped (fork suite) |
| Fork suite on Mainnet block 26,518,027 | 15 passed |
| `node --test tests/*.test.mjs server/indexer.test.mjs` | 65 passed, 0 failed (new `tests/deployed.test.mjs`: 6) |
| `tsc --noEmit` (site and server) | clean |
| `node scripts/i18n-check.mjs` | PASS |
| `npm run build` | ok (existing chunk-size warning) |
| Server-side render of new components + `dist/` checks | 11/11 passed |
| Backend services run locally (indexer read-only on Mainnet, ingest live, learner, monitor, backup + restore), installer `bash -n` + `DRY_RUN=1` | passed; Docker absent, so image build and `compose up` **not run** |
| Design probe `taste.mjs --out test/scratch/taste` | **did not run**: Playwright installed outside the repository, but Chromium cannot start (libnspr4, libnss3, libatk, X11 libraries missing, no root). No screenshots exist for this round |

Interaction validation: no browser could run, so the primary interactions were validated by unit tests of the logic
they call (pricing for every tier, deadline floors for every count, escrow/reserve verification, reserve answers,
indexer gates) and by server-side rendering of the new components. Not performed: clicking through the export,
console/resource checks, overflow and contrast measurement at 320/390/1440. The first screen (hero h1, slogan, one
line, **Select events**) and `index.html` meta tags are unchanged from the V10.1 export that the probe passed 16/16.

## Better Interface review of this round's changes (six domains, without a browser)

Coverage: the guide's contents, its `better-interface` workflow and the core principles of accessibility, layout,
writing, typography, colors and UI were applied to the changed components (`ReserveLine`, `DeploymentCard`,
`EscrowLedger`, the payment terms). Rendered checks are recorded as unperformed above.

| Domain | Finding (file:line) | Fix |
|---|---|---|
| Writing | The reserve disclosure promised a top-up after "an unverifiable report", but the deployed reserve refuses any order whose report was delivered (`report-delivered`) and waits one day after the 3-day outer bound — web/src/tiers.tsx:48, web/src/pages.tsx:991 | Rewritten in 10 languages; also states the balance may be zero (it is 0 now) |
| Accessibility | Reserve answer must be announced without stealing focus — web/src/escrow.tsx:224 | `role="status"` on the sentence, `role="alert"` only for a failed top-up; the button renders only when the action is possible |
| Layout | Inside the flex `.wrap-row` the reserve answer would squeeze beside the badge at 320–390 — web/src/styles.css:406 | `.reserve-line` takes the full row (`flex-basis: 100%`) and wraps |
| Typography / colors | First draft used raw 8px/4px — web/src/styles.css:406 | Replaced with `--s2`/`--s1`; no new sizes or colours; existing `.fine`, `.note`, `.btn` reused |
| UI | Ledger history covered only the last 50,000 blocks and its error had no recovery — web/src/escrow.tsx:379 | Reads from the deployment block; Retry added. `DeploymentCard` (web/src/escrow.tsx:316) shows live verification and "Check again" |
| UI (states) | A deadline the deployed escrow would reject could be offered — web/src/engine/deadline.ts:144 | Offered only at floor + 3 min; tested for every event count |

Remaining limitations: no rendered observation, screenshot or contrast measurement this round; translations are the
worker's own and not native-reviewed.

---

# Validation record: V8 payment security, dynamic deadlines, knowledge engine (2026-11-28, this round)

The commands and their real outputs are listed in README.md ("V8") and in `docs/validation/*-v8.txt`.
- Foundry: 69/69 passed (fork included).
- Indexer tests: 12/12 passed.
- Engine tests: 10/10 passed.
- i18n check: PASS.
- `npm run build` (tsc --noEmit + vite build): passed.
- Live knowledge ingestion: 18/18 runs succeeded.

## Better Interface review (six domains): this round's changes, without a browser
No browser tool was available. The design probe (`taste.mjs`) did not run: Chromium could not start (`libnspr4.so`
missing). The rendered checks (contrast measurement, 320/390/1440 screenshots, overflow, console) are **unperformed**.
The first screen and its meta tags are unchanged from the previous round. `dist/index.html` still has the title,
favicon, description, og:title and og:image, and uses relative `./assets/` URLs.

| Domain | Checked in source | Finding → fix |
|---|---|---|
| Accessibility | Countdown web/src/games.tsx:208 is plain text and not a live region, so screen readers are not interrupted every 15 s. The removed-events notice web/src/games.tsx:438 uses `role="status"`. The late-report alert web/src/escrow.tsx:46 uses `role="alert"` and has a real button. | None open |
| Layout | The countdown sits inline after the local time web/src/games.tsx:267 with `white-space:nowrap` web/src/styles.css:358, so it wraps as a unit on 320-wide screens | Not checked in a browser |
| Writing | The old fixed "3 hours" claims were replaced with deadline text that is true for any measured value web/src/games.tsx:221. Refund terms are stated plainly in checkout web/src/escrow.tsx:134. The estimated delivery is labelled "about" web/src/games.tsx:439. | Fixed: the previous texts promised a fixed cutoff that no longer exists |
| Typography | No new sizes. Existing `.fine` and `.note` classes are reused; the countdown uses tabular numerals | None |
| Colors | The countdown reuses the `--mint` and `--muted` tokens; no new colours | Contrast was not measured this round |
| UI | Each event shows its deadline, a countdown and the reason it is greyed out. Excluded events are named before payment. The checkout shows the deadline as a local time, the estimate and the refund terms. | Finding: countdown units were English in every language → fixed with `Intl.NumberFormat` units web/src/games.tsx:215 |

# Validation record: Payment engine final audit (2026-11-28, this round)

Run on this machine from the repository root. Nothing was deployed, signed or broadcast. The forks are local to the forge process, and the RPC used was a read-only Ethereum Mainnet endpoint (public equivalent: `https://ethereum-rpc.publicnode.com`).

| Check | Result |
|---|---|
| `contracts/test.sh` with `FORK_URL` | 61/61 pass: 41 escrow, 11 reserve, 5 invariants (128×60, 0 reverts), 8 fork tests on the real IMD and Intake |
| `contracts/deploy.sh dry` (reserve on) | pass; 3,113,735 gas estimated; escrow runtime 7,222 bytes |
| `node --test server/indexer.test.mjs` | 11/11 pass |
| `tsc --noEmit` (web), `tsc --noEmit -p server` | clean |
| `npm run build` | pass; `dist/` byte-identical to the committed export (no file changed) |
| `node web/scripts/i18n-check.mjs` | 607 strings × 9 languages pass |
| Design probe `taste.mjs` | **not run**: Chromium headless shell is missing system libraries (libnss3, libnspr4, libatk, X11), and there is no root. The previous round's 16/16 applies to the same bytes, but no new rendered check or screenshot was made. |

## Better Interface review (six domains): this round

This round changed no interface source (`web/src/*.tsx`, `styles.css`, `index.html`), and the export is byte-identical. The review was therefore a without-a-browser source check of the payment surfaces against the six domains:

- **Accessibility:** phase messages use `role="status"`/`role="alert"` (`web/src/escrow.tsx:35-46`). Buttons are disabled while busy (`web/src/escrow.tsx:44,127-128`), and the close control has an `aria-label` (`web/src/escrow.tsx:107`). No finding.
- **Layout:** nothing changed.
- **Writing:** the disclosure copy is accurate for the escrow-only refund. Finding: DESIGN.md still described a "Run again for free" control that the source no longer has. Fixed (`DESIGN.md`, status view).
- **Typography:** nothing changed.
- **Colours:** nothing changed.
- **UI:** nothing changed.

Rendered checks (contrast measurement, overflow, screenshots at 320/390/1440) were **not performed** this round, for the reason above.

---

# Validation record: Payment engine source & security (2026-11-28)

Commands were run from the repository root unless noted. Raw outputs sit next to this file. Nothing was deployed, signed or broadcast; the anvil and Foundry forks are local to this machine.

| Check | Command | Result |
|---|---|---|
| Contract build | `cd contracts && ./test.sh` (forge 1.8.3, solc 0.8.28) | pass. ImdPicksEscrow is 7,728 bytes |
| Unit + fuzz | same | 36 passed. Fuzz runs 1000 per test |
| Invariant | same | 4 invariants, 128 runs × 60 depth, 0 reverts |
| Mainnet fork | `FORK_URL=https://ethereum-rpc.publicnode.com ./test.sh` | 4/4 pass against the real IMD token and Intake v2 (`contracts-test-results.txt`) |
| SDK + indexer end to end | anvil fork, local deploy, `node test/scratch/e2e-engine.ts` | 25/25 pass (`engine-e2e-results.txt`) |
| Escrow UI render | esbuild + react-dom/server | 20/20 pass (`render-escrow-results.txt`) |
| Typecheck + production build | `cd web && npm run build`; `npx tsc --noEmit -p server` | pass (only the existing chunk-size warning) |
| Translation coverage | `node web/scripts/i18n-check.mjs` | pass: 598 strings × 9 languages |
| Design probe | `taste.mjs` (Playwright 1.x headless shell in `$TMPDIR`; the missing libatk/libgbm/libasound/X libraries were extracted from Ubuntu .debs into `$TMPDIR`, with `LD_LIBRARY_PATH`) | first run 15/16: `eyebrows` failed because the "Retry schedules" button sat within 40px above "Seven sports, one analysis". Fixed (`web/src/main.tsx:86`, `web/src/styles.css:72`) and rebuilt. Final run **16/16** (`taste-results.txt`) |
| 390 first screen | `test/scratch/taste/shots/390.png`, opened | The logo, language and Connect controls, "Beyond the Odds.", the one-line description and **Select events** all sit above the fold |

## Better Interface review (six domains), this round's changes

The review was applied while building the escrow checkout. The rendered checks came from the probe above; no manual browser session was run.

- **Accessibility**
  - The dialog has `role="dialog"`, `aria-modal` and `aria-labelledby` (`web/src/escrow.tsx:104`), with the shared focus trap (`web/src/escrow.tsx:68`).
  - Escape closes it, except while a wallet step is in progress (`web/src/escrow.tsx:88`).
  - Phase messages use `role="status"`/`role="alert"`.
  - Stage dots are `aria-hidden`, and each stage has a text label (`web/src/escrow.tsx:26`).
  - The probe reports contrast and target size passing at 390.
- **Layout**
  - Finding: a 14-event selection made the sheet tall enough to push the pay button far below the fold at 390. Fixed with `.sel-list` (max height 12rem, scrolls inside, `overflow-wrap: anywhere`) (`web/src/styles.css:210`).
  - Finding: the probe's eyebrow failure in the schedule error state. Fixed as above.
  - The probe found no horizontal scroll at 320, 390 or 1440.
- **Writing**
  - Actions name their outcome: "Get 0.5 IMD back", "Run again for free", "Allow exactly 1 IMD for this payment".
  - Finding: after a failed retry, a refund button would have reverted (nothing is left in escrow). It is replaced by a plain statement that nothing more can be refunded (`web/src/escrow.tsx:45`).
  - The required refund disclosure is one sentence. The internal split never appears in customer UI (render test).
- **Typography**: no new sizes or families. The probe counts 4 sizes in use at 390 and 2 families. Amounts use `.num` tabular numerals.
- **Colors**: only the existing tokens (`--mint` for ok, `--bad` for alerts, `--muted` for fine print).
- **UI**
  - One primary action at a time (approve, then pay), disabled until every condition holds (`web/src/escrow.tsx:126`).
  - Busy states read "Waiting for your wallet…".
  - Customers never see `settle`.

## Not performed

- No real payment, MetaMask/Rabby prompt or funded-wallet session.
- The escrow checkout was not clicked through in a browser, because it needs a deployed escrow. It was covered by the anvil end-to-end run (SDK) and the render tests (UI).
- In the probe's browser, ESPN was unreachable, so the home page showed its error state.
- No screen reader, forced colours or physical devices.
- The new translations were not reviewed by native speakers.

---

# Validation record: Global Intelligence V5 (2026-11-28)

Commands run from the repository root unless noted. Raw outputs are next to this file.

| Check | Command | Result |
|---|---|---|
| Typecheck and production build | `cd web && npm run build` | pass (chunk-size warning only) |
| Translation coverage | `node web/scripts/i18n-check.mjs` | pass: 564 strings × 9 languages |
| Unit and live tests | esbuild `test/scratch/unit.ts`, then `node` | 49 passed, 0 failed (`unit-results.txt`) |
| Render and export tests | esbuild `test/scratch/render.tsx`, then `node` | 14 passed, 0 failed (`render-results.txt`) |
| Design probe | `node .imd/reads/skills/design-critic/scripts/taste.mjs --out test/scratch/taste` | **did not run**: Chromium could not start (`libatk-1.0.so.0` missing) (`taste-results.txt`) |
| Browser interaction (Playwright) | — | **not run**, same cause |
| Transactions | — | none sent; no funded wallet or extension |

Verified sample report: `samples/recovered-ufc-report.v2.json`. It is the live, hash-verified on-chain IMD PICKS report (request `0x8d80…ba2c`) converted to schema 2: 14 events, 3 picks, 11 no-picks, 0 calculation errors.

## Better Interface review (six domains), this round's changes

Applied while building. Only the checks that work without a browser were possible; the rendered checks are listed as not performed below.

- **Accessibility**
  - The market table keeps its caption and column headers, and each market name is now a `th scope="rowgroup"` (web/src/pages.tsx:399).
  - The scroll region is focusable and named.
  - The calculation-checks `<details>` summary is at least 44px tall (web/src/styles.css:338).
  - Labels are text tags, not colour only.
- **Layout**
  - Finding: the best-row highlight used `td:first-child`, which a row-group header breaks. Fixed with `td:first-of-type` (web/src/styles.css:333).
  - The wide table scrolls inside `.mkt-wrap`, never the page.
- **Writing**
  - Finding: "Highest probability" was attached to the only listed side (the value side) of each recovered bout (web/src/swarm.ts:118). Fixed, and the label is now withheld on incomplete markets.
  - Finding: "Strongest/Weakest selection" ranked value picks by probability. Replaced by three precise labels (web/src/pages.tsx:299).
  - Finding: the receipt rows "Approval… / Payment n of 3" were never registered for translation, so they showed in English in 8 languages (web/src/pages.tsx:98). They are now detected and translated.
  - Absent values are shown as a dash and explained.
  - Agent participation is stated as not reported rather than guessed.
- **Typography**: no new sizes or families; numbers use tabular numerals.
- **Colors**: only existing tokens (`--mint`, `--mint-soft`, `--line`, `--muted`, `--bad`, `--text`).
- **UI**
  - Highest probability, best value and recommended are separate tags.
  - Checkout shows four labelled steps.
  - Payment stays disabled under its stated release-gate reason.

## Not performed

- The design probe and all rendered checks: screenshots at 320, 390 and 1440, measured contrast, overflow in a real browser, and keyboard and focus walk-through. Chromium could not start on this machine. The first screen is unchanged by this round: no Home or header source was changed.
- Wallet prompts, live payments, wallet switching in an extension, screen readers, forced colours, physical devices, and native-speaker review of translations.


## Revision 2026-11-28 (review findings)
- Better Interface review of the changed views (writing, UI, accessibility; layout, typography and colour are unchanged). Writing: the failure copy now states what happened, what was spent, and the one action available ("Get 0.5 IMD back now; the other 0.5 IMD paid for the Swarm job. To try again, start a new analysis for 1 IMD.", `web/src/escrow.tsx:44`). UI: the action the contract could not honour is gone (the re-run button, `web/src/escrow.tsx:45` before). Accessibility: the failure state keeps `role="alert"`, and the order lookup on the report page uses `role="status"` while loading (`web/src/escrow.tsx`, EscrowAttemptStatus).
- The taste probe and rendered checks were not performed: Chromium could not load libglib-2.0.so.0 on this machine. The previous round's probe result (artifacts/taste-results.txt) applies to the unchanged layout only.

## Revision 2026-11-29: Sports page horizontal scroll during an ESPN outage

Finding `9ea7f753…` (Schedule unavailable label widens the Sports page at 320 and 390).

- **Reproduced** on the committed `dist/` before the fix (served statically, Chromium headless shell 1248, ESPN requests aborted, `#/sports`, 2.5 s wait): `scrollWidth` 724 with `innerWidth` 390 or 320. `scrollTo(900,0)` left `scrollX` at 334 (390) and 404 (320). `#/`, `#/reports` and `#/how` stayed at viewport width. Cause: the `.sr` span (`position:absolute`, web/src/styles.css:25) inside each chip count had no positioned ancestor within the `overflow-x:auto` row `.chips`, so it escaped the scroller.
- **Fix:** `.chips{position:relative;…}` (web/src/styles.css:103). The visible "–", the `title`, the alert and **Retry schedules** are unchanged.
- **After rebuild**, same script: `#/sports` `scrollWidth` is 320 and 390, and `scrollX` stays 0 at both widths. The chips still extend past the row and scroll inside it. At 1440 there was no overflow before or after.
- `tsc --noEmit`: clean. `npm run build`: built (only the existing chunk-size warning). `node --test web/tests/*.mjs`: 47 passed, 0 failed.
- Design probe `taste.mjs --out test/scratch/taste`: **16/16** at 320, 390 and 1440 (`artifacts/taste-results.txt`). The 390 screenshot was opened: the logo, language and Connect controls, "Beyond the Odds.", the one-line description and **Select events** are on the first screen. ESPN was unreachable in the probe's browser too, so the home page showed its outage state.
- Better Interface (layout domain): this fixes the "no horizontal page scroll" check. No other domain is affected by a one-property CSS change.
- Simulated: the ESPN outage is simulated by blocking requests. No live payment or Swarm verification was part of this revision.
