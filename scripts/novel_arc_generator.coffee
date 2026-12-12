###
  novel_arc_generator.coffee — Phase 2 of CELARIEN.md (2026-09-20).

  Deterministic novel-arc generator for the Celarien maritime series.
  NO LLM. One seed (derived from `author_description`) → one full
  chapters block, byte-for-byte reproducible. Same author + same
  params on any machine, any day = same arc.

  Reads (via meta layer / L.need):
    data/celarien_story_library.yaml   — chapter classes, aperture
                                         rules, pools, act scaffold
    data/iching_situations.yaml        — situations by id, with
                                         glyph_binary for the derived-
                                         situation bit-flip lookup

  Emits:
    celarien_arc_json — full arc artifact, one entry per chapter,
                        format matching the record shape documented
                        at the bottom of the library. Every field
                        reproducible from `seed`.

  Gate:
    use_celarien_arc  — default false. Step is a no-op when off.

  Hygiene reminder (from CELARIEN.md invariants):
    - Everything under an `internal:` key, every hexagram id,
      family list, LEPA term, and spread position name is planning
      vocabulary — NEVER rendered. This step DOES emit hexagram
      ids into `internal:` (that IS the record format). Phase 3's
      spread assembler is what renders — it must strip.
    - No chapter-to-chapter state passing. Every chapter's spine
      is computed independently from the base seed + chapter index.

  What Phase 2 does NOT do (belongs to Phase 3+):
    - Filling the `spread:` positions (Phase 3: spread assembler)
    - Building the generator directive (Phase 3: directive builder)
    - Auditing chapters against pre-plan (Phase 4: state_extractor)

  Report: `writer/GPT/story/celarien_status.md`.
###

path   = require 'path'
crypto = require 'crypto'

# Canonical, tested I-Ching reading helpers (weather + captain axis).
# Single-sourced here instead of inlined — this arc generator owns the
# per-chapter draw and attaches the readings to each chapter; the DATA is
# single-sourced in iching_casting.yaml and the LOGIC in situation_caster.
sc = require path.join(__dirname, 'situation_caster.coffee')

# ─── Determinism plumbing ──────────────────────────────────────────

# SHA-256 of the seed string → uint32 seed for mulberry32. Node's
# crypto is deterministic; we take the first 4 LE bytes. Same
# author_description on any machine → same uint32.
seedFromString = (s) ->
  h = crypto.createHash('sha256').update(String(s ? ''), 'utf8').digest()
  h.readUInt32LE(0)

# Mulberry32 — small, fast, deterministic 32-bit PRNG. Not crypto-
# strong; that's the point (we want reproducibility, not entropy).
makePrng = (seed) ->
  state = seed >>> 0
  ->
    state = (state + 0x6D2B79F5) >>> 0
    t = state
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    ((t ^ (t >>> 14)) >>> 0) / 4294967296

# Per-chapter, per-tag sub-PRNG. Independent streams so a change in
# chapter_count doesn't reshuffle prior chapters' draws.
makeChapterPrng = (baseSeed, ch, tag) ->
  makePrng seedFromString("#{baseSeed}:#{ch}:#{tag}")

pickOne = (prng, arr) -> arr[Math.floor(prng() * arr.length)]

pickN = (prng, arr, n) ->
  pool = arr.slice()
  out = []
  for _ in [0...Math.min(n, pool.length)]
    idx = Math.floor(prng() * pool.length)
    out.push pool.splice(idx, 1)[0]
  out

# Deck deal (2026-12-04). A pool is dealt like a shuffled deck across the
# voyage instead of being sampled fresh per chapter: with pools of 2-7
# slugs and 24 chapters, independent sampling drew `sounding_cargo_unease`
# in 14 chapters of the grain_run voyage and the prose echoed its brief.
# Chapter idx (1-based) takes cards (idx-1)*n .. (idx-1)*n+n-1 of an endless
# deal; card p sits in lap floor(p/len) and every lap is its own seeded
# shuffle of the whole pool. So no slug repeats inside one lap, the repeat
# distance is set by pool SIZE, and the draw is still a pure function of
# (baseSeed, tag, idx): chapter_count changes and overrides reshuffle
# nothing, which keeps the override-isolation contract intact.
# NOTE: this changed every pool draw for a given seed once (the three
# verified voyage seeds included); situations, lines, aperture, fortune
# and casting are untouched. See writer/GPT/story/celarien_status.md.
shuffleKeys = (prng, arr) ->
  out = arr.slice()
  for i in [out.length - 1...0]
    j = Math.floor(prng() * (i + 1))
    [out[i], out[j]] = [out[j], out[i]]
  out

lapDeck = (baseSeed, tag, keys, lap, n) ->
  deck = shuffleKeys(makePrng(seedFromString("#{baseSeed}:deck:#{tag}:#{lap}")), keys)
  # Lap seam: a fresh shuffle may open on cards the previous lap closed
  # with, which would hand two consecutive chapters the same slug. A chapter
  # takes n cards, so the first n of this lap must avoid the last n of the
  # previous one; an offender swaps with the first later card that is clean.
  # Lap 0 has no predecessor; a pool shorter than 2n has no room to fix it.
  if lap > 0 and keys.length >= 2 * n
    prevTail = lapDeck(baseSeed, tag, keys, lap - 1, n)[keys.length - n...]
    for i in [0...n] when deck[i] in prevTail
      for j in [n...keys.length] when deck[j] not in prevTail
        [deck[i], deck[j]] = [deck[j], deck[i]]
        break
  deck

dealFrom = (baseSeed, tag, keys, idx, n) ->
  return [] unless keys.length
  n = Math.min n, keys.length
  out = []
  p = (idx - 1) * n
  while out.length < n
    deck = lapDeck(baseSeed, tag, keys, Math.floor(p / keys.length), n)
    card = deck[p % keys.length]
    out.push card unless card in out
    p += 1
  out

# Box-Muller: two uniforms → one standard-normal draw. Fully
# deterministic under a deterministic prng.
gaussian = (prng) ->
  u1 = Math.max(prng(), 1e-12)
  u2 = prng()
  Math.sqrt(-2 * Math.log(u1)) * Math.cos(2 * Math.PI * u2)

# ─── Class sequence ────────────────────────────────────────────────

# Default class-cycling policy: cycle {port_trade, games, pirates,
# crew_conflict}; insert `threshold` at the end of each act. With
# chapter_count=24 and 4 acts: 6 chapters/act; positions 6, 12, 18,
# 24 are threshold. If chapter_count is not divisible by act_count,
# thresholds land at the last chapter of each act's slice.
defaultClassSequence = (chapterCount, actCount = 4) ->
  nonThreshold = ['port_trade', 'games', 'pirates', 'crew_conflict']
  chaptersPerAct = Math.max(1, Math.floor(chapterCount / actCount))
  thresholdSet = new Set()
  for actIdx in [1..actCount]
    pos = actIdx * chaptersPerAct
    thresholdSet.add(pos) if pos <= chapterCount
  seq = []
  cycleIdx = 0
  for ch in [1..chapterCount]
    if thresholdSet.has(ch)
      seq.push 'threshold'
    else
      seq.push nonThreshold[cycleIdx % nonThreshold.length]
      cycleIdx += 1
  seq

# ─── Bit-flip / derived-situation lookup ───────────────────────────

# glyph_binary is written bottom-line-first per iching_situations.yaml
# (line 1 → index 0, line 6 → index 5). 1 = yang, 0 = yin.
buildBinaryToId = (situations) ->
  m = new Map()
  for s in situations
    m.set(s.glyph_binary, s.id) if typeof s?.glyph_binary is 'string'
  m

flipLines = (binary, lines) ->
  chars = binary.split('')
  for line in lines
    idx = line - 1
    continue unless 0 <= idx <= 5
    chars[idx] = if chars[idx] is '0' then '1' else '0'
  chars.join('')

# ─── LEPA weather + captain axis ────────────────────────────────────
# Both readings come from situation_caster (required above as `sc`):
# `sc.trigramEnergy` / `sc.readWeather` / `sc.readCaptainAxis`. The DATA
# lives in iching_casting.yaml (lepa_affinity, weather_reading,
# captain_axis). All internal/diagnostic — Phase 3's directive builder
# strips it before any prose is rendered.

# ─── Fortune curve ─────────────────────────────────────────────────
# Mean-reverting draw + landward drift. FORTUNE_VALUES map palette
# entries to numeric levels; the curve targets a linearly-drifting
# mean (drifting negative across the arc — the sea empire falling
# to the land kings — per CELARIEN.md series_axis.internal.drift)
# with a Gaussian noise term per chapter. No cumulative state
# between chapters, so no per-chapter dependence: mean-reverting by
# construction.

FORTUNE_LEVELS = ['riches', 'success', 'setback', 'defeat', 'bankruptcy']
FORTUNE_VALUES = [+2, +1, -1, -2, -3]

fortuneCurve = (chapterIdx, chapterCount, prng) ->
  progress = (chapterIdx - 1) / Math.max(1, chapterCount - 1)
  target = -1.5 * progress
  noise = gaussian(prng) * 1.0
  raw = target + noise
  bestIdx = 0
  bestGap = Infinity
  for v, i in FORTUNE_VALUES
    gap = Math.abs(v - raw)
    if gap < bestGap
      bestGap = gap
      bestIdx = i
  FORTUNE_LEVELS[bestIdx]

# ─── Per-chapter generation ────────────────────────────────────────

generateChapter = (idx, chapterClass, library, situations, binaryToId, baseSeed, chapterCount, casting, t2e) ->
  klass = library?.chapter_classes?[chapterClass]
  throw new Error "novel_arc_generator: unknown chapter_class '#{chapterClass}'" unless klass?
  family = klass.internal?.family ? []
  throw new Error "chapter_class '#{chapterClass}': empty or missing family" unless family.length

  # Situation draw
  situationId = pickOne makeChapterPrng(baseSeed, idx, 'situation'), family
  situation = null
  for s in situations
    if s?.id is situationId
      situation = s
      break
  throw new Error "situation id #{situationId} not found in iching_situations.yaml" unless situation?

  # Moving lines: 3–5 distinct positions in [1..6]
  linePrng = makeChapterPrng(baseSeed, idx, 'moving_lines')
  lineCount = 3 + Math.floor(linePrng() * 3)  # 3, 4, or 5
  linePositions = pickN(linePrng, [1, 2, 3, 4, 5, 6], lineCount).sort (a, b) -> a - b

  # Derived situation via bit-flip
  flipped = flipLines(situation.glyph_binary, linePositions)
  derivedId = binaryToId.get(flipped) ? null

  # Aperture: threshold class picks oracle or underworld; others none.
  aperture =
    if chapterClass is 'threshold'
      apPrng = makeChapterPrng(baseSeed, idx, 'aperture')
      if apPrng() < 0.5 then 'oracle' else 'underworld'
    else
      'none'

  # Fortune
  fortune = fortuneCurve(idx, chapterCount, makeChapterPrng(baseSeed, idx, 'fortune'))

  # Pool draws — each pool dealt as a seeded deck across the voyage (dealFrom).
  pools = library?.pools ? {}
  poolDraws = {}
  if pools.scenes?
    poolDraws.scenes = dealFrom(baseSeed, 'scenes', Object.keys(pools.scenes), idx, 2)
  if pools.characters?
    poolDraws.characters = dealFrom(baseSeed, 'characters', Object.keys(pools.characters), idx, 2)
  if pools.disturbances?
    disturbGroup = pools.disturbances[chapterClass] ? {}
    disturbances = dealFrom(baseSeed, "disturbances:#{chapterClass}", Object.keys(disturbGroup), idx, 1)
    if aperture isnt 'none' and pools.disturbances.mythic?
      disturbances = disturbances.concat dealFrom(baseSeed, 'disturbances:mythic', Object.keys(pools.disturbances.mythic), idx, 1)
    poolDraws.disturbances = disturbances
  if pools.soundings?
    poolDraws.soundings = dealFrom(baseSeed, 'soundings', Object.keys(pools.soundings), idx, 1)
  if pools.bearings?
    poolDraws.bearings = dealFrom(baseSeed, 'bearings', Object.keys(pools.bearings), idx, 1)

  # Passenger — the library has no passenger name pool yet
  # (`cast.passenger_slot.rule` sets the shape, `cast.captain.name`
  # is TBD_by_geemo, no named passengers in the file). Phase 2
  # emits null; Phase 3+ can pull from a passenger pool once one
  # exists.
  passenger = null

  # LEPA weather + captain axis off THIS chapter's drawn hexagram.
  # Only when casting carries the blocks (symlinked iching_casting.yaml);
  # absent casting → fields omitted, arc otherwise unchanged.
  weather     = if casting? then sc.readWeather(situation, casting, t2e) else null
  captainAxis = if casting? then sc.readCaptainAxis(situation, casting, linePositions) else null

  chapterKey: "ch_" + String(idx).padStart(4, '0')
  record:
    class: chapterClass
    aperture: aperture
    internal:
      situation:    situationId
      moving_lines: linePositions
      derived:      derivedId
      weather:      weather
      captain_axis: captainAxis
    fortune:   fortune
    passenger: passenger
    pool_draws: poolDraws

# ─── 5-beat episode spine (voyage = one 30-min episode) ────────────
# A FIXED dramatic arc, planned in one deterministic pass (honours the
# no-inheritance rule: the through-line is PLANNED here, never inherited
# from a prior chapter's generated text). Each beat still draws a hexagram
# for TEXTURE (via its class family); the beat ROLE drives the directive.
EPISODE_BEATS = [
  {role: 'mission',    klass: 'port_trade',    name: 'Mission'}
  {role: 'spark',      klass: 'crew_conflict', name: 'Spark'}
  {role: 'reversal',   klass: 'pirates',       name: 'Reversal'}
  {role: 'resolution', klass: 'crew_conflict', name: 'Resolution'}
  {role: 'reception',  klass: 'port_trade',    name: 'Reception'}
]

# The captain's beat-2/4 foil — drawn ONCE per voyage from the non-captain
# cast (seeded, deterministic). Carries the cast render so the directive can
# name/describe the foil without leaking planner vocabulary.
drawFoil = (library, baseSeed) ->
  cast = library?.cast ? {}
  usable = (k for own k, v of cast when k not in ['captain', 'passenger_slot'] and (v?.render? or v?.persona?))
  # Prefer a CREW foil (an ongoing clash lands better with ship's company than
  # a transient passenger); fall back to any non-captain if no crew is defined.
  crew = (k for k in usable when String(cast[k]?.role ? '') is 'crew')
  cand = if crew.length then crew else usable
  return null unless cand.length
  key = pickOne makePrng(seedFromString("#{baseSeed}:foil")), cand
  { key: key, render: String(cast[key]?.render ? cast[key]?.persona ? '').trim() }

# One deterministic pass authoring all 5 beats + the planned through-line.
generateEpisodeArc = (library, situations, params, casting, baseSeed, binaryToId, t2e) ->
  authorDescription = String(params.author_description ? '')
  want        = String(params.want ? '').trim()
  criterion   = String(params.success_criterion ? '').trim()
  destination = String(params.destination ? '').trim()
  objective   = String(params.objective ? '').trim()   # planned new-mission (carries through beats 3-5)
  captainName = String(params.captain_name ? '').trim() # pin the captain so the name doesn't drift
  foil        = drawFoil(library, baseSeed)

  chapters = {}
  for beat, i in EPISODE_BEATS
    idx = i + 1
    {chapterKey, record} = generateChapter(idx, beat.klass, library, situations, binaryToId, baseSeed, EPISODE_BEATS.length, casting, t2e)
    record.beat = { index: idx, role: beat.role, name: beat.name }
    chapters[chapterKey] = record

  {
    celarien_arc_version: '0.1-draft'
    seed:
      author_description: authorDescription
      sha256_uint32:      baseSeed
    chapter_count: EPISODE_BEATS.length
    spine_mode:    'episode'
    spine:
      mode:        'episode'
      want:         want
      destination:  destination
      objective:    objective
      captain_name: captainName
      foil:         foil
      beats:       ({index: i + 1, role: b.role, name: b.name} for b, i in EPISODE_BEATS)
    contract: { criterion: criterion }
    chapters: chapters
  }

# ─── Per-chapter human overrides (nov_16 Phase A) ──────────────────
# Shape (writer/override/<voyage>.yaml):
#   novel_arc_generator:
#     chapter_overrides:
#       ch_0003:
#         class: pirates          # chapter class (re-draws the chapter)
#         situation: 21           # hexagram id (the record's internal.situation)
#         moving_lines: [2, 4, 6] # the record's internal.moving_lines
#         want: "..."             # per-chapter want (RENDERED — clean prose)
#         success_criterion: "..."# per-chapter criterion (RENDERED + audited)
#
# Applied AFTER the draw; never feeds the PRNG — per-chapter sub-streams are
# seeded from baseSeed + chapter index only, so an override on one chapter
# leaves every other chapter byte-identical by construction.
#
# Cascade: an overridden class re-draws the whole chapter deterministically
# under the new class (same per-chapter streams: situation from the new
# family, aperture, disturbances group). An overridden situation and/or
# moving_lines re-derives what derives from them: derived (bit-flip),
# weather (situation trigrams), captain_axis (situation + lines). A field
# the human set explicitly is applied LAST and never re-derived.
#
# Provenance: every field an override touched (directly or by cascade) gets
#   provenance[field] = {source: 'override'|'cascade', generated: <original>}
# on the chapter record, so the unmodified draw stays recoverable from the
# effective arc. A no-override run adds NO keys anywhere — the regression
# gate (byte-identical arc + directives) holds trivially.
#
# Validation/rejection is Phase B — here an unknown chapter key or field is
# LOUDLY ignored, and a situation id missing from the library throws with
# the same message generateChapter uses.

OVERRIDABLE_FIELDS = ['class', 'situation', 'moving_lines', 'want', 'success_criterion']

# ─── Phase B: validation + rejection (nov_16) ──────────────────────
# An override is accepted AS GIVEN or rejected with a stated reason —
# never silently adjusted. A rejection becomes a record in the effective
# arc (chapter.rejections; arc.rejections for unknown chapter keys) AND a
# console.error line: chapter + field, the value tried, the rule that
# failed (source file + key quoted), and what the rule would have allowed
# from here. A rejected field changes nothing; the generated value stays;
# other overrides in the same file still apply.
#
# Every rule is 'hard' (always rejects) or 'soft' (waivable by an explicit
# force marker on that field: `situation: {value: 21, force: true}`). ALL
# rules are hard today (nov_16 Defaults: no rule marked soft yet; the
# contract invariants stay hard regardless) — the force mechanism exists
# but waives nothing until a rule is softened. A force marker on an
# accepted field is shown in the chapter's provenance (`force: true`); on
# a hard rejection it is recorded as `force_attempted`.
#
# Rejection messages are for the HUMAN and may use planning vocabulary;
# they live in the arc artifact and the run log only — the directive
# builder never reads chapter.rejections, so they cannot reach a
# generator prompt. Override want/success_criterion text DOES reach
# rendered directives, hence the hygiene leak rule below.

OVERRIDE_RULES =
  overridable_field:
    severity: 'hard'
    source: {file: 'writer/scripts/novel_arc_generator.coffee', key: 'OVERRIDABLE_FIELDS'}
    summary: 'only class / situation / moving_lines / want / success_criterion are overridable (Phase A field set)'
  chapter_exists:
    severity: 'hard'
    source: {file: 'out/celarien_arc.yaml', key: 'chapters'}
    summary: 'chapter_overrides keys must name chapters this arc actually has'
  class_defined:
    severity: 'hard'
    source: {file: 'data/celarien_story_library.yaml', key: 'chapter_classes'}
    summary: 'chapter class must be one the library defines'
  situation_exists:
    severity: 'hard'
    source: {file: 'data/iching_situations.yaml', key: 'situations[].id'}
    summary: 'situation id must exist in the 64-entry situation library'
  situation_in_family:
    severity: 'hard'
    source: {file: 'data/celarien_story_library.yaml', key: 'chapter_classes.<class>.internal.family'}
    summary: "situation must belong to the chapter's (effective) class family"
  moving_lines_mechanics:
    severity: 'hard'
    source: {file: 'data/iching_casting.yaml', key: 'selection.moving_lines'}
    summary: 'count_min–count_max distinct line positions, each in 1..6 (seeded_choice_without_replacement)'
  moving_lines_order:
    severity: 'hard'
    source: {file: 'data/iching_casting.yaml', key: 'selection.moving_lines.order'}
    summary: 'line positions are written bottom_to_top (ascending)'
  hygiene_no_internal_vocab:
    severity: 'hard'
    source: {file: 'data/iching_casting.yaml', key: 'voice_policy.forbidden_surface_terms'}
    summary: 'override text is rendered into directives — no planning vocabulary (CELARIEN.md hygiene law)'
  # The chapter-contract invariants are HARD but concern generated TEXT —
  # they are enforced at the audit gate (celarien_audit_ite LLM judge,
  # violation_policy: regenerate), not derivable from the Phase A override
  # fields at arc time. Listed so the rule inventory is complete.
  contract_invariants:
    severity: 'hard'
    source: {file: 'data/celarien_story_library.yaml', key: 'chapter_contract.invariants'}
    enforced_at: 'celarien_audit_ite (per-chapter LLM judge; breach = regen trigger)'
    summary: 'crew survives; voyage continues; ≤1 mythic aperture; no new named characters'
  chapter_accepted:
    severity: 'hard'
    source: {file: 'override/<voyage>.yaml', key: 'run.accepted_chapters'}
    summary: 'an accepted chapter is frozen — overrides on it are rejected until it is explicitly re-opened (remove it from run.accepted_chapters)'

# Field form in the override file: a plain scalar/array, or
# {value: ..., force: true} to waive a SOFT rule on that field.
normalizeOverrideField = (raw) ->
  if raw? and typeof raw is 'object' and not Array.isArray(raw) and ('value' of raw)
    {value: raw.value, force: raw.force is true}
  else
    {value: raw, force: false}

# Leak-scan vocabulary for override want/success_criterion text (rendered
# verbatim into generator directives). Data-driven where the vocabulary
# lives in data (voice_policy.forbidden_surface_terms + situation
# name_internal slugs); plus the static label-as-key identifiers the
# celarien_test leak suite established. Common English words that merely
# coincide with spread position names (mission/success/tip/...) are
# deliberately NOT forbidden, per the documented leak-test policy.
STATIC_LEAK_TOKENS = ['glyph_binary', 'moving_lines', 'name_internal', 'king_wen',
                      'iching', 'lepa', 'anima', 'ethos', 'pathos', 'logos',
                      'crew_env', 'internal:']

buildLeakTokens = (situations, casting) ->
  toks = []
  toks.push String(t) for t in (casting?.voice_policy?.forbidden_surface_terms ? [])
  toks.push s.name_internal for s in situations when s?.name_internal?
  toks.push t for t in STATIC_LEAK_TOKENS
  toks

scanOverrideTextForLeaks = (text, tokens) ->
  s = String(text ? '')
  hits = []
  for tok in tokens
    t = String(tok)
    if /^[A-Za-z0-9_ ]+$/.test(t)
      # word-ish token: boundary match, space/underscore interchangeable
      re = new RegExp "\\b#{t.replace(/[ _]/g, '[ _]')}\\b", 'i'
      hits.push tok if re.test(s)
    else
      hits.push tok if s.toLowerCase().indexOf(t.toLowerCase()) >= 0
  hits

# Returns null (pass) or {rule, reason, allowed, sourceKey?}.
validateOverrideField = (field, value, effClass, ctx) ->
  {library, situations, casting, leakTokens} = ctx
  switch field
    when 'class'
      classes = Object.keys(library?.chapter_classes ? {})
      unless String(value) in classes
        return {rule: 'class_defined', reason: "'#{value}' is not a defined chapter class", allowed: classes}
    when 'situation'
      id = Number(value)
      exists = (s for s in situations when s?.id is id).length > 0
      unless exists
        return {rule: 'situation_exists', reason: "situation id #{JSON.stringify(value)} is not in the situation library", allowed: 'any situations[].id (1..64)'}
      fam = library?.chapter_classes?[effClass]?.internal?.family ? []
      unless id in fam
        return {rule: 'situation_in_family', reason: "situation #{id} is not in chapter class '#{effClass}' family", allowed: fam.slice(), sourceKey: "chapter_classes.#{effClass}.internal.family"}
    when 'moving_lines'
      pol = casting?.selection?.moving_lines ? {}
      lo  = pol.count_min ? 3
      hi  = pol.count_max ? 5
      lines = if Array.isArray(value) then (Number(l) for l in value) else null
      okLines  = lines? and lines.every((l) -> Number.isInteger(l) and 1 <= l <= 6)
      distinct = lines? and (new Set(lines)).size is lines.length
      unless okLines and distinct and lo <= lines.length <= hi
        return {rule: 'moving_lines_mechanics', reason: "#{JSON.stringify(value)} is not #{lo}–#{hi} distinct line positions in 1..6", allowed: "#{lo}–#{hi} distinct integers from [1..6], e.g. [1, 3, 5]"}
      ascending = lines.every (l, i) -> i is 0 or lines[i - 1] < l
      unless ascending
        return {rule: 'moving_lines_order', reason: "#{JSON.stringify(lines)} is not written bottom_to_top", allowed: "the same positions in ascending order: #{JSON.stringify(lines.slice().sort((a, b) -> a - b))}"}
    when 'want', 'success_criterion'
      hits = scanOverrideTextForLeaks value, leakTokens
      if hits.length
        return {rule: 'hygiene_no_internal_vocab', reason: "override text contains planning vocabulary: #{hits.join(', ')}", allowed: 'clean rendered prose — no hexagram/trigram/LEPA/planning identifiers'}
  null

buildRejection = (chapterKey, field, valueTried, failure, force) ->
  def = OVERRIDE_RULES[failure.rule] ? {severity: 'hard', source: {file: '?', key: '?'}}
  rej =
    chapter:     chapterKey
    field:       field
    value_tried: valueTried
    rule:        failure.rule
    severity:    def.severity
    source:      "#{def.source.file} → #{failure.sourceKey ? def.source.key}"
    reason:      failure.reason
    allowed:     failure.allowed
  rej.force_attempted = true if force
  console.error "[novel_arc_generator] REJECTED override #{chapterKey}.#{field} = #{JSON.stringify(valueTried)} — #{failure.reason} [#{rej.severity} rule '#{failure.rule}', #{rej.source}] allowed: #{JSON.stringify(failure.allowed)}#{if force then ' (force attempted — rule is hard)' else ''}"
  rej

# Fields tracked for provenance (direct + cascade targets).
readChapterField = (rec, name) ->
  switch name
    when 'situation', 'moving_lines', 'derived', 'weather', 'captain_axis'
      rec.internal?[name]
    else rec[name]

applyChapterOverride = (chapterKey, generated, ovRaw, ctx) ->
  {library, situations, binaryToId, baseSeed, chapterCount, casting, t2e} = ctx

  # ── Phase B validation: every field accepted as given or rejected. ──
  rejections = []
  ov     = {}   # field → accepted value
  forced = {}   # field → true (force marker on an ACCEPTED field)
  waived = {}   # field → [soft rule ids force actually waived]

  # Unknown fields → rejection records (no silent ignores).
  for own k, raw of ovRaw when k not in OVERRIDABLE_FIELDS
    {value, force} = normalizeOverrideField raw
    rejections.push buildRejection(chapterKey, k, value,
      {rule: 'overridable_field', reason: "'#{k}' is not an overridable field", allowed: OVERRIDABLE_FIELDS.slice()}, force)

  # class first — its acceptance decides the family the situation must fit.
  fieldOrder = ['class', 'situation', 'moving_lines', 'want', 'success_criterion']
  effClass = generated.class
  for field in fieldOrder when ovRaw[field]?
    {value, force} = normalizeOverrideField ovRaw[field]
    failure = validateOverrideField field, value, effClass, ctx
    if failure?
      if OVERRIDE_RULES[failure.rule]?.severity is 'soft' and force
        (waived[field] ?= []).push failure.rule   # soft + force → waived
      else
        rejections.push buildRejection(chapterKey, field, value, failure, force)
        continue
    ov[field] = value
    forced[field] = true if force
    effClass = String(ov.class) if field is 'class'

  before = JSON.parse JSON.stringify(generated)
  rec    = JSON.parse JSON.stringify(generated)
  idx    = parseInt String(chapterKey).replace(/^ch_0*/, ''), 10

  # class → deterministic re-draw of the chapter under the new class.
  if ov.class? and String(ov.class) isnt rec.class
    {record} = generateChapter(idx, String(ov.class), library, situations, binaryToId, baseSeed, chapterCount, casting, t2e)
    record.beat = rec.beat if rec.beat?   # episode-mode beat role survives
    rec = record

  # Explicit situation / moving_lines land after any re-draw (explicit stays).
  rec.internal.situation    = Number(ov.situation) if ov.situation?
  rec.internal.moving_lines = (Number(l) for l in ov.moving_lines) if ov.moving_lines?
  if ov.situation? or ov.moving_lines?
    situation = null
    for s in situations
      if s?.id is rec.internal.situation
        situation = s
        break
    throw new Error "situation id #{rec.internal.situation} not found in iching_situations.yaml (chapter_overrides #{chapterKey})" unless situation?
    rec.internal.derived      = binaryToId.get(flipLines(situation.glyph_binary, rec.internal.moving_lines)) ? null
    rec.internal.weather      = if casting? then sc.readWeather(situation, casting, t2e) else null
    rec.internal.captain_axis = if casting? then sc.readCaptainAxis(situation, casting, rec.internal.moving_lines) else null

  # Per-chapter authored text — rides on the record; celarien_directive_ite
  # prefers these over the voyage-level spine.want / contract.criterion.
  rec.want              = String(ov.want).trim()              if ov.want?
  rec.success_criterion = String(ov.success_criterion).trim() if ov.success_criterion?

  prov = {}
  for name in ['class', 'situation', 'moving_lines', 'want', 'success_criterion',
               'aperture', 'fortune', 'passenger', 'pool_draws',
               'derived', 'weather', 'captain_axis']
    a = readChapterField rec, name
    b = readChapterField before, name
    continue if JSON.stringify(a ? null) is JSON.stringify(b ? null)
    prov[name] =
      source:    if ov[name]? then 'override' else 'cascade'
      generated: b ? null
  # force / waived markers are shown in the effective arc even when the
  # accepted value happens to equal the generated one.
  for own f of forced
    prov[f] ?= {source: 'override', generated: readChapterField(before, f) ? null}
    prov[f].force = true
  for own f, rules of waived
    prov[f] ?= {source: 'override', generated: readChapterField(before, f) ? null}
    prov[f].waived = rules
  rec.provenance  = prov if Object.keys(prov).length
  rec.rejections  = rejections if rejections.length
  rec

applyChapterOverrides = (arc, overrides, ctx) ->
  return arc unless overrides? and typeof overrides is 'object' and Object.keys(overrides).length
  ctx = Object.assign {}, ctx, {leakTokens: buildLeakTokens(ctx.situations, ctx.casting)}
  arcRejections = []
  for own chapterKey, ov of overrides
    generated = arc.chapters[chapterKey]
    unless generated?
      arcRejections.push buildRejection(chapterKey, '(chapter)', ov,
        {rule: 'chapter_exists', reason: "no chapter '#{chapterKey}' in this arc", allowed: Object.keys(arc.chapters).sort()}, false)
      continue
    unless ov? and typeof ov is 'object' and not Array.isArray(ov)
      arcRejections.push buildRejection(chapterKey, '(chapter)', ov,
        {rule: 'overridable_field', reason: "a chapter's override must be a mapping of field: value", allowed: OVERRIDABLE_FIELDS.slice()}, false)
      continue
    arc.chapters[chapterKey] = applyChapterOverride(chapterKey, generated, ov, Object.assign({}, ctx, {chapterCount: arc.chapter_count}))
  arc.rejections = arcRejections if arcRejections.length
  arc

# ─── Phase D: acceptance (nov_16) ──────────────────────────────────
# Recorded in the OVERRIDE FILE (the human's one edit surface; acceptance is
# an input, and out/ is generated-only per writer/GPT/portfolio.md):
#   run:
#     accepted_chapters: [ch_0003, 7]   # per-chapter accept (bare N ok)
#     voyage_accepted: true             # whole-voyage: freeze ALL + promote
#
# An accepted chapter is FROZEN: its effective arc record is carried
# VERBATIM from the prior run's out/celarien_arc.yaml (marked
# `accepted: true`), its directive/spread are carried by
# celarien_directive_ite from the prior out/ artifacts, and
# celarien_generate_ite keeps its text (regen_chapters on it is refused).
# chapter_overrides targeting an accepted chapter are HELD before the draw
# and rejected with the hard rule `chapter_accepted`. Re-opening = removing
# the chapter from run.accepted_chapters — an explicit human edit.

# "ch_0003", bare "3", array, or comma/space list → canonical chapter keys.
parseChapterList = (raw) ->
  keys = []
  add = (x) ->
    s = String(x ? '').trim()
    return unless s.length
    keys.push(if /^\d+$/.test(s) then "ch_#{s.padStart(4, '0')}" else s)
  if Array.isArray(raw) then add(x) for x in raw
  else add(x) for x in String(raw ? '').split(/[\s,]+/)
  keys

# Mutates arc: replaces accepted chapters with their prior (frozen) records
# and records rejections for held overrides / unfreezable acceptances.
applyAcceptance = (arc, priorArc, acceptedKeys, voyageAccepted, heldOverrides = {}) ->
  effective = if voyageAccepted then Object.keys(arc.chapters ? {}) else (acceptedKeys ? [])
  return arc unless effective.length
  arcRejections = arc.rejections ? []
  for key in effective
    unless arc.chapters[key]?
      arcRejections.push buildRejection(key, '(accept)', 'accepted',
        {rule: 'chapter_accepted', reason: "accepted chapter '#{key}' is not in this arc", allowed: Object.keys(arc.chapters).sort()}, false)
      continue
    prior = priorArc?.chapters?[key]
    if prior?
      frozen = JSON.parse JSON.stringify(prior)
      delete frozen.rejections          # per-run diagnostics — never carried
      frozen.accepted = true
      arc.chapters[key] = frozen
      console.log "[novel_arc_generator] #{key} ACCEPTED — frozen from the prior arc (overrides on it are rejected until re-opened)"
    else
      arcRejections.push buildRejection(key, '(accept)', 'accepted',
        {rule: 'chapter_accepted', reason: "no prior arc record on disk to freeze for '#{key}' — acceptance had no effect this run; the fresh draw stands", allowed: 'a prior out/celarien_arc.yaml containing this chapter'}, false)
    if heldOverrides[key]?
      rec = arc.chapters[key]
      rec.rejections = (rec.rejections ? [])
      rec.rejections.push buildRejection(key, '(chapter_overrides)', heldOverrides[key],
        {rule: 'chapter_accepted', reason: "chapter is accepted/frozen — its override was held, not applied", allowed: 'remove the chapter from run.accepted_chapters to re-open it'}, false)
  arc.rejections = arcRejections if arcRejections.length
  arc

# ─── Assemble the whole arc ────────────────────────────────────────

generateArc = (library, situations, params = {}, casting = null) ->
  authorDescription = String(params.author_description ? '')
  chapterCount = Number(params.chapter_count ? 24)
  actCount = Number(params.act_count ? 4)
  classSeqOverride = params.class_sequence ? null
  # Human planning-time inputs (the spread's spine.want / contract.criterion).
  # Empty → the directive step falls back to situation-derived text, so an
  # un-authored voyage behaves exactly as before. These do NOT feed the PRNG
  # (the seed stays author_description only) — they ride alongside the draw.
  want      = String(params.want ? '').trim()
  criterion = String(params.success_criterion ? '').trim()

  baseSeed = seedFromString authorDescription
  binaryToId = buildBinaryToId(situations)
  t2e = if casting? then sc.trigramEnergy(casting) else {}

  # Per-chapter human overrides (nov_16 Phase A) — applied AFTER the draw,
  # both modes; see applyChapterOverrides above. null/empty → untouched arc.
  overridesCtx = {library, situations, binaryToId, baseSeed, casting, t2e}

  # Episode spine (the 5-beat 30-min arc) — a distinct mode. Classic mode
  # (the per-chapter class cycle) is unchanged for non-episode voyages.
  if String(params.spine_mode ? 'classic') is 'episode'
    arc = generateEpisodeArc(library, situations, params, casting, baseSeed, binaryToId, t2e)
    return applyChapterOverrides(arc, params.chapter_overrides, overridesCtx)

  classSequence = classSeqOverride ? defaultClassSequence(chapterCount, actCount)

  chapters = {}
  for chapterClass, i in classSequence
    idx = i + 1
    {chapterKey, record} = generateChapter(idx, chapterClass, library, situations, binaryToId, baseSeed, chapterCount, casting, t2e)
    chapters[chapterKey] = record

  arc = {
    celarien_arc_version: '0.1-draft'
    seed:
      author_description: authorDescription
      sha256_uint32:      baseSeed
    chapter_count: chapterCount
    act_count:     actCount
    class_sequence: classSequence
    # Authored throughline — consumed by celarien_directive_ite's fillArc.
    spine:    { want: want }
    contract: { criterion: criterion }
    chapters:       chapters
  }
  applyChapterOverrides(arc, params.chapter_overrides, overridesCtx)

# ─── The step ──────────────────────────────────────────────────────

@step =
  desc: "Celarien novel_arc_generator — deterministic, seeded, no LLM (Phase 2)"
  action: (L) ->
    unless L.param('use_celarien_arc', false) is true
      console.log "[novel_arc_generator] gate use_celarien_arc=false — skipping"
      L.done()
      return

    # Voyage inputs are recipe params: set in the voyage config recipe
    # (writer/config/<voyage>.yaml) and tuned per-voyage in
    # writer/override/<voyage>.yaml. The runner merges those layers before
    # the step runs, so L.param is the single authoritative source — no
    # separate celarien_setup.yaml slot.
    params =
      author_description: L.param('author_description', '')
      chapter_count:      L.param('chapter_count', 24)
      act_count:          L.param('act_count', 4)
      class_sequence:     L.param('class_sequence', null)
      # Authored human intent (spine.want / contract.criterion).
      want:               L.param('want', '')
      success_criterion:  L.param('success_criterion', '')
      # Episode mode (the fixed 5-beat 30-min arc). 'classic' = the legacy
      # per-chapter class cycle. Episode adds destination/objective + a drawn foil.
      spine_mode:         L.param('spine_mode', 'classic')
      destination:        L.param('destination', '')
      objective:          L.param('objective', '')
      captain_name:       L.param('captain_name', '')
      # Per-chapter overrides (nov_16 Phase A) — writer/override/<voyage>.yaml
      # novel_arc_generator.chapter_overrides, keyed by chapter key. null = none.
      chapter_overrides:  L.param('chapter_overrides', null)

    # Use L.theLowdown for meta-layer file reads — those aren't
    # producer-consumer artifacts and don't need needs-list
    # declaration. Matches the pattern in iching.coffee / lepa.coffee
    # / story_beats.coffee.
    library    = L.theLowdown('data/celarien_story_library.yaml')?.value
    situations = (L.theLowdown('data/iching_situations.yaml')?.value)?.situations ? []
    casting    = L.theLowdown('data/iching_casting.yaml')?.value ? null

    # ── Acceptance (nov_16 Phase D) ────────────────────────────────
    # Overrides targeting accepted chapters are HELD before the draw (an
    # accepted chapter rejects ALL overrides); after the draw the accepted
    # chapters are frozen verbatim from the prior effective arc.
    acceptedKeys   = parseChapterList L.param('accepted_chapters', null)
    voyageAccepted = L.param('voyage_accepted', false) is true
    heldOverrides  = {}
    if (acceptedKeys.length or voyageAccepted) and params.chapter_overrides? and typeof params.chapter_overrides is 'object'
      kept = {}
      for own k, v of params.chapter_overrides
        if voyageAccepted or k in acceptedKeys then heldOverrides[k] = v else kept[k] = v
      params.chapter_overrides = kept

    arc = generateArc(library, situations, params, casting)

    if acceptedKeys.length or voyageAccepted
      priorArc = try L.theLowdown('out/celarien_arc.yaml')?.value catch then null
      applyAcceptance(arc, priorArc, acceptedKeys, voyageAccepted, heldOverrides)
      console.log "[novel_arc_generator] voyage ACCEPTED — every chapter frozen" if voyageAccepted

    n = Object.keys(arc.chapters).length
    console.log "[novel_arc_generator] emitted #{n} chapters (seed=#{arc.seed.sha256_uint32}, author_len=#{String(params.author_description).length})"

    L.make 'celarien_arc_json', arc

    # ── Review gate: arm restart (nov_16 Phase C) ──────────────────
    # run.review_gate: true (writer/override/<voyage>.yaml) puts the voyage
    # in review: celarien_generate_ite stops before any LLM call, and THIS
    # step arms the runner's restart_here protocol on itself — the memo key
    # below is consumed by the runner's finish() into state/step-<name>.json,
    # so the NEXT resume-launch deletes this step's and all downstream state
    # and re-draws the arc from the then-current override file (edited
    # chapter_overrides included). Gate off → key never written →
    # byte-identical baseline. See pipe_ui_runner.coffee §6 (sacred state
    # protocol; at most one step carries restart_here — this one).
    # (voyage_accepted supersedes the gate: everything is frozen, so there is
    # nothing left to steer — stop re-arming the re-draw loop.)
    if L.param('review_gate', false) is true and not voyageAccepted
      L.saveThis "restart_here:#{L.stepName}", true
      console.log "[novel_arc_generator] review_gate ON — restart_here armed on '#{L.stepName}'; the next launch re-draws the arc from the current overrides"

    L.done()
    return

# ─── Standalone verification ───────────────────────────────────────
# This step does NO direct I/O: data comes in via L.theLowdown (memo
# keys) in the action above, and the generator core is exported below as
# pure functions. For a standalone dev probe that loads the real library
# through the loader modules' fs-fallback (no fs/yaml in this file), see
# ~/claude_zone/test/celarien_dedup_harness.coffee.

# NOTE: use `exports.foo = ...` pattern (not `module.exports = {...}`)
# because CoffeeScript's `@step = {desc, action}` at module top-level
# is `this.step = ...` which mutates the CURRENT module.exports.
# Reassigning `module.exports` here would drop the step the runner
# needs (require(script).step). See the new-style step loader in pipe_ui_runner.coffee.
exports.generateArc           = generateArc
exports.applyChapterOverrides = applyChapterOverrides
exports.applyAcceptance       = applyAcceptance
exports.parseChapterList      = parseChapterList
exports.OVERRIDE_RULES        = OVERRIDE_RULES
exports.buildLeakTokens       = buildLeakTokens
exports.scanOverrideTextForLeaks = scanOverrideTextForLeaks
exports.defaultClassSequence  = defaultClassSequence
exports.seedFromString       = seedFromString
exports.flipLines            = flipLines
exports.buildBinaryToId      = buildBinaryToId
