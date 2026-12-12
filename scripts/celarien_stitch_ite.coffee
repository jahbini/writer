###
  celarien_stitch_ite.coffee — assemble the generated chapters into ONE
  reader-facing manuscript and add it to the pipe's portfolio.

  Pure + deterministic. NO LLM, NO direct I/O: inputs arrive as memo-layer
  artifacts (L.need), the manuscript leaves as an artifact (L.make) whose
  recipe `target:` is out/celarien_manuscript.md (the `txt` meta device
  handles .md). Runs after the audit; re-running is idempotent and simply
  reflects whatever chapters are present (so it is safe in the incremental
  one-chapter-per-run loop — the manuscript grows as the arc fills).

  Reads:
    celarien_filled_arc_json       — structure (chapter order, act_count,
                                     chapter_count, seed, spine.want). Used
                                     ONLY for headings/front-matter; no
                                     internal planning vocab is rendered.
    celarien_chapter_actuals_json  — { chapter_key -> prose }

  Emits:
    celarien_manuscript_md         — the stitched manuscript (markdown string)

  HYGIENE: the manuscript is reader-facing. It carries ONLY the generated
  prose + neutral structural headings (title, act dividers, "Chapter N") and
  a small provenance footer. NO class names, aperture names, hexagram ids,
  spread positions, or LEPA terms cross into it.

  Params:
    voyage_title  — human title for the manuscript (default "A Celarien Voyage")
    pipe_label    — optional provenance label for the generating pipe
    use_celarien_arc — gate (default false → no-op)
###

path = require 'path'   # Node built-in — a provenance LABEL (pipe = cwd name), not I/O

ACT_WORDS = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight']
actName = (n) -> if ACT_WORDS[n]? then "Act #{ACT_WORDS[n]}" else "Act #{n}"

chapterNumber = (chapterKey) ->
  m = String(chapterKey).match /(\d+)/
  if m then parseInt(m[1], 10) else null

buildManuscript = (arc, actuals, opts = {}) ->
  title     = String(opts.voyage_title ? 'A Celarien Voyage').trim()
  pipeLabel = String(opts.pipe_label ? '').trim()
  model     = String(opts.model ? '').trim()
  chapters  = arc?.chapters ? {}
  keys      = Object.keys(chapters).sort()

  chapterCount = Number(arc?.chapter_count ? keys.length) or keys.length
  actCount     = Number(arc?.act_count ? 1) or 1
  perAct       = Math.max 1, Math.floor(chapterCount / actCount)
  actOf        = (idx) -> Math.min actCount, Math.floor((idx - 1) / perAct) + 1

  want = String(arc?.spine?.want ? '').trim()
  seed = arc?.seed?.sha256_uint32 ? null

  lines = []
  lines.push "# #{title}"
  sub = []
  sub.push pipeLabel if pipeLabel.length
  sub.push "seed #{seed}" if seed?
  lines.push "*#{sub.join(' · ')}*" if sub.length
  lines.push ''
  lines.push "> #{want}" if want.length     # epigraph — the authored throughline
  lines.push '' if want.length

  present = 0
  lastAct = 0
  for key in keys
    text = String(actuals?[key] ? '').trim()
    continue unless text.length                # skip not-yet-generated chapters
    present += 1
    idx = chapterNumber(key) ? present
    act = actOf(idx)
    if actCount > 1 and act isnt lastAct
      lines.push ''
      lines.push "## #{actName(act)}"
      lines.push ''
      lastAct = act
    lines.push "### Chapter #{idx}"
    lines.push ''
    lines.push text
    lines.push ''

  lines.push '---'
  footerBits = ["#{present} of #{chapterCount} chapters"]
  footerBits.push pipeLabel if pipeLabel.length
  footerBits.push model if model.length
  footerBits.push "seed #{seed}" if seed?
  lines.push "*Celarien voyage manuscript — #{footerBits.join(' · ')}.*"
  lines.join('\n')

@step =
  desc: "Celarien: stitch generated chapters into one portfolio manuscript (no LLM)"
  action: (L) ->
    unless L.param('use_celarien_arc', false) is true
      console.log "[celarien_stitch_ite] gate use_celarien_arc=false — skipping"
      L.done()
      return

    arc     = await L.need 'celarien_filled_arc_json'
    actuals = (await L.need 'celarien_chapter_actuals_json') ? {}

    # ── Provenance: who/what generated this (model + pipe + seed + how) ──
    title   = L.param 'voyage_title', 'A Celarien Voyage'
    pipe    = try path.basename(process.cwd()) catch then ''
    model   = String(L.param('model_name', '')).trim()       # ${run.model}
    modelDir= String(L.param('model_dir', '')).trim()        # ${run.quantized_dir}
    quant   = (modelDir.match(/-(mlx\d+|[0-9]+bit)\b/i)?[1]) ? ''
    adapter = String(L.param('adapter_note', '')).trim()     # e.g. "LoRA build/adapter on reception"
    seed    = arc?.seed?.sha256_uint32 ? null
    spineMode = String(arc?.spine?.mode ? arc?.spine_mode ? 'classic')

    md = buildManuscript arc, actuals,
      voyage_title: title
      pipe_label:   pipe
      model:        (if quant.length then "#{model} (#{quant})" else model)

    present = (k for own k, t of actuals when String(t ? '').trim().length).length
    total   = Object.keys(arc?.chapters ? {}).length
    console.log "[celarien_stitch_ite] manuscript assembled: #{present} chapter(s), #{md.length} chars → celarien_manuscript_md"

    L.make 'celarien_manuscript_md', md

    # Email destination (meta/mail): we ALWAYS make the mail artifact so the DAG
    # is satisfied, but only hand it a real recipient once the arc is COMPLETE —
    # otherwise the recipient is blank and meta/mail no-ops (so an incremental /
    # continuous run emails once at the end, not once per chapter).
    emailTo = String(L.param('email_to', '')).trim()
    # Acceptance (nov_16 Phase D): whole-voyage accept promotes AS-IS — the
    # manuscript is final with whatever chapters are present, so the
    # completion email fires even below chapter_count.
    voyageAccepted = L.param('voyage_accepted', false) is true
    complete = (total > 0 and present >= total) or voyageAccepted
    recipient = if emailTo.length and complete then emailTo else ''

    # Provenance header, prepended to the emailed body so every voyage email
    # records exactly what produced it.
    provLines = [
      "Celarien voyage — #{title}"
      "pipe:        #{pipe}"
      "model:       #{model}#{if quant.length then " · #{quant}" else ''}"
      "adapter:     #{if adapter.length then adapter else 'none (base model)'}"
      "spine:       #{spineMode} · #{total} chapters"
      "seed:        #{seed}"
      "generated:   #{new Date().toISOString()}"
    ]
    provLines.push "accepted:    whole voyage (#{present}/#{total} chapters present at accept)" if voyageAccepted
    provBlock = provLines.join('\n')
    emailBody = "#{provBlock}\n\n————————————————————\n\n#{md}"

    if recipient.length
      console.log "[celarien_stitch_ite] arc complete — emailing manuscript → #{recipient} (#{model})"
    L.make 'celarien_manuscript_mail',
      to:      recipient
      subject: "#{title} — Celarien voyage#{if model.length then " [#{model}]" else ''}"
      body:    emailBody
    L.done()
    return

exports.buildManuscript = buildManuscript
