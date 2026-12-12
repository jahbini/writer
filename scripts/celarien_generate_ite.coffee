###
  celarien_generate_ite.coffee — Chapter-by-chapter generator for the
  Celarien recipe. Reads the Phase 3 directives artifact and calls
  L.callLLM once per chapter, accumulating actual chapter texts.

  Reads:
    celarien_directives_jsonl  — one JSON per line, from Phase 3
                                 { chapter_key, class, aperture, directive }

  Emits:
    celarien_chapter_actuals_json  — { <chapter_key>: <actual_text> }
                                     — the artifact celarien_audit_ite
                                     reads to grade each chapter.

  Params (all L.param, override-able):
    quantized_model_dir  — model dir (defaults ${MODELS}/${run.model}-mlx4)
    adapter_dir          — optional LoRA
    temperature          — default 0.85 (novelistic)
    top_p                — default 0.9
    repetition_penalty   — default 1.0 (off). HF-style multiplicative penalty
                           over the last repetition_context_size tokens;
                           1.15-1.3 breaks "He said nothing" and 4-token loops.
    repetition_context_size — default 128 tokens.
    presence_penalty     — default 0 (off). Constant logit subtract on every
                           token already emitted this chapter. Mild values
                           only (<= 0.6): it penalises function words too.
    max_tokens           — default 1500 per chapter
    max_chapters         — default 3 (bounded first run; crank up in
                           the pipe override once you know the cost)
    system_prompt        — default "You are writing a chapter of a
                           maritime series..."

  Gate: use_celarien_arc (same as the rest of the celarien pipeline).
  Off = no-op.
###

# "ch_0003", bare "3", array, or comma/space list → canonical chapter keys
# (nov_16 Phase D acceptance; same shape regen_chapters already accepts).
parseChapterList = (raw) ->
  keys = []
  add = (x) ->
    s = String(x ? '').trim()
    return unless s.length
    keys.push(if /^\d+$/.test(s) then "ch_#{s.padStart(4, '0')}" else s)
  if Array.isArray(raw) then add(x) for x in raw
  else add(x) for x in String(raw ? '').split(/[\s,]+/)
  keys

stripText = (rawText, seed = null) ->
  s = String(rawText ? '')
  m = s.match /[\s\S]*<\/think>\s*([\s\S]*)$/
  s = m[1] if m
  s = s.replace(/<\|im_end\|>[\s\S]*$/, '').trim()
  # Defensive: a NON-thinking (instruct) model can echo the prefilled
  # steer seed verbatim at the head of its answer instead of treating it
  # as hidden reasoning. If the seed appears leading, cut through it.
  if seed? and seed.length and (j = s.indexOf(seed)) >= 0 and j < 8
    s = s.slice(j + seed.length).trim()
  s

callWithThinkRescue = (L, llmArgs) ->
  resp = await L.callLLM llmArgs
  raw = String(resp?.rawText ? resp?.text ? '')
  # Closed think block → a thinking model finished reasoning; keep it.
  return raw if raw.indexOf('</think>') >= 0
  # No OPEN think block either → a NON-thinking (instruct) model that simply
  # answered. Do NOT rescue: re-prompting past an injected </think> makes
  # stripText keep only the truncated continuation while DISCARDING this
  # complete answer — the 2026-11-05 chapter-truncation / mid-stream bug. Take it.
  return raw unless raw.indexOf('<think>') >= 0
  # Opened <think> but ran out of budget before closing → genuinely stuck
  # mid-reasoning; force the close and continue (thinking models only).
  rescue = "\n\nOK, time is up. Answering now.\n</think>\n\n"
  args2 = Object.assign {}, llmArgs,
    prompt:    llmArgs.prompt + raw + rescue
    maxTokens: Math.max(400, Math.floor((llmArgs.maxTokens ? 512) / 2))
  resp2 = await L.callLLM args2
  raw2 = String(resp2?.rawText ? resp2?.text ? '')
  raw + rescue + raw2

@step =
  desc: "Celarien chapter generator — one callLLM per directive"
  action: (L) ->
    unless L.param('use_celarien_arc', false) is true
      console.log "[celarien_generate_ite] gate use_celarien_arc=false — skipping"
      L.done()
      return

    # The directive step (celarien_directive_ite) makes
    # `celarien_directives_jsonl` with target out/celarien_directives.jsonl,
    # so in the self-contained voyage recipe the directives are available
    # both as the on-disk jsonl file and as the in-run artifact. Read the
    # file via the meta layer first (parsed jsonl → array of objects),
    # falling back to the in-run artifact. jsonl meta may return either an
    # array or the raw string, so handle both below.
    raw = null
    try
      raw = L.theLowdown('out/celarien_directives.jsonl')?.value ? null
    catch _err
      raw = null
    unless raw?
      raw = await L.need 'celarien_directives_jsonl'
    directives = []
    if Array.isArray(raw)
      directives = raw.filter (r) -> r? and typeof r is 'object'
    else
      for line in String(raw ? '').split(/\n/)
        trimmed = line.trim()
        continue unless trimmed.length
        try
          directives.push JSON.parse(trimmed)
        catch _err
          null

    # Loud signal on starvation — the most common "silent failure" is an
    # empty/garbled directives artifact (e.g. shipped as `[object Object]`
    # or char-split). Don't throw (empty is a valid state), but make it
    # impossible to miss in the log instead of logging a cheery "0 of 0".
    if directives.length is 0
      console.error "[celarien_generate_ite] ⚠️  0 directives parsed from celarien_directives_jsonl — NOTHING to generate. Check the directives artifact is valid JSONL. Emitting an empty actuals map."

    # ── Acceptance (nov_16 Phase D) ─────────────────────────────────
    # voyage_accepted: the voyage is final — EVERY chapter frozen, no
    # generation at all (supersedes the review gate), continuous loop
    # parked. Per-chapter acceptance is handled in the loop below.
    acceptedKeys   = parseChapterList L.param('accepted_chapters', null)
    voyageAccepted = L.param('voyage_accepted', false) is true
    acceptedSet    = new Set(acceptedKeys)
    if voyageAccepted
      existing = {}
      try
        prev = L.theLowdown('out/celarien_chapter_actuals.yaml')?.value
        existing = prev if prev? and typeof prev is 'object' and not Array.isArray(prev)
      catch _err
        existing = {}
      generatedCount = (k for own k, t of existing when t? and String(t).trim().length).length
      console.log "[celarien_generate_ite] ✅ VOYAGE ACCEPTED — all #{directives.length} chapter(s) frozen (#{generatedCount} generated); no generation. Re-open by removing voyage_accepted from override/<voyage>.yaml."
      L.saveThis 'out/celarien_review.yaml',
        status:     'voyage_accepted'
        directives: directives.length
        generated:  generatedCount
        at:         new Date().toISOString()
      try L.saveThis 'ui/loop_complete', true catch then null
      L.make 'celarien_chapter_actuals_json', existing
      L.done()
      return

    # ── Review gate (nov_16 Phase C): stop BEFORE any LLM call ──────
    # run.review_gate: true (writer/override/<voyage>.yaml) holds generation
    # while the human reviews out/celarien_arc.yaml, celarien_filled_arc.yaml
    # and celarien_directives.jsonl (all on disk — the draw and directive
    # steps already ran) and edits chapter_overrides. novel_arc_generator has
    # armed restart_here on itself, so every re-run re-draws from the edited
    # overrides and lands back at this gate. Flip review_gate off (Phase D:
    # accept) to release generation. Existing actuals pass through untouched;
    # ui/loop_complete stops the continuous loop from spinning on the gate.
    if L.param('review_gate', false) is true
      existing = {}
      try
        prev = L.theLowdown('out/celarien_chapter_actuals.yaml')?.value
        existing = prev if prev? and typeof prev is 'object' and not Array.isArray(prev)
      catch _err
        existing = {}
      generatedCount = (k for own k, t of existing when t? and String(t).trim().length).length
      console.log "[celarien_generate_ite] ⏸ REVIEW GATE — generation held before any LLM call (#{directives.length} directive(s) staged, #{generatedCount} chapter(s) already generated). Review out/celarien_{arc,filled_arc}.yaml + celarien_directives.jsonl, edit chapter_overrides in override/<voyage>.yaml, re-run; set review_gate: false to generate."
      L.saveThis 'out/celarien_review.yaml',
        status:         'awaiting_review'
        stopped_before: 'celarien_generate_ite'
        directives:     directives.length
        generated:      generatedCount
        at:             new Date().toISOString()
      try L.saveThis 'ui/loop_complete', true catch then null
      L.make 'celarien_chapter_actuals_json', existing
      L.done()
      return

    # Gate off: if a prior gated run left an awaiting_review marker, flip it
    # so out/celarien_review.yaml never lies about a released run.
    try
      rv = L.theLowdown('out/celarien_review.yaml')?.value
      if rv? and rv.status is 'awaiting_review'
        L.saveThis 'out/celarien_review.yaml', Object.assign({}, rv, {status: 'released', released_at: new Date().toISOString()})
    catch _err
      null

    modelDir = L.param 'quantized_model_dir', L.param('model_dir', null)
    throw new Error "[celarien_generate_ite] quantized_model_dir required" unless modelDir?
    adapter    = L.param 'adapter_dir', null
    # Apply the LoRA adapter only on the FINAL beat (the reception) when
    # adapter_final_only is set — base model carries beats 1-4, the adapter
    # polishes the closing. Off → adapter (if any) applies to every chapter.
    adapterFinalOnly = L.param('adapter_final_only', false) is true
    temp       = Number L.param('temperature', 0.85)
    topP       = Number L.param('top_p', 0.9)
    repPen     = Number L.param('repetition_penalty', 1.0)
    repCtx     = Number L.param('repetition_context_size', 128)
    presPen    = Number L.param('presence_penalty', 0)
    maxTok     = Number L.param('max_tokens', 1500)
    # Incremental generation (the writer pipe completes the book one bounded
    # MLX generation at a time, never 24-in-one-process):
    #   chapters_per_run — how many NEW chapters to generate THIS run (default 1)
    #   max_chapters     — TOTAL cap across runs (how much of the arc to ever
    #                      generate; default = the whole arc)
    # Each run reads the already-written actuals, generates the next ungenerated
    # chapter(s), merges, and reports how many remain. The pipe is re-fired (by
    # the puppeteer / scheduler) until the arc is complete — resumable after a
    # crash, and naturally fannable across graduated pipes.
    perRun     = Math.max 1, Number(L.param('chapters_per_run', 1))
    totalCap   = Number L.param('max_chapters', directives.length)
    totalCap   = directives.length unless Number.isFinite(totalCap) and totalCap > 0
    totalGoal  = Math.min totalCap, directives.length
    sysPrompt  = L.param 'system_prompt',
      "You are writing one chapter of a serial maritime story about the ship Celarien, a trireme carrying an ensemble crew through the last years of the sea empire. Third person past tense. Prose, no headings. Follow the directive."

    # Resume: start from whatever this pipe has already generated (persisted in
    # out/celarien_chapter_actuals.yaml across runs — fresh-run never clears out/).
    existing = {}
    try
      prev = L.theLowdown('out/celarien_chapter_actuals.yaml')?.value
      existing = prev if prev? and typeof prev is 'object' and not Array.isArray(prev)
    catch _err
      existing = {}
    actuals = Object.assign {}, existing
    isDone  = (t) -> t? and String(t).trim().length > 0
    doneKeys = -> (k for own k, t of actuals when isDone(t))

    # Rewrite an arbitrary chapter: `regen_chapters` lists chapters to drop from
    # the resumed set so the loop regenerates them (one bounded fire each — a
    # fresh sample). Accepts "ch_0012", a bare number ("12"), a comma/space list,
    # or a yaml array. Empty = resume normally. The UI surfaces this as a Run-panel
    # text field (celarien_voyage.yaml: regen_chapters: [UI_textarea, '']).
    regenParam = L.param('regen_chapters', '')
    regenKeys = []
    addRegen = (x) ->
      s = String(x ? '').trim()
      return unless s.length
      regenKeys.push(if /^\d+$/.test(s) then "ch_#{s.padStart(4, '0')}" else s)
    if Array.isArray(regenParam) then addRegen(x) for x in regenParam
    else addRegen(x) for x in String(regenParam).split(/[\s,]+/)
    for k in regenKeys when actuals[k]?
      # Acceptance (nov_16 Phase D): a frozen chapter's text is kept even
      # against an explicit rewrite request — re-opening is a human edit.
      if acceptedSet.has(k)
        console.error "[celarien_generate_ite] regen REFUSED for #{k} — chapter is ACCEPTED (frozen). Remove it from run.accepted_chapters to re-open."
        continue
      delete actuals[k]
      console.log "[celarien_generate_ite] regen requested: cleared #{k} for rewrite"

    # Accepted-but-ungenerated chapters are frozen AS-IS — excluded from the
    # generation goal so the arc can still complete (and park the loop)
    # without ever generating them.
    frozenPending = (d for d in directives when acceptedSet.has(d.chapter_key) and not isDone(actuals[d.chapter_key])).length
    if frozenPending
      totalGoal = Math.max 0, totalGoal - frozenPending
      console.log "[celarien_generate_ite] #{frozenPending} accepted-but-ungenerated chapter(s) frozen as-is — excluded from the generation goal"

    useSteer = L.param('use_lepa_steer', false) is true
    console.log "[celarien_generate_ite] sampling: temperature=#{temp} top_p=#{topP} repetition_penalty=#{repPen} (ctx #{repCtx}) presence_penalty=#{presPen} max_tokens=#{maxTok}"
    madeThisRun = 0
    for d in directives
      break if madeThisRun >= perRun                 # one bounded run's worth
      break if doneKeys().length >= totalGoal        # whole arc (or cap) done
      continue if isDone(actuals[d.chapter_key])     # already generated — skip
      if acceptedSet.has(d.chapter_key)              # accepted + ungenerated:
        console.log "[celarien_generate_ite] #{d.chapter_key} is ACCEPTED (frozen) — skipping generation"
        continue
      # Gated LEPA steer: a CLOSED <think> seed at the assistant turn head
      # (the beat-level lever). Default off → byte-identical to the pre-LEPA
      # baseline. Closed (not open) so a NON-thinking instruct model can't
      # trail the seed into visible prose; we skip the think-rescue when
      # seeded (there is no open think to rescue) and defensively strip any
      # verbatim echo. Thinking models simply see thinking already done.
      steerText = if useSteer and d.steer? and String(d.steer).trim().length then String(d.steer).trim() else null
      steerSeed = if steerText? then "<think>\n#{steerText}\n</think>\n\n" else ""
      prompt = "<|im_start|>system\n#{sysPrompt}<|im_end|>\n<|im_start|>user\n#{d.directive}<|im_end|>\n<|im_start|>assistant\n#{steerSeed}"
      llmArgs =
        op:          'generate'
        modelDir:    modelDir
        prompt:      prompt
        maxTokens:   maxTok
        temperature: temp
        topP:        topP
        repetition_penalty:      repPen
        repetition_context_size: repCtx
        presence_penalty:        presPen
        raw:         true
      # adapter_final_only → only the reception beat (or the last chapter if a
      # non-episode run) gets the adapter; otherwise every chapter does.
      isFinalBeat = (d.beat?.role is 'reception') or (not d.beat? and d is directives[directives.length - 1])
      useAdapter  = adapter? and (not adapterFinalOnly or isFinalBeat)
      llmArgs.adapterPath = adapter if useAdapter
      console.log "[celarien_generate_ite] #{d.chapter_key} using adapter #{adapter}" if useAdapter
      raw =
        if steerText?
          r = await L.callLLM llmArgs      # think pre-closed → no rescue
          String(r?.rawText ? r?.text ? '')
        else
          await callWithThinkRescue L, llmArgs
      actuals[d.chapter_key] = stripText raw, steerText
      madeThisRun += 1
      console.log "[celarien_generate_ite] generated #{d.chapter_key} (#{d.class}/#{d.aperture}) chars=#{actuals[d.chapter_key].length} — #{doneKeys().length}/#{totalGoal} total"

    done = doneKeys().length
    remaining = totalGoal - done
    if madeThisRun is 0 and directives.length > 0 and done >= totalGoal
      console.log "[celarien_generate_ite] arc COMPLETE — #{done}/#{totalGoal} chapters already generated; nothing to do."
    else if remaining > 0
      console.log "[celarien_generate_ite] this run: +#{madeThisRun} chapter(s); #{done}/#{totalGoal} total; #{remaining} remaining — re-fire the pipe to continue."
    else
      console.log "[celarien_generate_ite] this run: +#{madeThisRun} chapter(s); arc COMPLETE at #{done}/#{totalGoal}."
    # Loud signal: we had work to do but produced nothing — every callLLM came
    # back empty (model load / OOM / killed mid-run), the "fails silently" case.
    if directives.length > 0 and done is 0
      console.error "[celarien_generate_ite] ⚠️  0 chapters present after this run — generation produced empty text (model load / OOM / killed mid-run). Downstream audit will have nothing to check."
    # Opt-in stop signal for the fused node's continuous loop: true once the arc
    # is fully generated so the cooldown-relaunch halts instead of firing no-op
    # runs. Only meaningful in the fused node (shared ui/* memo); harmless else.
    try L.saveThis 'ui/loop_complete', (remaining <= 0) catch then null
    L.make 'celarien_chapter_actuals_json', actuals
    L.done()
    return
