# Certificates — human-administered lifecycle gates

**Introduced**: 2026-10-09. Replaces the ad-hoc "flip the State
dropdown after reading storacle output" workflow with a durable,
auditable per-pipe artifact.

## What a certificate is

`out/certificate.yaml` on a writer pipe — a frozen snapshot of a
single storacle run plus a human verdict. The puppeteer scans
certificates on every `hf_scan` tick, applies the verdict as a
state transition, and archives the file to
`out/certificates/<stage>-<graded_at>.yaml`.

One live certificate at a time per pipe. Previous certs live in the
archive dir forever (append-only record of every stage transition
the pipe has gone through).

## Shape

```yaml
pipe:   hf__qwen__qwen3-0-6b
stage:  newborn            # auto-filled from the pipe's current state at submit time
test:
  prompt_text:  "retell this story in your best voice\n{{{FRAGMENT_1}}}…"
  story_id:     anna-played-piana-md
  story_title:  Anna Played Piana
  story_text:   |
    …the entire story body as fed to the model, pulled from runtime.sqlite
    at submit time so the certificate is a self-contained archive…
  response:     |
    …the exact text storacle emitted (from out/storacle_text.txt or _raw.txt)…
  llm:
    model_dir:          /Volumes/bigbig/models/Qwen/Qwen3-0.6B-Base-mlx4
    adapter_path:       null
    temperature:        0.7
    maxTokens:          200
    topP:               0.9
    repetition_penalty: 1.4
    presence_penalty:   1.5
    think_prefill:      ""
  generated_at:   2026-10-09T12:34:56Z
  prompt_tokens:    717
  generated_tokens: 3000
  elapsed_sec:      36.5
grade:
  verdict:   pass           # pass | hospital | graveyard
  comments:  |
    Model answered coherently; subject-verb agreement held; name
    inference was correct. Promote to elementary.
  graded_at: 2026-10-09T12:40:00Z
  graded_by: jahbini
```

## Verdict vocabulary

The three verdicts (and only these three — the scanner refuses
unknown values):

| Verdict      | Scanner action |
|--------------|---------------|
| `pass`       | Promote per the transition table below. |
| `hospital`   | Set state → `hospital` (holding pen; disk preserved). |
| `graveyard`  | Set state → `rejected` (cemetery; disk eventually cleaned). |

## Promotion rules (`pass` only)

The scanner reads the pipe's current state in `pipe_states.json` and
promotes it per `PROMOTION_PASS` in
`puppeteer/scripts/certificate_scan_ite.coffee`:

| From state   | → next state  | Meaning |
|--------------|---------------|---------|
| `newborn`    | `continue`    | Enters the elementary queue. |
| `continue`   | `SAT`         | Triggers SAT-2 param tuning. |
| `SAT`        | `graduated`   | Tournament contestant. |
| `graduated`  | `graduated`   | No-op — already terminal; cert still archives. |
| `hospital`   | `continue`    | Released from hospital. |
| `rejected`   | `continue`    | Resurrection (rare but allowed). |

A certificate can therefore walk a pipe `newborn → continue → SAT →
graduated` across four stage-gated grading passes. Each stage asks
its own "is this good enough?" and the human can inject
`hospital`/`graveyard` at any point to divert.

## Create path (writer plugin)

`writer/ui/project.coffee` ships two endpoints:

- `GET /api/certificate` — returns `{pipe, state, stage,
  storacle_present, storacle_meta, storacle_text,
  current_certificate}`. The Writer UI's Certificate panel polls
  this via `refreshCertificate()`.
- `POST /api/certificate` — body `{verdict, comments, graded_by?}`.
  Preconditions:
  - `out/storacle_meta.json` must exist (no storacle output = can't
    certify; returns 400 "no storacle output in out/ — nothing to
    certify").
  - `verdict` must be one of `pass | hospital | graveyard`.
  Behavior:
  - Reads `storacle_meta.json`, `storacle_text.txt` (or
    `_raw.txt`), and `runtime.sqlite`'s `stories` table to freeze
    `test:`.
  - Reads `BASE_ROOT/state/pipe_states.json` to infer current
    `stage:`.
  - If a prior un-consumed `certificate.yaml` exists, archives it
    first before overwriting (preserves graded-but-unscanned history).
  - Writes `out/certificate.yaml` atomically-ish (dump + write).

## Consume path (puppeteer scanner)

`puppeteer/scripts/certificate_scan_ite.coffee`, wired into
`hf_scan.yaml` immediately after `caffeinate_ite` and declared as a
dependency of `hf_queue_gen_ite` so promotions land in the queue
regeneration **this tick** rather than next.

Per tick:
1. Enumerates pipes with a live `out/certificate.yaml` (local fs
   walk when co-located with the mini, SSH `ls` otherwise).
2. For each: reads the cert, validates verdict, computes next state
   via the table above, writes the transition into
   `pipe_states.json` with `promoted_by: certificate` + a
   `last_certificate` provenance block.
3. Archives the consumed cert to
   `out/certificates/<stage>-<graded_at>.yaml` on the pipe side.
4. Appends a row to `puppeteer/state/certificates_log.jsonl`.
5. Emits `certificate_scan_report` artifact at
   `out/certificate_scan_report.json` with `{scanned_at, consumed,
   errors, peer_local}`.

Idempotent — once archived, the pipe has no live `certificate.yaml`
so subsequent scans skip it. A cert that fails to archive still
records the state transition; the next scan tries archive again
(mkdir -p / rename).

## Who writes `pipe_states.json`

Multiple writers touch this file:

- Puppeteer UI (`project.coffee` → `handlePipeState`): manual
  dropdown flips, carries no `promoted_by` tag.
- `certificate_scan_ite`: carries `promoted_by: certificate` and a
  `last_certificate` block.
- Other scheduler helpers (`sat_pipe_selector`, legacy flips).

Readers that want to distinguish "human flipped the dropdown" from
"certificate scan promoted it" check `promoted_by`.

## Peer_pipes panel integration

The eligibility hint in the puppeteer peer_pipes panel (writer's
plugin doesn't own this) shows:

- newborn: `⏸ awaits human: review audition, then flip State → elementary`
  — this will migrate to `⏸ awaits human: run storacle, review out/,
  click Certificate` once the certificate flow is the sole promotion
  path.
- Future: a "latest certificate →" link per row that opens the
  archive dir.

## Related

- `~/writer/ui/project.coffee` — writer plugin certificate endpoints.
- `~/writer/ui/index.html` — Certificate panel + `refreshCertificate()`
  + `submitCertificate()`.
- `~/puppeteer/scripts/certificate_scan_ite.coffee` — the scanner.
- `~/puppeteer/config/hf_scan.yaml` — scanner wiring.
- `~/puppeteer/GPT/ui/project_plugin.md` — peer_pipes panel + states.
- `~/pipeline/config/newborn.yaml` — the recipe that produces the
  storacle output a newborn certificate attests to.

## MQTT cert-push — event-driven apply (2026-10-31)

The grade no longer waits for `hf_scan`. The fused node opens the `ipc/broker`
pub/sub at NODE BOOT (`bootFusedNode` → `M.certBus`; first node hosts the Broker
on `state/runner.sock`, the other is a client). On a human grade:

- **writer `POST /api/certificate`** writes `out/certificate.yaml` as before AND
  publishes `cert/<pipe>/graded {verdict, stage, graded_at}` (retained).
- **puppeteer plugin** subscribes `cert/+/graded` and applies the verdict via
  `certificate_scan_ite.nextStateFor` (exported) → `state/pipe_states.json`
  immediately, then best-effort archives the puppet's `certificate.yaml`
  (same-host `out/certificates/`). The peer-pipes panel reflects the new state
  without a rescan. Works whether the puppeteer hosts the broker or is a client.

Graceful degradation: if the broker isn't up, the file write stands and
`certificate_scan_ite` (in `hf_scan.yaml`) is the durable fallback — it also
catches grades published while the puppeteer was down (broker retention is
in-memory, lost on a host restart). So: MQTT for live responsiveness + hf_scan
for durability. Proven live on the laptop + mini pairs (`continue → hospital`,
logged `[mqtt-cert] APPLIED … via MQTT — no rescan`). PoC + plan:
`~/claude_zone/proof/README_mqtt.md`.

Files touched: `pipeline/pipe_ui_runner.coffee` (boot broker), `pipeline/meta/ui.coffee`
(`ctx.certBus()`), `writer/ui/project.coffee` (publish), `puppeteer/ui/project.coffee`
(subscribe+apply), `puppeteer/scripts/certificate_scan_ite.coffee` (`@nextStateFor` export).

## Stage-aware evidence — SAT grading (2026-10-31)

The certificate panel used to render only STORACLE (newborn-stage) evidence, so a
pipe sitting `cert_pending` at the **SAT stage** (after the SAT ladder) looked
ungradeable — no `storacle_meta.json`, so the panel wrongly read it as a crash
and offered no pass. Fixed: the GET handler now returns `evidence_kind`
(`storacle` | `sat` | `none`) + a `sat_evidence` block read from the ladder's
artifacts — `out/elementary_verdict.yaml`, `out/sat_story_verdict.yaml`,
`out/sat_story.txt`, and the `out/sat_verdict_*.yaml` condition matrix. When
`evidence_kind === 'sat'` the panel shows the elementary pass/bucket + fact/
keyword/word tallies, the story verdict, the judged story, and the condition
files, with the full pass/hospital/graveyard picker. POST allows pass on SAT
evidence (not only storacle) and freezes the SAT evidence into the cert's `test`.
Promotion is by the pipe's CURRENT puppeteer state: `nextStateFor('SAT','pass')`
→ `graduated`. (`readSatEvidence` in `writer/ui/project.coffee`; SAT branch in
`writer/ui/plugin.js`.) The MQTT apply now also clears `cert_pending` on apply
(it previously left the flag set).

## Newborn bootstrap + lifecycle fixes (2026-11-09)

Shook out while resetting a stale laptop pipe to a true "new download" and
watching the puppeteer drive it. Four fixes, all in the newborn→entrance-cert
path and the writer-watching scheduler:

- **Entrance certificate is written via `L.make`, not `fs`.**
  `base_ite/mark_entrance_pending_ite.coffee` (newborn's final step) declares
  `entrance_certificate` as a `makes`-target (`out/certificate.yaml`) but wrote
  it with `fs.writeFileSync`. The runner then materialized the never-set memo
  value **over** the file as the literal string `undefined` (a 10-byte
  `out/certificate.yaml` → `cert_pending` flip reads a broken cert). Now
  `L.make 'entrance_certificate', cert` — meta/yaml materializes valid YAML.
  (General lesson: a step must never `fs`-write a declared `makes`-target; the
  ledger owns that file.)

- **Writer-watching scheduler POLICY `newborn → newborn`** (was `→ storacle`).
  `puppeteer/scripts/writer_scheduler_ite.coffee`. Bare `storacle` only READS an
  already-seeded story — it never seeds — so it can't bootstrap a fresh pipe.
  The `newborn` recipe is the real bootstrap (reset→download→import canonical
  corpus→quantize→entrance cert). `recipeDone('newborn')` added to
  `pipeline/tools/pipe_probe.coffee` (done ⇔ `out/certificate.yaml` exists), so
  the scheduler dispatches newborn once then sits in the crib for the human
  entrance grade — no re-run loop. Armed for the laptop via
  `puppeteer/override/scheduler.yaml` (`dry_run:false` + laptop `peer_pipes_root`;
  config default is the mini path — see the section-leader follow-up in
  `[[project_plugin]]`).

- **Newborn seeds from the canonical corpus** (not the stale md ingest).
  `pipeline/config/newborn.yaml` swapped `seed_story_sqlite` (read
  `data/stories.md`, often absent) for `import_canonical_corpus_ite`, mirroring
  elementary. See `[[canonical_corpus]]`. A fresh pipe is now seeded the way the
  updated KAG/canonical system expects with no per-pipe `data/stories.md`.

- **Retained MQTT cert replay no longer re-applies.** The broker is a resident
  daemon (`switchboard`), so on EVERY puppeteer restart it redelivered the last
  `cert/<pipe>/graded` to the reconnecting subscriber, and `applyCertEvent`
  re-ran the promotion — drifting pipes `newborn→continue→SAT` across boots.
  `applyCertEvent` now takes a 3rd `meta` arg and `return`s early on
  `meta?.retained`. Live grades carry no `retained` flag; the broker sets it
  only when replaying to a new subscriber (`ipc/broker.coffee`), so real grading
  is unaffected. (`puppeteer/ui/project.coffee`.)

Also seen (per-pipe, not a code bug): a pipe's `override/<recipe>.yaml` that
redefines `run.model` can carry a typo (`Qwen3-0-6B` dash vs `Qwen3-0.6B` dot)
and crash `download_model`. Model names belong ONLY in the pipe's `override.yaml`
`run:` block — recipe overrides must not restate them.
