# Voice findings — repetition penalties on the grain_run voyage, 2026-12-04

Pipe `hf__qwen__qwen3-4b-instruct-2507` on the mini. The 2026-12-02
24-chapter voyage read bland: dead similes, "He said nothing" everywhere.
Cause #1 was mechanical: `celarien_generate_ite` never forwarded any
repetition control to `callLLM`, so every chapter sampled at the session
defaults (repetition 1.0, presence 0, temp 0.85, top_p 0.9).

Fix: the step now reads `repetition_penalty`, `repetition_context_size`,
`presence_penalty` (override-able per pipe) and logs the sampling line once
per run. Probe: pipe `override/grain_run.yaml` set 1.2 / 256 / 0.5 and
re-rolled ch_0002 alone (`regen_chapters: "2"`, since cleared). Baseline
kept at `out/celarien_chapter_actuals.pre_penalty_20261204.yaml`.

## ch_0002, before → after (one sample each, so treat as direction not size)

| tic | before | after |
|---|---|---|
| words | 1262 | 1071 |
| "said nothing" | 1 | 0 |
| "He did not" | 9 | 4 |
| "did not need to" | 3 | 1 |
| " like a " | 9 | 2 |
| " as if " | 7 | 3 |
| "not with … but with" | 3 | **7** |
| "a kind of" | 0 | 2 |

Surface repetition roughly halved to thirded. The antithesis cadence
("not with haste, but with a kind of measured grace") went UP: a token
penalty pushes the model off exact repeats, not off a rhetorical frame,
and the frame is this model's house style. The aphoristic close survived
unchanged.

## Whole-voyage counts (pre-penalty, 28,322 words)

"He did not" 88 · "did not speak" 41 · "not with" 38 · "not because" 18 ·
"did not need to" 15 · "said nothing" 21 · " like a " 132 · " as if " 131.

## The brief feeds the silence

The directives themselves carry the tic. In 24 directives: "profit is
fair" 14, "silence" 7, "watching the wake" 5, "said nothing" 3. Sources
in `data/celarien_story_library.yaml`: captain-axis lines "weighs the
moment in silence before answering" (l.276), "stands too long watching
the wake" (l.294), disturbance "Someone has counted the rations twice and
said nothing" (l.313), and the inner sounding "The hold is full and the
profit is fair" recurring in 14 of 24 chapters. Sampling cannot remove
what the prompt asks for; the next lever is library-side variety and a
per-voyage no-repeat on inner soundings.

## Also noticed

Character names are not pinned across chapters (captain Aelius Vorn →
Veyra; Amazon Thalassa / Lyra / Kaela). Separate continuity issue.

## Recommendation

Keep repetition 1.2 / ctx 256; presence 0.5 is optional (mild). Do not
raise presence to the simplify step's 1.5 for prose. Then work the
directive side.

## Follow-through (same day): directive side

Done in `celarien_status.md` § 2026-12-04: pools dealt as seeded decks and
the library widened (soundings 10, bearings 8, disturbances 6 per class,
characters 26, scenes 17). Max draw count per voyage 14 → 3, no slug in
two adjacent chapters. Not yet regenerated on the mini.
