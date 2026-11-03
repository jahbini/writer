###
  celarien_directive_ite.coffee — Phase 3 of CELARIEN.md (2026-09-20).

  Spread assembler + generator-directive builder for the Celarien
  maritime series. Deterministic post-processor on Phase 2's arc
  (`celarien_arc_json`): per chapter, fills the nine spread positions
  from their declared sources, then renders a generator directive.

  RENDER-SAFE STRINGS ONLY. Hygiene per CELARIEN.md:
    - `internal:` keys never appear in the directive
    - hexagram ids, family lists, glyph_binary, LEPA terms never
      appear in the directive
    - spread position NAMES (mission / blocking / leaving / etc.) do
      NOT appear in the directive — they are planning vocabulary
    - only `text:` / render / persona / situation.situation /
      situation.tension.* / situation.stages[] / world_bible.doctrine
      / Two Questions / goal-stone words are surfaced

  Reads:
    celarien_arc_json                   — Phase 2 output
    data/celarien_story_library.yaml    — cast, spread source spec,
                                          pools, world_bible doctrine
    data/iching_situations.yaml         — for tension.need, tension.
                                          protection, and stages[]

  Emits:
    celarien_filled_arc_json — Phase 2's arc extended with a filled
                               `spread:` block per chapter (render-
                               safe strings only)
    celarien_directives_jsonl — one JSON object per chapter, each
                               carrying `chapter_key` and `directive`
                               (the generator-facing prose)

  Gate: use_celarien_arc (same as Phase 2). Off = no-op.

  Report: writer/GPT/story/celarien_status.md.
###

fs   = require 'fs'
path = require 'path'
yaml = require 'js-yaml'

# ─── Situation lookup helpers ──────────────────────────────────────

buildSituationIndex = (situations) ->
  m = new Map()
  for s in situations when Number.isInteger(s?.id)
    m.set(s.id, s)
  m

# Rendered "situation phrasing" from iching_situations.yaml — the
# single field guaranteed render-safe: `situation`. Optionally join
# tension.need and tension.protection when needed for a slot.
renderSituation = (sit) ->
  return '(situation unresolved)' unless sit?
  String(sit.situation ? '').trim()

renderTensionProtection = (sit) ->
  return '' unless sit?.tension?.protection?
  String(sit.tension.protection).trim()

renderTensionNeed = (sit) ->
  return '' unless sit?.tension?.need?
  String(sit.tension.need).trim()

# Render the middle-stage phrase (stages[3], 4th of 6) as the chapter's
# success criterion. Choice: stages are ordered bottom→top; the middle
# stage sits above initial commitment and below overreach — a
# reasonable "what does success look like at the pivot" phrasing.
renderCriterion = (sit) ->
  stages = sit?.stages ? []
  return '' unless Array.isArray(stages) and stages.length >= 4
  String(stages[3]).trim()

# ─── Cast rendering (render-safe strings only) ─────────────────────

renderCastCore = (cast) ->
  # `foundation` (source: cast.crew_core) is "the humanity that holds"
  # — the CREW around the captain, not the captain himself (who
  # already voices sword.grip). Rendering the captain here would
  # double-count him. Amazons + athlete only.
  return '' unless cast?
  lines = []
  if cast.amazons?
    r = String(cast.amazons.render ? '').trim()
    lines.push "Amazons aboard: #{r}" if r.length
  if cast.athlete?
    r = String(cast.athlete.render ? '').trim()
    lines.push "The athlete passenger: #{r}" if r.length
  lines.join(' ')

renderCaptainPersona = (cast) ->
  String(cast?.captain?.persona ? '').trim()

renderRoster = (cast) ->
  # A short one-liner naming the roles aboard — no LEPA labels.
  roles = []
  roles.push 'captain' if cast?.captain?
  roles.push 'amazons' if cast?.amazons?
  roles.push 'athlete-passenger' if cast?.athlete?
  return '' unless roles.length
  "The ship carries: " + roles.join(', ')

# ─── Pool rendering ────────────────────────────────────────────────

# Given pool_draws (slugs) + the library's pools block, return the
# rendered `text:` strings. Nested groups (disturbances) are looked up
# transparently — the slug is unique across sub-groups in practice,
# but we scan both flat and nested.
renderPoolPicks = (poolDraws, poolsBlock) ->
  rendered = {}
  for own poolName, slugs of (poolDraws ? {})
    pool = poolsBlock?[poolName] ? {}
    rendered[poolName] = []
    for slug in (slugs ? [])
      entry = pool[slug]
      # Flat pool: entry has .text directly.
      if entry?.text?
        rendered[poolName].push String(entry.text).trim()
        continue
      # Nested pool (disturbances): search sub-groups.
      found = false
      for own _sub, group of pool
        if group?[slug]?.text?
          rendered[poolName].push String(group[slug].text).trim()
          found = true
          break
      rendered[poolName].push "(unknown #{poolName} slug: #{slug})" unless found
  rendered

# ─── Aperture rendering (grammar-aware) ────────────────────────────
# Per CELARIEN.md: oracle voices shield-side as prophecy; underworld
# walks the sword-side with the katabasis shape (descent / ordeal /
# return-changed). Non-threshold chapters emit no aperture prose.
renderApertureBlock = (aperture, currentSituation, derivedSituation) ->
  return '' if not aperture? or aperture is 'none'
  arriving = renderSituation derivedSituation
  now = renderSituation currentSituation
  if aperture is 'oracle'
    """
    An oracle speaks the shield-side as prophecy: what stands now
    (#{now}) will bend toward what is arriving (#{arriving}). The
    hearer must decide which of those to prepare for.
    """
  else if aperture is 'underworld'
    """
    An underworld mouth opens sword-side. The chapter walks the
    katabasis shape: descent from what stands (#{now}), an ordeal
    at the mouth, and return changed toward what arrives
    (#{arriving}). Agency is on trial in the descent; the return is
    what carries.
    """
  else
    ''

# ─── LEPA steering (weather + captain axis → invisible <think> seed) ─
# Consumes the diagnostics novel_arc_generator wrote into each chapter's
# internal block (weather + captain_axis) and renders a SURFACE-SAFE
# steering seed. Built ONLY from dimension `jim_render` phrases (Jim-voice
# negative-pole observations) — never energy names, dimension keys,
# trigram/hexagram tokens, or any framework label. The generator plants
# this at the assistant turn head as an OPEN <think> seed (gated by
# use_lepa_steer), so the chapter's emotional weather conditions the prose
# without the reader ever seeing it. This is the beat-level control lever
# from the spine work, applied per voyage chapter.
#
#   sky energy  → the weather everyone can see (lead pressure)
#   sea energy  → the current beneath (only when it differs from sky)
#   captain axis → the captain's besetting edge on his own axis
# dims    = lepa_framework.yaml `dimensions` (dimName → {jim_render,...})
# climate = iching_casting.yaml weather_reading.energy_climate (energy →
#           {stresses:[dimName,...]})

pickDim = (climate, energy, salt) ->
  stresses = climate?[energy]?.stresses ? []
  return null unless stresses.length
  stresses[ Math.abs(salt) % stresses.length ]      # deterministic per chapter

jimRenderOf = (dims, dimName) ->
  String(dims?[dimName]?.jim_render ? '').trim()

buildSteer = (chapter, dims, climate) ->
  w  = chapter.internal?.weather
  ax = chapter.internal?.captain_axis?.axis
  return '' unless w? and dims? and climate?
  sid    = Number(chapter.internal?.situation ? 0)
  skyDim = pickDim climate, w.sky?.energy, sid
  seaDim = pickDim climate, w.sea?.energy, sid + 1
  skyJ = jimRenderOf dims, skyDim
  seaJ = jimRenderOf dims, seaDim
  capJ = jimRenderOf dims, ax
  lines = []
  lines.push "The weather over the chapter: #{skyJ}." if skyJ.length
  lines.push "The current beneath it: #{seaJ}." if seaJ.length and not w.pure and seaDim isnt skyDim
  lines.push "The captain's besetting edge: #{capJ}." if capJ.length
  return '' unless lines.length
  # Inner seed only (no tags) — the generator wraps it in an open
  # <think> at the turn head. Reads as the narrator's private weather-read.
  "Hold this under the telling, never named. " + lines.join(' ')

# ─── The generator directive: assembly ─────────────────────────────

# Given a chapter's Phase 2 record + library + situations, produce:
#   filledSpread — { shield: {mission, blocking, leaving, foundation, arriving},
#                    sword:  {grip, crew_env, success, tip} }
#   directive   — a single render-safe string ready for callLLM
#   steer       — a surface-safe <think> seed from the LEPA diagnostics
#
# Position names appear in the filledSpread object keys (they are
# structural planning vocabulary — fine for artifact storage) but do
# NOT appear anywhere in the directive text.
fillChapter = (chapter, prevChapter, library, situationIndex, dims, climate, voyageWant = '', voyageCriterion = '') ->
  cast    = library?.cast ? {}
  pools   = library?.pools ? {}
  doctrine = library?.world_bible?.doctrine ? []

  situation = situationIndex.get(chapter.internal?.situation)
  derived   = situationIndex.get(chapter.internal?.derived)
  prevSit   = if prevChapter? then situationIndex.get(prevChapter.internal?.situation) else null

  # Spread fills — all render-safe values. The human-authored voyage want
  # (spine.want) and success criterion (contract.criterion) OVERRIDE the
  # situation-derived defaults when present; absent → the derived text, so an
  # un-authored voyage is byte-identical to the pre-wiring behaviour.
  shield =
    mission:    (if voyageWant?.length then String(voyageWant).trim() else renderTensionNeed(situation))
    blocking:   renderTensionProtection(situation)
    leaving:    renderSituation(prevSit)
    foundation: renderCastCore(cast)
    arriving:   renderSituation(derived)
  sword =
    grip:       renderCaptainPersona(cast)
    crew_env:   renderRoster(cast)
    success:    (if voyageCriterion?.length then String(voyageCriterion).trim() else renderCriterion(situation))
    tip:        renderFortune(chapter.fortune)
  filledSpread = {shield, sword}

  # Aperture prose (empty for non-threshold classes).
  apertureBlock = renderApertureBlock(chapter.aperture, situation, derived)

  # Pool picks rendered.
  poolPicks = renderPoolPicks(chapter.pool_draws, pools)

  # Assemble the directive. Order: doctrine → mission → situation
  # (rendered) → captain's persona (grip) → roster → apertures →
  # scenes / disturbances / soundings / bearings → success + tip.
  # No position names. No hexagram ids. No internal vocab.
  parts = []

  # Doctrine line (generator-facing per CELARIEN.md phase-3 spec).
  if doctrine.length
    parts.push "Chapter-local color is fine; do not mint cross-chapter obligations, debts, wounds, or deaths."

  # The chapter's central situation, rendered.
  parts.push "The chapter's frame: #{renderSituation(situation)}" if situation?

  # The want (mission) and the protection (blocking) — the tension.
  parts.push "What is wanted here: #{shield.mission}" if shield.mission.length
  parts.push "What holds it back: #{shield.blocking}" if shield.blocking.length

  # Leaving / arriving — the chain flanks.
  parts.push "Leaving behind: #{shield.leaving}" if shield.leaving.length and shield.leaving isnt '(situation unresolved)'
  parts.push "What is arriving: #{shield.arriving}" if shield.arriving.length

  # Cast — foundation + grip.
  parts.push shield.foundation if shield.foundation.length
  parts.push "Captain's face to the world: #{sword.grip}" if sword.grip.length

  # Aperture (threshold chapters only).
  parts.push apertureBlock if apertureBlock.length

  # Scene bed (from pools). Just the text strings.
  if poolPicks.scenes?.length
    parts.push "Scenes to draw on: " + poolPicks.scenes.join(' | ')
  if poolPicks.characters?.length
    parts.push "Character beats to use: " + poolPicks.characters.join(' | ')
  if poolPicks.disturbances?.length
    parts.push "Disturbances at hand: " + poolPicks.disturbances.join(' | ')
  if poolPicks.soundings?.length
    parts.push "Captain's inner sounding: " + poolPicks.soundings.join(' | ')
  if poolPicks.bearings?.length
    parts.push "Captain's bearing: " + poolPicks.bearings.join(' | ')

  # Success + tip (contract).
  parts.push "The success this chapter would look like: #{sword.success}" if sword.success.length
  parts.push "How fortune actually lands: #{sword.tip}" if sword.tip.length

  directive = parts.join('\n\n')

  # The LEPA steering seed (empty unless the arc carries weather/axis).
  steer = buildSteer(chapter, dims, climate)

  { spread: filledSpread, directive: directive, steer: steer }

# Fortune palette → prose one-liner. render-safe.
FORTUNE_PROSE =
  riches:     "victory the crew feels immediately"
  success:    "a modest gain that holds"
  setback:    "loss the crew must absorb"
  defeat:     "a hard blow that changes what the ship carries home"
  bankruptcy: "a total loss whose weight lands on the next chapter's shoulders"

renderFortune = (fortuneKey) ->
  FORTUNE_PROSE[fortuneKey] ? String(fortuneKey ? '').trim()

# ─── Whole-arc assembly ────────────────────────────────────────────

fillArc = (arc, library, situations, dims = null, climate = null) ->
  situationIndex = buildSituationIndex(situations)
  chapterKeys = Object.keys(arc?.chapters ? {}).sort()
  # Authored throughline carried on the arc by novel_arc_generator. One want /
  # one criterion for the whole voyage (the spread's spine.want / contract.criterion
  # are voyage-level, not per-chapter); applied to every chapter's directive.
  voyageWant      = String(arc?.spine?.want ? '').trim()
  voyageCriterion = String(arc?.contract?.criterion ? '').trim()
  filledChapters = {}
  directives = []
  prevChapter = null
  for chapterKey in chapterKeys
    chapter = arc.chapters[chapterKey]
    {spread, directive, steer} = fillChapter(chapter, prevChapter, library, situationIndex, dims, climate, voyageWant, voyageCriterion)
    filledChapters[chapterKey] = Object.assign({}, chapter, {spread: spread})
    entry = {chapter_key: chapterKey, class: chapter.class, aperture: chapter.aperture, directive: directive}
    entry.steer = steer if steer and steer.length
    directives.push entry
    prevChapter = chapter

  {
    filledArc: Object.assign({}, arc, {chapters: filledChapters})
    directives: directives
  }

# ─── The step ──────────────────────────────────────────────────────

@step =
  desc: "Celarien Phase 3: fill the spread and build the per-chapter generator directive"
  action: (L) ->
    unless L.param('use_celarien_arc', false) is true
      console.log "[celarien_directive_ite] gate use_celarien_arc=false — skipping"
      L.done()
      return

    arc = await L.need 'celarien_arc_json'
    # data/*.yaml are meta-layer reads, not producer-consumer artifacts.
    library    = L.theLowdown('data/celarien_story_library.yaml')?.value
    situations = (L.theLowdown('data/iching_situations.yaml')?.value)?.situations ? []
    # LEPA steering sources (symlinked into puppeteer/data). Absent → no steer.
    dims       = (L.theLowdown('data/lepa_framework.yaml')?.value)?.dimensions ? null
    climate    = (L.theLowdown('data/iching_casting.yaml')?.value)?.weather_reading?.energy_climate ? null

    {filledArc, directives} = fillArc(arc, library, situations, dims, climate)
    steered = (directives.filter (d) -> d.steer?).length
    console.log "[celarien_directive_ite] #{steered}/#{directives.length} directives carry LEPA steer"

    console.log "[celarien_directive_ite] filled #{Object.keys(filledArc.chapters).length} chapters; #{directives.length} directives emitted"

    L.make 'celarien_filled_arc_json', filledArc
    # The jsonl meta device serializes an ARRAY OF OBJECTS, one per line.
    # (Passing a pre-joined string makes it iterate the string char by
    # char — each character became its own row. Fixed 2026-10-26.)
    L.make 'celarien_directives_jsonl', directives
    L.done()
    return

# See novel_arc_generator.coffee: don't reassign module.exports — the
# runner reads @step from the current module.exports.
exports.fillArc             = fillArc
exports.fillChapter         = fillChapter
exports.renderPoolPicks     = renderPoolPicks
exports.buildSituationIndex = buildSituationIndex
exports.renderFortune       = renderFortune

# ─── Standalone probe ──────────────────────────────────────────────
# coffee writer/scripts/celarien_directive_ite.coffee ["author desc"] [chapter_count]
#
# Chains Phase 2 (novel_arc_generator.generateArc) → Phase 3
# (fillArc), then prints the FIRST chapter's directive so the human
# can eyeball the render-safe output.
if require.main is module
  try
    process.chdir '/Users/jahbini/writer'
  catch _err
    null

  {generateArc} = require './novel_arc_generator'
  library = yaml.load fs.readFileSync('data/celarien_story_library.yaml', 'utf8')
  situations = (yaml.load fs.readFileSync('data/iching_situations.yaml', 'utf8')).situations
  casting = yaml.load fs.readFileSync('data/iching_casting.yaml', 'utf8')
  dims    = (yaml.load fs.readFileSync('data/lepa_framework.yaml', 'utf8')).dimensions
  climate = casting.weather_reading?.energy_climate

  params =
    author_description: process.argv[2] ? 'A Celarien voyage arc: standard demonstration seed.'
    chapter_count:      Number(process.argv[3] ? 24)
    act_count:          4

  arc = generateArc(library, situations, params, casting)
  {filledArc, directives} = fillArc(arc, library, situations, dims, climate)

  # Emit the first three chapters' directives + steer to stdout as YAML.
  sample = {}
  for d, i in directives when i < 3
    sample[d.chapter_key] = { class: d.class, aperture: d.aperture, steer: d.steer, directive: d.directive }
  process.stdout.write yaml.dump(sample, {noRefs: true, lineWidth: 100})
