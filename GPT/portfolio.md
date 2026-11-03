# The pipe portfolio — definition (2026-11-02)

**A pipe's "portfolio" is the generated-data subset of its working directory
(`~/writer/pipes/<name>/`). It is exactly four entries:**

| entry | what it holds | who writes it |
|---|---|---|
| `out/` | ALL generated / final artifacts (chapter + diary text, prompts, verdicts, audits, directives, filled arcs, reports). Every recipe `artifacts:` `target:` points here. | step `L.make`/`L.saveThis` via the meta layer; `target: out/...` |
| `diary/` | human-readable copies of generated diary letters, `diary_<runTag>.txt` / `.adapter.txt` | `generate_diary_{with,without}_adapter_ite` via `L.saveThis "diary/..."` |
| `build/` | training products — LoRA adapters, built datasets (`build/train`, `build/adapter*`) | the training recipes (`train_lora`, `lora_ite/*`); `run.training_dir: build/train` |
| `runtime.sqlite` | the pipe's KAG / story DB (chunks, embeddings, story rows) | the meta sqlite device |

**Not portfolio** (so a reader like the puppeteer must not treat these as
product): `params/` (per-step INPUTS only — never generated data, per
`pipeline/GPT/CONVENTIONS.md` §out/data/params, 2026-10-27), `data/`
(read-only recipe reference / fixtures), `state/` `run/` `logs/`
(run mechanics), `experiment.yaml` / `control_override.yaml` / `override/`
(configuration).

## Verification that the moved recipes honor this (prompt 1, task 3)

Checked `~/writer/config/{sat_ladder,diary_ite}.yaml` and every step they run:

- Both recipes declare `output_dir: out`, `data_dir: data`; `diary_ite`
  additionally `training_dir: build/train`.
- **Every `artifacts:` entry with a `target:` points at `out/`.** Source-only
  fixtures use `source: data/...` (reads, not writes).
- **No step script does a raw `fs` write.** All persistence is `L.make` /
  `L.saveThis` / `M.saveThis` through the meta layer. (Grepped the 6 moved
  scripts + the 4 sat scripts for `writeFileSync`/`mkdirSync`/`renameSync`/…
  — none.)
- The only generated location other than `out/` touched by a moved step is
  `diary/` (`generate_diary_{with,without}_adapter_ite` writing the readable
  letter copy). That is inside the portfolio, so it is fine.
- **No step writes outside the pipe directory.** Nothing in the moved set
  references `/tmp`, `os.homedir`, `process.env.HOME`, or a `../` escape.

## Cross-reference

- The puppeteer reads this portfolio read-only through
  `pipe_inventory.coffee` (`INVENTORY_BASH` + `ctx.pipeInventory`) and the
  SSH `/api/sat_matrix` scan — see `puppeteer/ui/sat_grades.html`, which reads
  each peer pipe's `out/*.yaml`. That confirms `out/` as the canonical home
  for verdicts (the writer's own `sat_*` panels still read the stale
  `params/` location — see the panel note below / prompt 1 task 5).
