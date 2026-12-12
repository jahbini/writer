# Celarien — status report (SUPERVISOR style)

Design authority: **Geemo**. Report style: findings, questions, no
silent fixes to data files or recipes. Each phase reports and stops.

---

## 2026-12-02 — grain_run COMPLETE 24/24 on the 4B pipe (first steering-era full voyage)

jahbini released generation ("start up the voyage story generation"). The
voyage MOVED pipes: the llama-8B pipe's weights are GONE from the bigbig
volume (`models/meta-llama/` is empty), so the walk ran on
`hf__qwen__qwen3-4b-instruct-2507` (model present; draw is
seed-deterministic, nothing lost). Writer node sticky pipe switched there.

- Fresh run, no overrides, `review_gate` off; continuous loop walked the
  arc ONE chapter per fire: 02:16→03:20Z, ~64 min for 24 chapters
  (~2.5 min/cycle incl. 3 judge calls).
- Audit: 24/24 judged, **0 regen triggers**. Manuscript: 151,002 chars →
  `out/celarien_manuscript.md`; completion email fired to
  jahbini@celarien.com (provenance: Qwen/Qwen3-4B-Instruct-2507).
- This pipe's PRIOR complete grain_run (2026-11-05, same seed 3600085183,
  pre-steering era) is preserved for side-by-side reading at
  `out/archive_celarien_20261105_seed3600085183_complete24/`.
- Also this morning: laptop→mini sync verified by checksum (statechart
  panel set + all nov_16 voyage files identical); both mini nodes
  recycled; the fixed `/api/launch_recipe` carried the launch end-to-end.
- Gotcha confirmed in the wild: a pipe with old step state no-ops a
  resumed launch (7 ms "done"); the continuous loop's `fresh: true`
  re-fire is what actually started the walk.
- OPEN: the llama pipe's parked gated voyage is moot (no weights) —
  decide: re-download Llama-3.1-8B or retire that pipe's voyage state.

---

## 2026-11-17 — FIRST LIVE GATED VOYAGE on the mini (grain_run, parked at review)

The first REAL review-gated voyage run, on the production writer node
(mini :8100, sticky pipe `hf__meta-llama__llama-3-1-8b-instruct`), routed
through the puppeteer per the routing rule. Result: run `done` at
06:20:32Z in ~1s, ZERO LLM calls, parked at the gate:

- `out/celarien_arc.yaml` — 24 chapters, seed 3600085183 (the verified
  grain_run seed), effective arc on disk
- `out/celarien_directives.jsonl` — 24 directives staged
- `out/celarien_review.yaml` — `status: awaiting_review`,
  `stopped_before: celarien_generate_ite`
- `state/step-novel_arc_generator.json` — `restart_here: true` ARMED
- actuals `{}`; audit emitted 24 unaudited skeletons without a judge call

**The review loop from here (human):** edit the PIPE's
`override/grain_run.yaml` (`novel_arc_generator.chapter_overrides` — note:
for a sticky-piped node the override layer is the PIPE dir's
`override/<voyage>.yaml`, not `~/writer/override/`; resolveOverrideLayers
is CWD-only) and re-run grain_run from the writer pipe page (:8100 Run,
resume) — restart_here re-draws from the edits and parks at the gate
again. Release: set `review_gate: false` (or accept per Phase D). The
pipe's human state was `pause` (since 2026-08-30) before this session;
flipped to `continue` only to trigger the queue-daemon revive, then
RESTORED to `pause` so the resident queue daemon doesn't re-fire the
voyage on its timeout cadence.

### Fixed en route (all synced to the mini)

1. **Stale death record:** the pipe carried a `pipeline.json` from
   2026-09-20 (`reembed_chunks_clean`, a step deleted in the RAG purge) —
   every launch exited at startup per the §6 protocol. Deleted (the
   documented recovery primitive).
2. **Missing data symlink:** the pipe's `data/` lacked
   `celarien_story_library.yaml` (the other three celarien links existed
   since Aug 31). Added per the standard pipe-data symlink convention.
3. **`/api/launch_recipe` broken since the 2026-10-30 cutover:** it
   spawned the deleted `pipeline_runner.coffee` ("File not found" on
   dispatch). Per the routing rule ("ADD the capability"), fixed
   fused-native: `pipeline/meta/ui.coffee` now exposes `ctx.launch`
   (lazy `M.ui.onLaunch`) to project plugins, and
   `puppeteer/ui/project.coffee handleLaunchRecipe` routes the queue
   through it (`pipeline: run_queue`, `fresh: true`, queue via
   `ui_values` dotted keys; optional `max_wait_seconds` per launch; the
   launcher's own already-active guard replaces the retired pgrep/force
   probe). Compiles both machines. NOTE: the running puppeteer node
   still serves the OLD route until its next reload — which cannot
   happen while its resident run_queue daemon run is alive (see finding
   2); activates on the next natural node recycle.

### Findings for the octopus/puppet work (reported, NOT fixed here)

1. **Lifecycle-fact gap:** `queue_run_ite` Phase B waits on
   `pipe/<slug>/last_termination`, which only `PuppetSupervisor.attachLifecycle`
   writes (puppet-supervised runners). An in-process run on the resident
   fused writer node never emits it, so every dispatch — including a
   1-second gated draw that finished `done` — burns the full
   `max_wait_seconds` (default 1800s) before classifying `timed_out`.
   The dispatch itself works; only the completion-watch authority is
   blind to resident-node runs.
2. **Resident daemon vs. launcher:** `run_queue`'s daemon mode keeps the
   puppeteer's run alive forever (idle 60s ticks), so `onLaunch` — and
   therefore the fixed `/api/launch_recipe` — answers "a run is already
   active" while it sits. New work reaches the daemon via pipe-state
   flips (`timed_out` entry + state→`continue` = revive), which is how
   this run was ultimately dispatched. By design, but worth stating:
   launch_recipe only works on an idle node.
3. `classifyFailure`'s helper LLM is dead on the mini: `createSession:
   modelDir /Volumes/bigbig 1/models/Qwen/Qwen3-4B-Instruct-2507-mlx4
   missing`. Classification degrades to `category: unknown`.

---

## 2026-11-17 — nov_16 Phase E: checks (DELIVERED — all five nov_16 phases complete)

Work order: `~/claude_zone/nov_16/voyage.md` Phase E. This closes the
nov_16 work order: Phases A–E all delivered, each verified in its own
entry below.

### The celarien test suite — relocated writer-side and extended

`writer/scripts/celarien_test.coffee` is the live suite again (33 tests,
0 failures, laptop AND mini). The stranded puppeteer copy
(`puppeteer/scripts/celarien_test.coffee`) was broken at require time
since the 2026-11-03 draw-script move — RETIRED on both machines
(working-tree deletion, git-reversible; same precedent as the 2026-11-04
dead-recipe cleanup; index untouched, jahbini owns commits).

Contents: the original Phase 4 tests, repointed and HOME-independent
(determinism ×2, transformation ×2 incl. the 2624-flip sweep, directive
leak, gate-guard scan now covering all FIVE steps incl. generate+stitch) —
plus the Phase E additions:

- **(e)** no-override regression: absent / null / `{}` overrides
  byte-identical, zero provenance/rejection keys on a clean arc;
  **(e2)** the three verified voyage seeds pinned (grain_run 3600085183,
  tainaron 4122582555, siwa_road 2337430182) through runner-equivalent
  recipe resolution — a failure here means someone re-rolled a seed, which
  is exactly what the test should surface.
- **(f)** single-chapter override isolation (records AND directives).
- **(g, g2, g3)** cascade: situation → derived/weather/captain_axis with
  lines kept; moving_lines → weather untouched; class → re-draw from the
  new family with explicit-situation survival.
- **(h…h8)** every rejection class — overridable_field, chapter_exists,
  class_defined, situation_exists, situation_in_family,
  moving_lines_mechanics (dup/count/range), moving_lines_order (never
  silently sorted) — plus record completeness (file+key source quoted,
  allowed = literal family array), sibling independence, and
  rejected-changes-nothing.
- **(i, i2)** force: hard rule refuses with `force_attempted`; soft rule
  (suite-local severity patch — no shipped rule is soft) waives with the
  value kept AS GIVEN and `force`/`waived` shown in provenance.
- **(j…j3)** leak scan on override text: dirty want/criterion rejected;
  clean text accepted AND the full directive set still passes the
  forbidden-token scan; natural-prose false-positive check.
- **(k…k4)** acceptance: frozen verbatim from the prior arc with held
  overrides rejected; no-prior → rejection with the fresh draw standing;
  frozen directive survives a re-steered neighbor (the `leaving` flank —
  the test first proves the neighbor change WOULD have shifted the
  directive, so it cannot pass vacuously); voyage_accepted freezes all.

### The validation harness — extended in place

`nov_4/scratch/validate_voyage_recipe.coffee` now applies the resolved
`chapter_overrides` (so an override edit is vetted against the EFFECTIVE
arc, no pipe run needed) and prints: review_gate / voyage_accepted /
accepted-chapter state, the override list, per-chapter provenance
(`field:source+force`), and every rejection with rule, severity, quoted
file→key source, and the allowed set. Demonstrated against tainaron with
a throwaway override block (situation 999 → the full rejection printout;
steered want → provenance line); the override file was restored
byte-exact. `~/claude_zone/VOYAGE_RECIPES.md` updated to point at both
the extended harness and the suite.

### Verified seeds, before and after (the Phase E requirement)

Full `{arc, filledArc, directives}` dumps for grain_run / tainaron /
siwa_road: BYTE-IDENTICAL to the Phase A pre-change baselines — across
the ENTIRE nov_16 delivery (A through E), a no-override, no-acceptance,
gate-off run is unchanged to the byte. **No change to report.** The
dev-probe suites also re-ran green (Phase A 25/25, Phase B 38/38), and
the relocated suite passes 33/33 on laptop and mini.

### Loose ends left deliberately

- Baseline dumps + dev probes live in `~/claude_zone/test/`
  (`voyage_override_probe.coffee`, `phasec_run_probe.coffee`,
  `nov17_baseline/`); the scratch pipe `writer/test/phasec_pipe` remains
  as live-run evidence. All session-local, delete freely.
- Open items flagged in the D entry stand: resume-after-accept needs a
  fresh/restarted launch to re-open, and episode-mode directives ignore
  per-chapter want (no live voyage affected).

---

## 2026-11-17 — nov_16 Phase D: accept — per-chapter freeze + whole-voyage promotion (DELIVERED, stops for review)

Work order: `~/claude_zone/nov_16/voyage.md` Phase D + Defaults #3. Files
changed: `novel_arc_generator.coffee`, `celarien_directive_ite.coffee`,
`celarien_generate_ite.coffee`, `celarien_stitch_ite.coffee` (+ acceptance
docs in `override/grain_run.yaml`). Synced to the mini + compile-checked
there. Phase E not started.

### Where acceptance is recorded (my call, as directed: reported here)

In the OVERRIDE FILE — the human's one edit surface, and acceptance is an
INPUT, which the portfolio ruling keeps out of `out/` (generated-only):

    run:
      accepted_chapters: [ch_0003, 7]   # per-chapter (bare numbers ok)
      voyage_accepted: true             # whole-voyage accept

Under `run:` so all four steps read one flag via the global params layer
(same plumbing as review_gate). Re-opening = removing a chapter from
`accepted_chapters` — an explicit human edit, nothing implicit.

### Freeze semantics (an accepted chapter is kept VERBATIM)

- **Arc record** — `novel_arc_generator` carries the accepted chapter's
  record verbatim from the prior `out/celarien_arc.yaml` (marked
  `accepted: true`; prior per-run `rejections` stripped). The freeze keeps
  the EFFECTIVE state — prior steering included. `chapter_overrides`
  targeting an accepted chapter are HELD before the draw and rejected with
  the new hard rule `chapter_accepted` (source: override/<voyage>.yaml →
  run.accepted_chapters). No prior record on disk → loud rejection record,
  the fresh draw stands.
- **Directive + spread** — `celarien_directive_ite` carries the prior
  `out/celarien_directives.jsonl` entry + filled-arc chapter verbatim. This
  matters beyond determinism: a rebuilt directive would shift when a
  NEIGHBOR is re-steered (the `leaving` flank reads the previous chapter's
  situation). Verified: ch_0002 re-steered, accepted ch_0003's directive
  hash unchanged.
- **Generated text** — kept by the existing resume; `regen_chapters` naming
  an accepted chapter is REFUSED loudly (text stays). An accepted-but-
  ungenerated chapter is frozen AS-IS: skipped by generation and excluded
  from the completion goal (so the loop can still park at done).
- **Audit** — already incremental; accepted chapters' verdicts are reused.
  (Audit verdicts are not themselves frozen content — judging never alters
  text or directive.)
- **voyage_accepted** — freezes ALL chapters (all overrides held/rejected),
  stops generation entirely (supersedes the review gate; marker
  `out/celarien_review.yaml: voyage_accepted`), parks the continuous loop,
  stops re-arming restart_here (nothing left to steer), and PROMOTES per
  the portfolio convention: the stitched `out/celarien_manuscript.md` is
  final as-is and the completion email fires with the chapters present
  (stitch `complete = present>=total OR voyage_accepted`; provenance line
  "accepted: whole voyage (N/M chapters present at accept)").

### Verification — LIVE on the real runner (scratch pipe, model-less)

- **D1 (per-chapter):** ch_0003 accepted; ch_0002 steered (situation 10
  applied); a NEW ch_0003 override held + rejected under `chapter_accepted`;
  frozen ch_0003 kept the prior run's override-B want + `accepted: true`;
  its directive hash BYTE-IDENTICAL to the prior run despite its `leaving`
  neighbor changing; seeded chapter text untouched.
- **D2 (whole voyage):** all 24 chapters frozen (lingering override held +
  rejected); marker `voyage_accepted`; restart_here NOT re-armed even with
  review_gate still true; full run ends `done` with ZERO LLM calls (audit
  reused the chapter's verdict; stitch promoted; email blanked in scratch).
- **D3 (released + freeze interplay):** regen REFUSED for accepted
  ch_0003 (text kept); accepted-ungenerated ch_0005 "frozen as-is —
  excluded from the generation goal"; generation then proceeded for
  unaccepted chapters (failing only on the scratch pipe's missing model —
  the release proof, as in Phase C).
- **D4 (re-open):** ch_0003 removed from accepted_chapters → its override
  applies again (no accepted marker); ch_0005 stayed frozen.
- **Regression:** three verified seeds BYTE-IDENTICAL (no acceptance set);
  Phase A (25/25) + Phase B (38/38) suites green; laptop + mini compile.

### Notes / flags

1. **Resume after accept:** a voyage-accepted run leaves every step `done`
   and (deliberately) does not arm restart_here — so a plain resume launch
   is a no-op. Re-opening therefore needs a FRESH run (or a step restart
   from the arc). Documented in the override file header. If Geemo wants
   re-opening to self-arm (arc step arms restart whenever the accepted set
   SHRANK since the prior arc), say so — small addition.
2. **Scratch-pipe discovery (pre-existing, not Phase D):** in a model-less
   pipe the AUDIT step fails at `createSession` the first time real chapter
   text exists (the judge call). Harmless in production (pipes have
   models); surfaced here because the probe seeds text. Noted for Phase E
   harness design.
3. **Promotion repeat:** as with the existing complete-arc behavior, a
   manual re-run of an accepted voyage re-fires the completion email
   (continuous mode parks, so in practice it sends once). Pre-existing
   semantics, unchanged.

### Next

Phase E (extend the validation harness + celarien test file with the
no-override regression, isolation, cascade, rejection classes, force, leak
scan; run the verified seeds before/after) awaits review of Phase D.

---

## 2026-11-17 — nov_16 Phase C: review gate + restart-from-arc (DELIVERED, stops for review)

Work order: `~/claude_zone/nov_16/voyage.md` Phase C. Files changed:
`writer/scripts/novel_arc_generator.coffee`, `writer/scripts/celarien_generate_ite.coffee`
(+ gate docs in `writer/override/grain_run.yaml`). Synced to the mini +
compile-checked there. Phases D–E not started.

### Mechanism chosen (after reading pipe_ui_runner §6 + the finish() path)

NO workaround was needed — the runner's native protocol covers the required
behavior exactly:

- **The stop.** `run: {review_gate: true}` in `writer/override/<voyage>.yaml`
  (global via `experiment.run` → `params/_global.yaml`, so both steps read
  one flag). `celarien_generate_ite` returns BEFORE any LLM call: existing
  actuals pass through untouched, `out/celarien_review.yaml` records
  `awaiting_review` (+ directive/generated counts), and `ui/loop_complete`
  is set so the continuous loop halts at the gate instead of spinning. The
  run ends `done` with the effective arc + directives on disk
  (out/celarien_arc.yaml, celarien_filled_arc.yaml, celarien_directives.jsonl).
- **The restart.** While gated, `novel_arc_generator` arms the runner's own
  restart protocol on itself: it saves memo key `restart_here:<stepName>`,
  which the runner's `finish()` consumes into `state/step-<name>.json`
  (`done + restart_here: true`). The next resume-launch finds it, deletes
  the arc step's AND all downstream state (the §6 sacred protocol), and
  re-draws from the then-current override file — edited `chapter_overrides`
  included. "At most one step carries restart_here" is honored: only the
  arc step ever arms, verified on disk.
- **The release.** Flip `review_gate: false` (Phase D's accept will do this
  properly) → next launch re-draws once more (same overrides ⇒ byte-identical
  arc, deterministic) and generation proceeds;
  `out/celarien_review.yaml.status` flips to `released` so the file never
  lies about a running generation.
- Gate off (the default) → no memo key, no marker file, no behavior change —
  the regression gate holds trivially.

### The human loop (target flow, as now wired)

1. Set `review_gate: true` in `override/<voyage>.yaml`, run the voyage.
2. Run ends at the gate; read `out/celarien_arc.yaml` (provenance +
   rejections inline) and the directives.
3. Edit `chapter_overrides`, re-run (plain resume). restart_here re-draws
   the arc from the edits, downstream state cleared, gate stops it again.
   Repeat.
4. Set `review_gate: false`, re-run → generation starts. (Phase D replaces
   this manual flip with accept + per-chapter freezing.)

### Verification — LIVE, on the real runner (not just the pure functions)

Headless harness `~/claude_zone/test/phasec_run_probe.coffee` drives
`runRecipe` exactly as `bootFusedNode` wires it (new Memo + meta loader)
against a scratch pipe `writer/test/phasec_pipe` (symlinked data/, own
override layer, NO model anywhere — a gated run must need none):

- **Run 1 (gated):** finished `done`; ZERO LLM calls (no model exists, so
  any call would have failed loudly); arc + filled arc + 24 directives on
  disk; override A applied with provenance; actuals `{}`; audit emitted 24
  unaudited skeletons without invoking the judge; stitch no-oped; state
  file shows `restart_here: true` on novel_arc_generator only;
  `celarien_review.yaml: awaiting_review`.
- **Run 2 (edit + resume):** runner logged `restart_here detected at
  startup: novel_arc_generator`, deleted arc + all 4 downstream state
  files; re-drawn arc carries override B (A gone) and the new ch_0007
  moving_lines override with cascade (`derived` recomputed) + provenance;
  gate stopped it again; restart re-armed.
- **Run 3 (released):** restart honored once more, review marker flipped to
  `released` (with `released_at`), and generation PROCEEDED past the gate
  into a real session attempt — failing only on the scratch pipe's missing
  model (`createSession: modelDir …${run.quantized_dir} missing`), which is
  the proof of release. The failure wrote `pipeline.json` and the next
  launch correctly halted on it — standard runner behavior, untouched.
- **Regression:** the three verified seeds remain BYTE-IDENTICAL (no
  overrides, gate off); Phase A (25/25) and Phase B (38/38) suites re-run
  green.

### Notes / flags

1. The gate lives INSIDE `celarien_generate_ite` before any LLM call —
   matching the work order's target flow ("stops at a review gate before
   any `celarien_generate_ite` LLM call"). A separate gate STEP was
   considered and rejected: a halting step would either fail the run
   (writes a `pipeline.json` death record the human must erase every
   cycle) or require a new always-on step in the base recipe — a
   structural change the fences discourage, for no added behavior.
2. `audit` and `stitch` still run after the gated generate (no-ops without
   text: the judge is never invoked, stitch is idempotent). The run
   therefore ends `done`, which keeps resume/continuous semantics clean.
3. In continuous mode the gate sets `ui/loop_complete`, so the loop parks
   at the review point instead of re-firing no-op draw cycles.
4. The scratch pipe `writer/test/phasec_pipe` (gitignored scratch) is left
   in place as evidence; delete freely.

### Next

Phase D (accept: per-chapter freeze + whole-voyage accept with portfolio
promotion) awaits review of Phase C.

---

## 2026-11-17 — nov_16 Phase B: override validation + rejection (DELIVERED, stops for review)

Work order: `~/claude_zone/nov_16/voyage.md` Phase B. Builds on Phase A (below).
One file changed: `writer/scripts/novel_arc_generator.coffee` (synced to the
mini + compile-checked there). Phases C–E not started.

### Behavior

Every override field is **accepted as given or rejected with a stated
reason — never silently adjusted.** Validation runs before apply, per field;
a rejected field changes nothing (the generated value stays) and every other
override in the file still applies, including siblings in the same chapter.

A rejection is recorded in the effective arc — `chapters.<key>.rejections`
(arc-level `rejections:` for unknown chapter keys) — AND printed in the run
log. Each record carries: chapter, field, `value_tried`, the rule id, its
severity, the rule's **source quoted as file → key**, the reason, and
`allowed:` (what the rule would have accepted from here, e.g. the literal
family array). Rejection messages are human-facing and may use planning
vocabulary; they live only in the arc artifact + log — the directive builder
never reads `rejections`, so they cannot enter a generator prompt.

### The rules (registry `OVERRIDE_RULES`, exported) — ALL HARD per the nov_16 defaults

| rule | source (file → key) | checks |
|---|---|---|
| `overridable_field` | novel_arc_generator.coffee → OVERRIDABLE_FIELDS | field name is one of the Phase A five |
| `chapter_exists` | out/celarien_arc.yaml → chapters | override key names a real chapter |
| `class_defined` | celarien_story_library.yaml → chapter_classes | class is library-defined |
| `situation_exists` | iching_situations.yaml → situations[].id | id present in the 64-entry library |
| `situation_in_family` | celarien_story_library.yaml → chapter_classes.`<class>`.internal.family | situation legal for the EFFECTIVE class (an accepted class override re-points the family check) |
| `moving_lines_mechanics` | iching_casting.yaml → selection.moving_lines | count_min–count_max (3–5) distinct positions in 1..6 (without replacement) |
| `moving_lines_order` | iching_casting.yaml → selection.moving_lines.order | written bottom_to_top; wrong order is REJECTED, never sorted |
| `hygiene_no_internal_vocab` | iching_casting.yaml → voice_policy.forbidden_surface_terms | override want/criterion text (it IS rendered) is leak-scanned: forbidden_surface_terms + all 64 name_internal slugs + the celarien_test static identifiers (glyph_binary, lepa, anima/ethos/pathos/logos, crew_env, internal:, …). English words that merely coincide with spread position names are NOT forbidden, per the documented leak-test policy |
| `contract_invariants` | celarien_story_library.yaml → chapter_contract.invariants | HARD, but concerns generated TEXT — enforced at the existing audit gate (`celarien_audit_ite` LLM judge; breach = regen trigger, violation_policy: regenerate). Not derivable from the Phase A override fields at arc time; listed so the inventory is complete. FLAG: if Geemo wants an arc-time check on override TEXT against the invariants, that is an LLM judgment, not a deterministic rule — say so and I'll propose a shape |

### The force mechanism (built; waives nothing yet)

Field form: `situation: {value: 21, force: true}` (plain scalar/array form
unchanged). Soft rule + force → accepted **as given**, provenance shows
`force: true` + `waived: [rule ids]`. Hard rule + force → still rejected,
`force_attempted: true` recorded in the rejection. A force marker on an
accepted field is always shown in provenance. No shipped rule is soft; the
waive path is proven in the probe by a probe-local severity patch.

### Candidate rules for later softening (from real rejections, Geemo's pick)

1. **`moving_lines_order`** — prime candidate: purely presentational (every
   consumer — bit-flip, captain axis — is order-independent).
2. **`moving_lines_mechanics` (count floor)** — the casting doc itself
   anticipates param-forced counts below 3 (`chaining.termination`: "zero
   moving lines (param-forced)"), so 1–2 lines may be a legitimate authored
   choice someday.
3. **`situation_in_family`** — a human may deliberately want an
   out-of-family hexagram for one chapter; the family is curation, not
   mechanics.
4. Never soften: `hygiene_no_internal_vocab` (the hygiene law is absolute),
   `contract_invariants` (hard regardless, per the work order), and the
   structural rules (`chapter_exists`, `class_defined`, `situation_exists`,
   `overridable_field` — forcing a reference to nonexistent data cannot work).

### Verification

- **Regression gate:** the three verified seeds (grain_run 3600085183,
  tainaron 4122582555, siwa_road 2337430182) remain BYTE-IDENTICAL with no
  overrides set (full arc + filledArc + directives dumps vs the Phase A
  baselines).
- **Phase B probe** (`~/claude_zone/test/voyage_override_probe.coffee`
  mode `phaseb`): 38/38 PASS — every rejection class (bad situation id,
  out-of-family, undefined class, each moving_lines mechanics violation,
  wrong order, hygiene leak on want AND criterion, unknown field, unknown
  chapter), record completeness (file+key source, allowed list = literal
  family array), rejected-changes-nothing, sibling-override-still-applies,
  mixed-file independence, force-on-hard (rejected + force_attempted),
  force-on-soft (accepted as given, unsorted, force+waived shown),
  valid-set-zero-rejections, force-shown-on-passing-field. Leak scan
  false-positive check: "He kept moving, lines of rigging taut." passes.
- **Phase A suite re-run:** 25/25 PASS after updating two probe picks that
  had used arbitrary situation ids — Phase B now (correctly) rejects
  out-of-family situations, so the probes pick family-legal ids.

### Next

Phase C (review gate before `celarien_generate_ite` + restart-from-arc)
awaits review of Phase B.

---

## 2026-11-17 — nov_16 Phase A: per-chapter override layer in the arc step (DELIVERED, stops for review)

Work order: `~/claude_zone/nov_16/voyage.md`. Phase A only; B–E not started.

### What was built

`novel_arc_generator` now reads a `chapter_overrides` param (default null) —
set in `writer/override/<voyage>.yaml` under the `novel_arc_generator:` block,
keyed by the arc's chapter keys:

    novel_arc_generator:
      chapter_overrides:
        ch_0003:
          class: pirates           # chapter class
          situation: 21            # hexagram id (the record's internal.situation)
          moving_lines: [2, 4, 6]  # the record's internal.moving_lines
          want: >-                 # per-chapter want (RENDERED)
            ...
          success_criterion: >-    # per-chapter criterion (RENDERED + audited)
            ...

- **Applied after the draw; never feeds the PRNG.** Per-chapter sub-streams
  were already seeded from baseSeed + chapter index only, so one chapter's
  override leaves every other chapter byte-identical by construction.
- **Cascade.** `situation` / `moving_lines` → re-derives `derived` (bit-flip),
  `weather` (situation trigrams), `captain_axis` (situation + lines).
  `class` → deterministic re-draw of the chapter under the new class (same
  per-chapter streams: situation from the new family, aperture, disturbances
  group). Explicit fields are applied LAST and never re-derived (an explicit
  `situation` survives a `class` re-draw — verified).
- **Provenance.** Every field an override touched gets
  `provenance[field] = {source: 'override'|'cascade', generated: <original>}`
  on the chapter record in the effective arc, so the unmodified draw is
  recoverable field-by-field from `out/celarien_arc.yaml` itself — no sibling
  artifact, no recipe change needed. A no-override run adds NO keys anywhere.
- **Per-chapter want/criterion** ride on the chapter record;
  `celarien_directive_ite.fillArc` prefers them over the voyage-level
  `spine.want` / `contract.criterion` (absent → voyage-level → situation-
  derived, exactly as before). The per-chapter criterion lands in
  `spread.sword.success`, so `celarien_audit_ite` grades against it with no
  audit-side change.

Files: `writer/scripts/novel_arc_generator.coffee` (override apply + provenance,
new exported `applyChapterOverrides`), `writer/scripts/celarien_directive_ite.coffee`
(per-chapter want/criterion preference in fillArc), `writer/override/{grain_run,
tainaron,siwa_road}.yaml` (commented worked example — grain_run carries the full
field list). Synced to the mini + compile-checked there same session.

### Verification

- **Regression gate:** full `{arc, filledArc, directives}` dumps for the three
  verified seeds — grain_run 3600085183, tainaron 4122582555, siwa_road
  2337430182 — BYTE-IDENTICAL before/after the change (no overrides set).
  nov_4 validate harness re-run: seed, class counts, want/criterion, leak scan
  all unchanged (CLEAN).
- **Scenario probe** `~/claude_zone/test/voyage_override_probe.coffee`
  (baselines in `~/claude_zone/test/nov17_baseline/`): 25/25 PASS —
  single-chapter isolation (arc + directives), want override rendering,
  situation cascade (derived/weather re-derived; untouched moving_lines kept),
  moving_lines cascade (weather correctly NOT re-derived — it depends only on
  the situation's trigrams), class re-draw lands in the new family,
  explicit-situation survives class re-draw, per-chapter criterion reaches
  spread + directive, no-override arc carries zero provenance keys.

### Decisions taken (flagging, not asking)

1. **Flat field names** in the override block (`situation`, `moving_lines` at
   the chapter level, not nested under `internal:`). "Exact names from the
   record shape" was read as field names, not nesting — a human steering file
   shouldn't have to reproduce the record's internal/top-level split. Trivial
   to change if Geemo wants strict record-shape nesting.
2. **moving_lines kept exactly as given** (not re-sorted bottom→top). Sorting
   would be a silent adjustment; the record convention is sorted, so Phase B
   can either reject unsorted input or declare order non-semantic. All
   consumers (bit-flip, captain axis) are order-independent.
3. **Provenance in-record** (per-field `generated:` copy) instead of a sibling
   pristine-arc artifact — satisfies "unmodified draw recoverable" with no new
   recipe artifact and keeps the no-override byte-identity trivial.
4. Phase A failure behavior (Phase B will convert these to rejection records):
   unknown chapter key → loud console.error, ignored; unknown field name →
   loud console.error, that field ignored; situation id not in the library →
   throw (same message shape generateChapter uses). Nothing is silently
   adjusted.
5. **Episode mode:** overrides apply there too (class re-draw preserves the
   beat role). CAVEAT flagged: per-chapter `want` does NOT enter episode-mode
   directive text — `buildEpisodeDirective` renders `spine.want` only. The
   three live voyages are classic-mode, so nothing current is affected.

### Divergence report (per the work-order fence)

The fence says "the puppeteer has its own copy of novel_arc_generator.coffee."
It no longer does — the puppeteer copies were retired 2026-11-03 (see that
entry). What remains puppeteer-side: `celarien_test.coffee` is BROKEN at
require time (`Cannot find module './novel_arc_generator'`) — pre-existing,
not from this change. Phase E should relocate/repoint that suite writer-side.

### Next

Phase B (validation + rejection records, hard/soft + `force`, candidate-rule
list) awaits review of Phase A.

---

## 2026-11-04 — incremental/resumable chapter generation (jahbini directive)

jahbini (final buyer of the text) clarified the intended architecture: the
voyage recipe runs on the **writer** to produce SPECIFICATIONS (draw +
directive); the puppeteer fans those to pipes in state=`graduated`, each of
which GENERATES the chapter text and is JUDGED FOR "JIM'S VOICE". Key
requirement: **do not generate all 24 chapters in one MLX generation.**

First slice delivered — chunked, resumable per-pipe generation (text out NOW):
- `celarien_generate_ite` rewritten: each run reads the already-written
  `out/celarien_chapter_actuals.yaml`, generates the next `chapters_per_run`
  (default 1) ungenerated chapters, merges, reports remaining. `max_chapters`
  is now the TOTAL cap across runs. The pipe is re-fired until the arc is
  complete (resumable after a crash; one bounded MLX call per run).
- `celarien_audit_ite` made incremental to match (reuses prior verdicts via
  new `priorByKey` arg; only judges newly generated chapters).
- `celarien_voyage.yaml` generate defaults: `chapters_per_run: 1`,
  `max_chapters: 24` (was `max_chapters: 3`).
- PROVEN on the laptop Qwen3-0.6B pipe, puppeteer-simulated: firing grain_run
  three times grew actuals 3→4→5→6, one chapter per fire; audit judged only
  the new chapter each time (1–6 verdicts, 7–24 skeletons). Laptop-only; mini
  unreachable 2026-11-04 → see ~/claude_zone/SYNC_PENDING.md.

STILL TO BUILD (the rest of the architecture): split the voyage into spec-only
(stop at directives/filled_arc) + a per-pipe generate recipe (restore
`celarien_run.yaml` from git); wire Jim's-voice judging (sat_story_ite / voice
tournament) per generated chapter; revive the fan-out orchestrator
(`celarien_fanout_ite`) to target state=`graduated` pipes.

---

## 2026-11-04 — chain cleanup (code only; no data/recipe-content changes)

Pure simplification of the voyage chain, output-preserving. No library,
iching, lepa, or voyage-recipe CONTENT touched; gates unchanged.

- **Weather/captain-axis logic single-sourced.** `novel_arc_generator`
  had INLINED copies of `trigramEnergy` / `readWeather` / `readCaptainAxis`
  (duplicating the "canonical" `situation_caster.coffee`). Deleted the
  inlined copies; `novel_arc_generator` now `require`s `situation_caster`
  and calls `sc.trigramEnergy|readWeather|readCaptainAxis`. Removed the
  unused `gloss_sky`/`gloss_sea` fields from `situation_caster`'s
  `readWeather` (dead output — 0 consumers repo-wide) and gave it an
  optional precomputed-`t2e` arg so the per-arc caller keeps its
  once-per-arc map. Net: ~45 duplicated lines gone, one home for the logic.
  VERIFIED byte-identical: 24-chapter `celarien_arc.yaml` AND
  `celarien_directives.jsonl` diff-clean vs pre-change baseline;
  `situation_caster_probe` 29/29; compiles + runs on laptop + mini.
- **Dead fanout-era recipes removed** (laptop + mini): `config/celarien_run.yaml`,
  `config/celarien_gen_only.yaml`, `override/celarien_run.yaml`. These were
  the peer-side split from the retired puppeteer fan-out model (superseded
  by the self-contained `celarien_voyage.yaml` on 2026-11-03). NOTE: the
  orphaned puppeteer `celarien_fanout_ite.coffee` still names `celarien_run`
  as its target recipe — if a writer-arc eval fan-out is ever revived, that
  recipe comes back from git, not from scratch. Git-tracked deletions
  (reversible); index untouched (jahbini owns staging/commits).
- **Minor hygiene:** dropped the unused `path` require in
  `celarien_directive_ite`; rewrote `celarien_generate_ite`'s stale
  directives-load comment (it described the deleted `celarien_run` fanout
  wiring) to describe the actual self-contained-voyage behavior. The
  dual load path (file-first via meta, then in-run artifact) was LEFT intact
  — it is battle-tested defensive code (the 2026-10-26 jsonl char-split fix)
  and is not "directive assembly".

### fs/js-yaml purge from the step scripts (jahbini correction, same day)

jahbini flagged that step scripts in recipes must NOT `require 'fs'` /
`require 'js-yaml'` — the memo-meta layer is the ONLY I/O + scheduling
plane (CONVENTIONS.md "`fs` stinginess" / "no direct I/O of any kind").
The violation was in the INLINE `require.main is module` standalone-probe
blocks of `novel_arc_generator` and `celarien_directive_ite` (they did
`yaml.load fs.readFileSync(...)`), plus three dead `fs`/`path`/`yaml`
requires in `celarien_audit_ite`. The step `action`s themselves were
already clean (data via `L.theLowdown` memo keys; arc via `L.need`).

- Removed the inline probe blocks and the `fs`/`js-yaml` requires from
  `novel_arc_generator` + `celarien_directive_ite`; removed the 3 unused
  requires from `celarien_audit_ite`. `celarien_generate_ite` was already
  clean. `novel_arc_generator` keeps `path` (sibling require of
  `situation_caster`, the established writer loader-module pattern) and
  `crypto` (pure seed hashing — not I/O).
- Standalone verification now lives OUTSIDE the recipe scripts, matching
  the `test/situation_caster_probe.coffee` pattern: a dev harness
  `~/claude_zone/test/celarien_dedup_harness.coffee` loads real data
  through the loader modules' fs-fallback (`iching.loadAll null` /
  `lepa.loadFramework null`) and drives the exported pure `generateArc` /
  `fillArc`. PROVED the step logic is unchanged: 24-chapter arc AND
  3-chapter directive sample byte-identical to the pre-purge baseline.
- Grep confirms zero real `fs`/`js-yaml` references across all five chain
  scripts; all compile on laptop + mini; synced.

Open from the 2026-11-03 entry still stands (writer-side authoring UI unbuilt).

---

## 2026-11-03 — VOYAGE relocated writer-side; spine.want/contract.criterion WIRED

Supersedes the old puppeteer-centric placement. Voyage is now a **writer**
mode recipe, sibling to `story.yaml` (jahbini: puppeteer only schedules
puppets; the draw is content → writer).

- **Draw scripts moved** puppeteer/scripts → `writer/scripts/`:
  `novel_arc_generator.coffee`, `celarien_directive_ite.coffee`
  (join the already-writer `celarien_generate_ite` / `celarien_audit_ite`).
- **Base recipe** `writer/config/celarien_voyage.yaml` = draw → directive →
  generate → audit (self-contained, no puppeteer fan-out). Structure only;
  it must NOT set creative params (include merge is `deepMerge(voyage, base)`
  with the BASE winning — so a voyage's values survive only because the base
  omits them).
- **Per-voyage recipes** `writer/config/{grain_run,tainaron,siwa_road}.yaml`
  `include: [celarien_voyage.yaml]` and set novel_arc_generator creative
  params (author_description seed, chapter_count, act_count, optional
  class_sequence, `want`, `success_criterion`). Per-voyage tuning layer:
  `writer/override/<voyage>.yaml`. Run via `control_override pipeline: <voyage>`.
- **spine.want / contract.criterion WIRED** (was the stubbed-out gap): the
  generator stores `arc.spine.want` + `arc.contract.criterion`; `fillArc`
  fills `mission` ← want and `success` ← criterion, with situation-derived
  text as fallback (absent ⇒ byte-identical to pre-wiring). Seeds unchanged
  (want/criterion do not feed the PRNG). Verified laptop + mini: grain_run
  3600085183, tainaron 4122582555, siwa_road 2337430182; leak-clean.
- **Retired** (laptop + mini): puppeteer `celarien_prep`/`celarien_cast`/
  `celarien_smoke_cast` recipes + `override/celarien_prep.yaml`, the moved
  draw scripts' puppeteer copies, `params/celarien_setup.yaml`, and the
  `celarien_setup.yaml` setupDoc bypass in the generator (recipe/override
  params via L.param are now the single authoritative source).
- **Puppeteer `/celarien` UI REMOVED** (2026-11-03, laptop + mini): deleted
  `ui/celarien.html`, the `handleCelarienPage` / `handleCelarienSetupRead` /
  `handleCelarienAuthorDescription` handlers + their routes in `ui/project.coffee`,
  and the `/celarien` nav links in plugin.js + the four standalone pages. Puppeteer
  holds no celarien surface now. (Running mini UI nodes keep the old routes in
  memory until their next reload; harmless — page gone, nav links gone.)
- **Voyage RESULTS viewer BUILT puppeteer-side** (2026-11-03): `/voyages` page
  (`puppeteer/ui/voyages.html`) + read-only reader `puppeteer/ui/voyage_scan.coffee`
  (`scanVoyages` / `readVoyageDetail`) + `/api/voyage_results` & `/api/voyage_detail`
  handlers in `project.coffee`, nav link added. Reads each writer pipe's portfolio
  `out/celarien_{arc,filled_arc,chapter_actuals,audit}.yaml` READ-ONLY and shows
  seed, spine want/criterion, class mix, per-chapter generated prose + audit verdicts.
  This is a VIEWER (puppeteer shows results), not a spec surface. Verified on the mini
  against 2 real portfolios (0.6B + 4B-instruct, seed 3054224746, 3 chapters each).
  Activates on the puppeteer UI node's next reload.
- **OPEN / loose ends:** (1) a writer-side voyage AUTHORING UI (the VOYAGE.md
  workbench) is still unbuilt — the old puppeteer panel was the only authoring
  surface and it's retired; authoring is CLI/recipe-edit until that page exists.
  (2) Orphaned puppeteer `celarien_smoke_ite.coffee` / `celarien_fanout_ite.coffee`
  remain for a possible future writer-arc-based eval fan-out; not wired.

---

## Phase 1 — loader + validation (COMPLETE, PASSES)

    [celarien] Phase 1 validator: PASS
      library version:  0.1-draft
      situations count: 64
      chapter_classes:  port_trade, games, pirates, crew_conflict, threshold
      pools:            scenes, characters, disturbances, soundings, bearings

Resolved 2026-09-20 after Geemo granted permission to fix
syntactic errors that came from Claude download conversion. One
fix applied: quoted the invariants bullet at line 218 whose
parenthetical contained an unquoted `mortal: false` that
`js-yaml` mistook for a nested mapping. No other library content
touched. Grep scan for similar `word: word` patterns in unquoted
scalar bullets returned this as the only instance.

Deliverable stands: `writer/scripts/celarien.coffee` +
`writer/GPT/story/celarien_status.md`. Gate `use_celarien_arc`
default off; no recipe wired.

Original block report preserved below for audit.

---

## Phase 1 — loader + validation (original blocker report)

**Deliverable:** `writer/scripts/celarien.coffee` — a memo-first
loader + shape validator + cross-file validator against
`iching_situations.yaml`. Follows the `writer/scripts/iching.coffee`
template exactly (readMetaOrFile, single-throw with all failures
listed at once, no production caller). Gate `use_celarien_arc`
default off — not yet referenced by any recipe.

**Status:** module written and syntax-checks clean. When run against
the current library, the module refuses to proceed because
`data/celarien_story_library.yaml` **fails YAML parse** before shape
validation can start.

### Blocker: YAML parse error at line 219

    216  chapter_contract:
    217    invariants:
    218      - crew survives (mortal: false cast cannot die, be maimed beyond
    219        recovery, or be written off the ship)

The YAML parser (`js-yaml`) reads `mortal: false` inside the
parenthetical as a nested mapping key on the next line, breaks with
`expected ':' after a mapping key (219:44)`.

Same issue is latent on any other unquoted bullet that contains a
`word: word` colon-space pattern. I have not scanned for others yet —
holding until Geemo decides fix policy (see questions below).

Per CELARIEN.md hard rule *"no edits to the library or the iching
data files. Schema problems are reported to celarien_status.md, not
silently fixed"* — no changes made to the library. This report
is the entire response.

### What the module DOES cover (once the library parses)

Phase 1 validation checks the module implements, ready to run:

1. **Top-level blocks present**: `world_bible`, `ship`, `cast`,
   `chapter_classes`, `aperture`, `spread`, `chapter_contract`,
   `acts`, `pools`.
2. **`chapter_classes.*.internal.family`** — every entry is int in
   `[1..64]`.
3. **Cross-file:** every id in every family exists in
   `iching_situations.yaml` `situations[].id`.
4. **`spread.{shield,sword}.*.source`** — every source string's
   dotted-path root is in `{chain, spine, cast, contract, pool}`.
   Compound sources ("cast.roster + spine.setting_state") split
   on `+` and each part validated separately.
5. **`chapter_contract`** — `invariants` non-empty array,
   `violation_policy` string, `fortune.palette` non-empty array,
   `fortune.rule` string, `audit` string.
6. **Pools** — every leaf entry carries a non-empty `text:`.
   Handles both shapes: flat (`pools.scenes.<slug>.text`) and
   one-level-nested (`pools.disturbances.<class>.<slug>.text`).
   Anything deeper is flagged as a shape violation.
7. **`aperture.values`** — non-empty array; `aperture.rule` string.

All failures accumulated and reported in a single throw so a human
sees the full punch list at once.

### Reproduction

    cd ~/writer && coffee scripts/celarien.coffee

Success output on a clean library will be:

    [celarien] Phase 1 validator: PASS
      library version:  0.1-draft
      situations count: 64
      chapter_classes:  port_trade, games, pirates, crew_conflict, threshold
      pools:            scenes, characters, disturbances, soundings, bearings

Current output:

    expected ':' after a mapping key (219:44)

### Questions for Geemo

1. **Fix policy on the parse error.** Two options I can see:
   a. Human/Geemo edits the library (quote the bullet, e.g.
      `- "crew survives (mortal: false cast cannot die, ...)"`),
      then Phase 1 re-runs.
   b. The rule *"no edits to the library"* is meant to keep the
      CLI agent from touching it; Geemo may choose to make this
      edit and unblock Phase 1.

   I am NOT unilaterally editing. Waiting for direction.

2. **Should I proactively scan the whole library for other
   colon-space patterns inside unquoted strings** and enumerate
   them in this status file (so any fix pass catches them all in
   one go), or wait until Geemo confirms scope?

3. **Directory home for celarien files.** I placed
   `writer/scripts/celarien.coffee` alongside `iching.coffee` and
   `lepa.coffee`. CELARIEN.md refers to `pipes/story/data/` in
   places (via `celarien_story_library.yaml` companion mention)
   but the actual library is at `writer/data/`. My module resolves
   via CWD/data → BASE/data → BASE/pipes/story fallback chain,
   matching iching.coffee. Confirm this is the intended home.

4. **Status file location.** I put this at
   `writer/GPT/story/celarien_status.md` (previously nonexistent).
   CELARIEN.md wrote "GPT/story/celarien_status.md" without a repo
   prefix. Confirm this is the right home; move if needed.

## Phase 2 — novel_arc_generator (COMPLETE, PASSES)

Deliverable: `writer/scripts/novel_arc_generator.coffee`.

**Deterministic.** No LLM. SHA-256 of `author_description` → uint32
seed → per-chapter/per-tag mulberry32 sub-PRNGs. Same author +
same params on any machine = same arc byte-for-byte. Verified:

    coffee scripts/novel_arc_generator.coffee > /tmp/arc1.yaml
    coffee scripts/novel_arc_generator.coffee > /tmp/arc2.yaml
    diff /tmp/arc1.yaml /tmp/arc2.yaml    # empty — byte-identical

Second sanity check: different `author_description` produces a
different arc (byte diff, expected).

**Gate.** `use_celarien_arc` default false. Step is a no-op when
off. No recipe wired.

**What the step emits (artifact `celarien_arc_json`):**

Top level:
- `celarien_arc_version: "0.1-draft"`
- `seed:` — the `author_description` and its `sha256_uint32`
  for the reader's audit trail
- `chapter_count`, `act_count`, `class_sequence`
- `chapters:` — one entry per chapter

Per-chapter record matches the format documented at the bottom of
the library:

    ch_0001:
      class: port_trade
      aperture: none
      internal:
        situation: 56
        moving_lines: [1, 3, 5, 6]
        derived: 17
      fortune: success
      passenger: null
      pool_draws:
        scenes:       [shrine_smoke_above_port, harbor_cranes_and_grain_dust]
        characters:   [captain_takes_a_bearing, athlete_weighs_his_advantage]
        disturbances: [price_that_is_too_good]
        soundings:    [sounding_cargo_unease]
        bearings:     [bearing_over_profit]

**Verified invariants on the sample arc** (24 chapters, 4 acts,
default `class_sequence`):

1. **Bit-flip → derived situation correct.**
   - ch_0001: situation 56 (`001101`), moving lines [1,3,5,6] →
     flipped bits (0,2,4,5) → `100110` → id 17 ✓
   - ch_0006: situation 64 (`010101`), moving lines [1,2,3,4,6] →
     flipped bits (0,1,2,3,5) → `101000` → id 36 ✓
2. **Threshold chapters carry a mythic aperture.** Every
   `class: threshold` (4 of 24) has aperture ∈ {oracle,
   underworld}. Non-threshold classes all have aperture=none.
3. **Fortune drifts landward.** Chapter-1 skews positive
   (success/riches), late chapters cluster on setback / defeat /
   bankruptcy. Mean-reverting: each chapter's noise is
   independent, target linearly drifts from 0 (chapter 1) to
   -1.5 (last chapter) — the "sea empire falling" pressure per
   `world_bible.series_axis.internal.drift: interface_to_land`.
4. **Class sequence policy.** Non-threshold cycle
   {port_trade, games, pirates, crew_conflict}; threshold at end
   of each act (positions 6, 12, 18, 24 for chapter_count=24 /
   act_count=4). Override with the `class_sequence` param.

**Sample arc preserved:**
`writer/GPT/story/samples/celarien_sample_arc_default_seed.yaml`
(648 lines, 24 chapters, default seed
"A Celarien voyage arc: standard demonstration seed.").

**Passenger left null in Phase 2.** The library has no populated
passenger name pool yet (`cast.captain.name = TBD_by_geemo`, no
`cast.passengers` block). Phase 3 or a Geemo passenger-authoring
pass will fill this. When a pool appears, add per-chapter seeded
passenger picks with the "at most one new named passenger per
waystone" invariant enforced.

**What Phase 2 does NOT do (as spec'd):**
- `spread:` block filling — Phase 3's spread assembler
- Any generator directive / render-safe strings
- Any audit of actuals vs plan — Phase 4

### Questions for Geemo (Phase 2 → Phase 3 handoff)

1. **Default `chapter_count`** = 24 (4 acts × 6 chapters). If a
   different default fits the intended season, name it.
2. **Threshold-position policy** = last chapter of each act. Some
   traditions place thresholds at act BOUNDARIES (act-1-to-act-2
   opener) rather than act tails. Confirm the tail policy or
   name the alternative.
3. **Fortune curve parameters** — I set landward drift target to
   -1.5 (chapter N) with per-chapter Gaussian noise σ=1.0. That's
   a guess to produce a visible drift without collapsing into
   pure defeat. Tunable, but the numbers are arbitrary; confirm
   or name replacements.
4. **Author-description input mechanism** — the step reads
   `author_description` as a param. Phase 3's UI textarea
   integration is where a human types this. For now, the
   standalone probe accepts `argv[2]` as a demo path. Fine, or
   plumb differently?

## Phase 3 — spread assembler + directive builder (COMPLETE, PASSES)

Deliverable: `writer/scripts/celarien_directive_ite.coffee`.

Also delivered alongside: **author_description setup panel** on
the writer UI (per Geemo's 2026-09-20 directive):

- Panel:    `writer/panels/celarien_setup.coffee`
- Renderer: `writer/ui/index.html` → `PANEL_CUSTOM_RENDERERS.celarien_setup`
- Endpoint: `POST /api/celarien_author_description` on writer UI
- Storage:  `<CWD>/params/celarien_setup.yaml` (per pipe)
- Gate `use_celarien_arc` NOT toggled from panel (kept as
  deliberate elsewhere-flip per CELARIEN.md invariant).

### The step

Reads: `celarien_arc_json` (Phase 2), `data/celarien_story_library.yaml`,
`data/iching_situations.yaml`.

Per chapter, fills the nine spread positions from their declared
sources (see the library's `spread:` block for the source names):

| position   | source                                | render                                                     |
|------------|---------------------------------------|------------------------------------------------------------|
| mission    | `spine.want`                          | current situation's `tension.need`                         |
| blocking   | `chain.field.tension.protection`      | current situation's `tension.protection`                   |
| leaving    | `chain.prev`                          | previous chapter's rendered `situation` (empty for ch 1)   |
| foundation | `cast.crew_core`                      | amazons + athlete `render:` (captain excluded — sword.grip has him) |
| arriving   | `chain.derived`                       | derived situation's rendered `situation`                   |
| grip       | `cast.captain_persona`                | captain's `persona` (public face)                          |
| crew_env   | `cast.roster + spine.setting_state`   | roster one-liner                                           |
| success    | `contract.criterion`                  | current situation's `stages[3]` (pivot-stage phrasing)     |
| tip        | `contract.fortune_draw`               | fortune palette word → prose one-liner                     |

Then builds a **generator directive** per chapter — render-safe
prose ready for callLLM. Assembly order:

1. Doctrine line (chapter-local color OK; no cross-chapter obligations)
2. Chapter frame (rendered situation.situation)
3. What is wanted / What holds it back (mission + blocking)
4. Leaving / arriving (chain flanks)
5. Foundation (crew) + grip (captain's face)
6. Aperture block (threshold chapters only — oracle voices shield-side
   as prophecy; underworld walks katabasis sword-side, descent /
   ordeal / return-changed)
7. Pool picks (scenes, characters, disturbances, soundings, bearings —
   rendered `text:` fields only)
8. Success + tip (contract closers)

Emits:
- `celarien_filled_arc_json` — Phase 2's arc extended with a filled
  `spread:` block per chapter (render-safe strings only)
- `celarien_directives_jsonl` — one JSON object per chapter with
  `chapter_key`, `class`, `aperture`, `directive` (the callLLM-
  ready prose)

Gate: same `use_celarien_arc` as Phase 2. Off = no-op.

### Verification

- **Compile:** three files (step, panel, ui_server changes) all
  syntax-check clean.
- **Determinism:** same `author_description` → byte-identical
  directives across two runs.
- **Hygiene scan:**
  ```
  grep -cE "situation:|moving_lines|glyph_binary|hexagram|LEPA|
    anima|animus|ethos|logos|pathos|axia" celarien_sample_directives.yaml
  → 0 hits
  ```
  No hexagram ids, no `internal:` keys, no spread position names,
  no LEPA terms leak into the directive.
- **Captain double-render bug:** fixed. First pass had captain
  persona appearing in both `foundation` (crew_core) and `grip`
  (captain_persona) — foundation now excludes captain and renders
  crew only.
- **Sample first-chapter directive:**

```
Chapter-local color is fine; do not mint cross-chapter
obligations, debts, wounds, or deaths.

The chapter's frame: The stranger passing through: no standing,
no home ground — survival by reserve, courtesy, and not settling
into what is not one's own.

What is wanted here: shelter, passage, and small wins on foreign
ground

What holds it back: modesty; a stranger's arrogance is quickly
punished

What is arriving: Following: leadership by adapting — to gain
followers one must first learn to follow, and choose whom to
follow with care.

Amazons aboard: Archers of the Pontic steppe, hired on the grain
run… The athlete passenger: A strong and amoral athlete working
the games circuit, aboard between contests…

Captain's face to the world: Reads as whim and luck: decisions
announced without argument, headings changed on no visible
evidence, and yet the ship comes home.

Scenes to draw on: Shrine smoke rising above the port town |
Grain dust and crane ropes over a crowded quay
…

The success this chapter would look like: Shelter and property
gained, but 'my heart is not glad'; not home.

How fortune actually lands: a modest gain that holds
```

Full 24-chapter directive sample preserved at:
`writer/GPT/story/samples/celarien_sample_directives.yaml`
(164 lines, first 3 chapters expanded).

### The panel

Appears on every writer pipe UI (small, always shown). Contents:

- `Author description` textarea — freeform text; SHA-256 of this
  drives every deterministic draw in the arc.
- `chapter_count` numeric input (default 24)
- `act_count` numeric input (default 4)
- `Save` button → `POST /api/celarien_author_description`
  → writes `params/celarien_setup.yaml`
- Gate indicator: reads current `use_celarien_arc` from the file
  and shows "gate ON / OFF." Panel does NOT toggle it. Deliberate.
- Last-saved timestamp shown.

To activate on a running writer UI: restart it (the new endpoint
+ panel need the server rewired). Panel loads via the existing
panel registry — no `ui_server.coffee` route change needed for
the endpoint delivery (existing `/api/panel/celarien_setup`
serves the read side); the WRITE path (POST /api/celarien_author_description)
is new and needs the server up-to-date.

### Questions for Geemo (Phase 3 → Phase 4 handoff)

1. **Panel visibility.** Currently shows on every pipe. If the
   panel should only appear on pipes tagged for the celarien
   story, name the flag/marker.
2. **`stages[3]` as success criterion.** I chose the fourth of
   six stages (bottom→top: 0..5 → I use index 3) as the "pivot
   stage" phrasing for `contract.criterion`. This is a design
   guess — the situation's stages describe how the situation
   MATURES, and stage 3 (past initial commitment, before
   overreach) reads well as "what would success look like at the
   pivot." If a different stage is canonical, name it.
3. **Aperture prose voice.** Oracle and underworld renders are
   drafted from CELARIEN.md's spec text. Both are one paragraph
   each, in the recipe's own voice. If Geemo wants the aperture
   to sound distinctly OTHER — a different register — say so.
4. **Katabasis grammar addition.** CELARIEN.md's Phase 3 spec
   calls for the katabasis shape (descent / ordeal /
   return-changed). I render it inline in the aperture block
   for underworld chapters. CELARIEN.md separately notes that
   `dramatic_grammars.yaml` may need an entry for katabasis —
   flagged there for Geemo's decision, not touched here.

## Phase 4 — audit + tests (COMPLETE, ALL PASS)

Deliverables:
- `writer/scripts/celarien_audit_ite.coffee` — the audit step. NEW
  file (not an edit to existing state_extractor.coffee), following
  CELARIEN.md's "no changes to jim/spy/... recipes." Celarien's
  audit has the OPPOSITE contract from jim's state_extractor: it
  emits an audit result and a regen trigger; it does NOT
  propagate actuals into any later chapter's plan.
- `writer/scripts/celarien_test.coffee` — the four-test suite,
  runnable standalone via `coffee`. Exit 0 on all pass.

### Audit contract

Reads:
- `celarien_filled_arc_json` (Phase 3 output, plan)
- `celarien_chapter_actuals_json` (optional; supplied downstream
  when the recipe wires celarien to a generator pipe)

Per chapter, three LLM-judged checks:
1. **Invariants intact** — the four chapter_contract invariants
   (crew survives, voyage continues, ≤1 mythic aperture, no new
   named characters beyond planned passenger).
2. **Success criterion** — met / honestly_missed / silent.
3. **Tip landed** — yes / no / reversed (planned fortune vs.
   actual chapter ending).

Emits `celarien_audit_json`, one entry per chapter:

    {
      chapter_key,
      planned: {class, aperture, fortune},
      invariants_intact:  bool,
      invariant_breaches: [ "..." ],
      success_criterion:  "met" | "honestly_missed" | "silent",
      tip_landed:         "yes" | "no" | "reversed",
      regen_needed:       bool,   # true iff invariants breached
      notes:              "..."
    }

Gate: `use_celarien_arc` (default false). Off = no-op.

**Hard invariant re-enforced in code:** the audit result MUST
NOT feed into any later chapter's plan. It's an artifact, an
alert, a regen trigger — never a state inheritance hook.

### Test results

    cd ~/writer && coffee scripts/celarien_test.coffee

    ✓ (a)  determinism — same seed yields byte-identical arc
    ✓ (a2) determinism — different seed yields different arc
    ✓ (b)  transformation — all 64 unique glyph_binary present
    ✓ (b)  transformation — every line-set bit-flip yields valid id
    ✓ (c)  leak — directives contain no internal vocabulary
    ✓ (c2) leak — no bare "situation: NN" hexagram-id leak
    ✓ (d)  gates-off — novel_arc_generator makes nothing gate-off
    ✓ (d2) gates-off — celarien_directive_ite makes nothing gate-off
    ✓ (d3) gates-off — celarien_audit_ite makes nothing gate-off

    9 passed, 0 failed

Notable: test (b) verified **2624 flips** (64 situations × 41
line-set subsets covering all C(6,3)+C(6,4)+C(6,5) choices) —
every single one resolves to a valid situation id. The iching
data is COMPLETE: all 64 unique glyph_binaries are present.

### Leak-test forbidden token list

Documented in the test source. Includes tokens that only appear
as planning vocabulary (never as natural English inside chapter
directives). NOT included: common English words that coincide
with position names (mission / blocking / leaving / arriving /
foundation / grip / crew_env / success / tip) — those would
false-positive on natural prose. The hygiene rule is about
label-as-key vocabulary, not English-word overlap.

Forbidden set: `glyph_binary`, `name_internal`, `moving_lines`,
`celarien_arc_version`, `sha256_uint32`, `kag_emotion_map`,
`anima_forward`, `ethos_forward`,
`ethos_hypertrophy_pathos_vacancy`, `logos_inputs`, `hexagram`,
`I Ching`, `iching_situations`, `iching_casting`, `king_wen`,
`\ninternal:`, `lepa_affinity`.

### Gates-off byte-identity: what "byte-identical" means here

None of the three celarien steps (novel_arc_generator,
celarien_directive_ite, celarien_audit_ite) are wired into any
existing recipe. So byte-identity to pre-celarien behavior is
trivially satisfied at the recipe level.

For future wiring, the tests verify the SUFFICIENT condition: the
gate guard is present as the first action line, checks
`use_celarien_arc` param (default false), and returns immediately
via `L.done()` before any `L.make` or `L.callLLM`. Verified via
source-scan against a known-good regex. Any recipe that inserts
these steps under a gate-default-off setting produces byte-
identical output to a recipe without them.

## Refactor — puppeteer/peer split (2026-09-20)

Per grand_scheme.md's step boundaries, celarien's phases split
across the two projects:

    puppeteer:  novel_arc_generator → celarien_directive_ite → celarien_fanout_ite → queue_run_ite
    peer:                                                                            celarien_generate_ite → celarien_audit_ite

**Puppeteer** (spine gen + directive assembly + fan-out orchestration):

    ~/puppeteer/scripts/celarien.coffee                (P1 loader + validator)
    ~/puppeteer/scripts/novel_arc_generator.coffee     (P2 arc gen)
    ~/puppeteer/scripts/celarien_directive_ite.coffee  (P3 spread + directive)
    ~/puppeteer/scripts/celarien_fanout_ite.coffee     (scp-push + queue build)
    ~/puppeteer/scripts/celarien_test.coffee           (9-test suite)
    ~/puppeteer/panels/celarien_setup.coffee           (Celarien Setup panel)
    ~/puppeteer/config/celarien_prep.yaml              (puppeteer recipe)
    ~/puppeteer/ui_server.coffee                       (POST /api/celarien_author_description, GET /api/celarien_setup)
    ~/puppeteer/ui/index.html                          (Celarien Setup panel client renderer)

**Peer/writer** (LLM generation + audit):

    ~/writer/scripts/celarien_generate_ite.coffee      (LLM generation per chapter)
    ~/writer/scripts/celarien_audit_ite.coffee         (P4 audit + regen triggers)
    ~/writer/config/celarien_run.yaml                  (peer recipe)

**Data (shared, single source of truth):**

    ~/writer/data/celarien_story_library.yaml
    ~/writer/data/iching_situations.yaml

The `celarien_fanout_ite` step scp-pushes two artifacts per target peer
pipe at fan-out time:

- `<peer>:<pipe>/params/celarien_directives.jsonl`  (Phase 3 output)
- `<peer>:<pipe>/params/celarien_filled_arc.yaml`   (planned spread
   for the peer's audit step)

The peer recipe declares these as source-only artifacts with the
canonical names (`celarien_directives_jsonl`, `celarien_filled_arc_json`)
so peer step keys stay identical to puppeteer's.

### Panel migration

Old writer-side celarien_setup panel (added 2026-09-20 morning)
REMOVED. The panel now lives on the puppeteer UI (port per pipeline/GPT/ports.md — 8000).

Endpoints on puppeteer:
- `GET  /api/celarien_setup`              — reads params/celarien_setup.yaml
- `POST /api/celarien_author_description` — writes params/celarien_setup.yaml

Reason for bespoke GET endpoint (not `/api/panel/celarien_setup`):
puppeteer's panel registry resolves BASE=EXEC through node_modules
symlinks and never scans `~/puppeteer/panels/`. The other puppeteer
panels (peer_pipes, queue_status) already use bespoke endpoints
for the same reason. Consistent pattern.

### Test suite re-run after refactor — all pass

    9 passed, 0 failed

Path updates: source-scan tests (d/d2) now read from
`~/puppeteer/scripts/` for the moved modules. Test (d3) still
reads `~/writer/scripts/celarien_audit_ite.coffee` (peer-side, unmoved).

## Wiring — gate lifted 2026-09-20

Geemo's directive: **lift the celarien gate and wire it into a
recipe.** Done.

### The new recipe

`writer/config/celarien.yaml` — a project-shared recipe that any
writer pipe can invoke via `pipeline: celarien` in its
control_override.yaml. Chain (strictly linear):

    novel_arc_generator      → celarien_arc_json
    celarien_directive_ite   → celarien_filled_arc_json + celarien_directives_jsonl
    celarien_generate_ite    → celarien_chapter_actuals_json
    celarien_audit_ite       → celarien_audit_json

All four steps get `use_celarien_arc: true` at recipe level.
Override to false in a pipe's `override/celarien.yaml` to disable
without removing steps.

### New step: celarien_generate_ite

`writer/scripts/celarien_generate_ite.coffee`. Loops over
directives, calls `L.callLLM` once per chapter with the
render-safe directive as user turn. Emits
`celarien_chapter_actuals_json` — the artifact
`celarien_audit_ite` reads for grading.

**Bounded first run: `max_chapters: 3`.** Caps LLM cost on the
first live invocation. Crank up in the pipe's
`override/celarien.yaml` once per-chapter cost is measured. Full
24-chapter runs are permitted; just knob it.

### author_description sourcing

`novel_arc_generator.coffee` now prefers
`<CWD>/params/celarien_setup.yaml` (the file the Celarien Setup
panel writes) over recipe-level `L.param('author_description')`.
Fallback keeps standalone/probe runs working. The panel is now
the canonical human-facing input.

### Existing pipelines untouched

No changes to `writer/config/story.yaml`, `spystory.yaml`, or any
of the jim/spy/chicago/new_orleans/strong library recipes. The
celarien recipe is a NEW file, satisfying CELARIEN.md's "no
changes to jim/spy/... recipes" invariant.

### Test suite re-run — all pass

    9 passed, 0 failed

    ✓ (a)  determinism — same seed yields byte-identical arc
    ✓ (a2) determinism — different seed yields different arc
    ✓ (b)  transformation — all 64 unique glyph_binary present
    ✓ (b)  transformation — every line-set bit-flip yields valid id
    ✓ (c)  leak — directives contain no internal vocabulary
    ✓ (c2) leak — no bare "situation: NN" hexagram-id leak
    ✓ (d)  gates-off — novel_arc_generator makes nothing gate-off
    ✓ (d2) gates-off — celarien_directive_ite makes nothing gate-off
    ✓ (d3) gates-off — celarien_audit_ite makes nothing gate-off

Verified: the gates-off tests STILL PASS even after lifting the
recipe-level gate. The step guards read `L.param('use_celarien_arc',
false)` which returns false when the step is called from any
recipe that doesn't set `use_celarien_arc: true` (i.e., the
existing story/spystory recipes). Celarien recipe sets it true;
everyone else defaults false. Byte-identity preserved.

### How to fire the celarien recipe

On any writer pipe with `run.model` set (i.e., any hf__qwen__*
pipe):

1. Type an author description into the pipe UI's Celarien Setup
   panel; hit Save. (This writes
   `<pipe>/params/celarien_setup.yaml`.)
2. Launch via the puppeteer's ad-hoc launch endpoint:

       curl -X POST http://localhost:8000/api/launch_recipe \
         -H 'Content-Type: application/json' \
         -d '{"pipe":"<pipe-name>","recipe":"celarien"}'

   (Same P1 endpoint used for SAT ladder launches.)
3. The runner walks the 4-step chain. Artifacts land in
   `<pipe>/out/celarien_*.{yaml,jsonl}`.
4. `celarien_audit_json` contains the per-chapter regen triggers
   and grades for the first 3 chapters (bounded by
   `max_chapters`).

### First-live-run advisory

I have NOT actually fired the recipe on the mini yet — this
handoff is code-complete but not runtime-tested end-to-end. The
per-chapter LLM cost is unknown; recommend firing on the smallest
capable pipe (hf__qwen__qwen3-0-6b) first with `max_chapters: 3`
to measure. If a chapter takes >2 min, drop the temperature or
the max_tokens.

## All four phases complete

- Phase 1 ✓ loader + validation (writer/scripts/celarien.coffee)
- Phase 2 ✓ novel_arc_generator (writer/scripts/novel_arc_generator.coffee)
- Phase 3 ✓ spread assembler + directive builder
  (writer/scripts/celarien_directive_ite.coffee)
  + author_description panel (writer/panels/celarien_setup.coffee,
  writer/ui_server.coffee POST endpoint, writer/ui/index.html renderer)
- Phase 4 ✓ audit step + tests
  (writer/scripts/celarien_audit_ite.coffee,
  writer/scripts/celarien_test.coffee)

All gates remain default off. No production recipes touched.
Ready for Geemo's wiring decisions.

### Cross-links to the grand scheme

Per `writer/GPT/story/grand_scheme.md`, the celarien pieces map to
the machine's flow as follows:

- Phase 2 → **step 2 spine generator (voyage mode)**
- Phase 3 → **step 3 directive assembler (voyage mode)**
- Phase 4 audit → **step 5 evaluation** (per-generation grading;
  cross-generation consistency is a separate future component)

The remaining grand-scheme gaps (mode selector UI, fan-out
orchestrator, cross-generation consistency scorer, side-by-side
edit panel, canonical-artifact promotion) are addressable in any
order once Geemo lifts the celarien gate and picks the next
build.

## Open items already flagged in CELARIEN.md (not touched here)

- Crew names: `cast.captain.name = TBD_by_geemo`; Amazons unnamed.
- Acts scaffold: four-goal-stones default, awaiting Geemo confirm.
- Katabasis grammar addition to `dramatic_grammars.yaml` — Geemo's
  call, not done unilaterally.

## 2026-12-04 — Pool deck-deal + library widening (directive-side repetition)

**Why.** The grain_run voyage (seed 3600085183, 24 chapters, 4B instruct on
the mini) read bland and repetitive. Half of that was sampling (see
`voice_findings_2026-12-04_penalties.md`); the other half was the brief.
Pools were seed-sized (soundings 2, bearings 2, disturbances 2 per class,
characters 7, scenes 7) and `novel_arc_generator` sampled each chapter
independently, so the arc drew `sounding_cargo_unease` and
`bearing_over_profit` 14 times each and `passenger_watches_the_wake` /
`captain_asks_the_first_question` (the two silence beats) 12 times between
them. The prose echoed the brief: "the profit was fair" in 14 chapters,
"said nothing" 21 times.

**Change 1 — `dealFrom` in `scripts/novel_arc_generator.coffee`.** Every
pool is dealt as a seeded deck across the voyage: chapter idx takes cards
(idx-1)·n … of an endless deal, each lap is its own seeded shuffle keyed
`baseSeed:deck:<pool>:<lap>`, and the lap seam is guarded so the first n
cards of a lap avoid the last n of the previous one. Disturbances deal from
a per-class deck (`disturbances:<class>`), mythic from its own. Still a
pure function of (seed, pool, idx): chapter_count changes and overrides
reshuffle nothing, so (f) isolation and the cascade contract hold. `pickN`
stays for situations and lines.

**Change 2 — `data/celarien_story_library.yaml` pools.** scenes 7→17,
characters 7→26 (captain beats that haggle, sing, row, laugh, lose temper;
Amazon, athlete, passenger and unnamed-crew beats), disturbances 6 per
class (threshold gets its own group of 4; mythic 5), soundings 2→10,
bearings 2→8. Every old slug and text kept verbatim. `data/` is gitignored
(writer/.gitignore:44) — there is no git copy of the pre-change file, but
nothing was removed from it.

**Effect on the three verified seeds** (chapters 24, 7 draws per chapter):

| seed | distinct slugs | max count | closest repeat |
|---|---|---|---|
| grain_run 3600085183 | 79 | 3 | 3 chapters |
| tainaron 4122582555 | 83 | 3 | 2 chapters |
| siwa_road 2337430182 | 80 | 3 | 2 chapters |

(before: 28 distinct, max 14, adjacent repeats routine.)

**Regression gate note.** This change deliberately alters `pool_draws`
(and therefore directives) for every seed once; situations, moving lines,
aperture, fortune, weather, captain_axis and casting are untouched. The
byte-identical-dumps gate from the Phase A–E override work no longer
holds against the nov17 baselines for pool fields; `celarien_test` (33)
passes on laptop and mini, (c) leak scan included. Treat the next clean
arc dumps as the new baselines.

**Live pipe consequence.** The mini's 4B pipe has 24 generated chapters
against the OLD directives and is not accepted. Its next grain_run launch
re-draws arc + directives under the new pools; existing chapter text is
kept by resume, so audit/stitch would run against directives the chapters
never saw. Either `voyage_accepted: true` to freeze that voyage as-is, or
start the next voyage fresh (new author_description, or reset).

**Still open — the constant frame.** Every one of the 24 directives
carries the same want ("feed the city … deny the land kings the proof"),
the same persona, roster and success criterion. The 4B model restates
them in nearly every chapter ("the strait crossed, not conceded"). Next
lever: render the voyage constants once (system prompt or chapter 1) and
give later chapters only what changed; and a short style clause against
the "not with X, but with Y" cadence and the closing aphorism.
