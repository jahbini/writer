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
    max_tokens           — default 1500 per chapter
    max_chapters         — default 3 (bounded first run; crank up in
                           the pipe override once you know the cost)
    system_prompt        — default "You are writing a chapter of a
                           maritime series..."

  Gate: use_celarien_arc (same as the rest of the celarien pipeline).
  Off = no-op.
###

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

    modelDir = L.param 'quantized_model_dir', L.param('model_dir', null)
    throw new Error "[celarien_generate_ite] quantized_model_dir required" unless modelDir?
    adapter    = L.param 'adapter_dir', null
    # Apply the LoRA adapter only on the FINAL beat (the reception) when
    # adapter_final_only is set — base model carries beats 1-4, the adapter
    # polishes the closing. Off → adapter (if any) applies to every chapter.
    adapterFinalOnly = L.param('adapter_final_only', false) is true
    temp       = Number L.param('temperature', 0.85)
    topP       = Number L.param('top_p', 0.9)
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
      delete actuals[k]
      console.log "[celarien_generate_ite] regen requested: cleared #{k} for rewrite"

    useSteer = L.param('use_lepa_steer', false) is true
    madeThisRun = 0
    for d in directives
      break if madeThisRun >= perRun                 # one bounded run's worth
      break if doneKeys().length >= totalGoal        # whole arc (or cap) done
      continue if isDone(actuals[d.chapter_key])     # already generated — skip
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
