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

  # Pool draws — seeded per chapter, per pool type
  poolPrng = makeChapterPrng(baseSeed, idx, 'pools')
  pools = library?.pools ? {}
  poolDraws = {}
  if pools.scenes?
    poolDraws.scenes = pickN(poolPrng, Object.keys(pools.scenes), 2)
  if pools.characters?
    poolDraws.characters = pickN(poolPrng, Object.keys(pools.characters), 2)
  if pools.disturbances?
    disturbGroup = pools.disturbances[chapterClass] ? {}
    disturbGroupKeys = Object.keys(disturbGroup)
    disturbances = pickN(poolPrng, disturbGroupKeys, Math.min(1, disturbGroupKeys.length))
    if aperture isnt 'none' and pools.disturbances.mythic?
      disturbances = disturbances.concat pickN(poolPrng, Object.keys(pools.disturbances.mythic), 1)
    poolDraws.disturbances = disturbances
  if pools.soundings?
    poolDraws.soundings = pickN(poolPrng, Object.keys(pools.soundings), 1)
  if pools.bearings?
    poolDraws.bearings = pickN(poolPrng, Object.keys(pools.bearings), 1)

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

  # Episode spine (the 5-beat 30-min arc) — a distinct mode. Classic mode
  # (the per-chapter class cycle) is unchanged for non-episode voyages.
  if String(params.spine_mode ? 'classic') is 'episode'
    return generateEpisodeArc(library, situations, params, casting, baseSeed, binaryToId, t2e)

  classSequence = classSeqOverride ? defaultClassSequence(chapterCount, actCount)

  chapters = {}
  for chapterClass, i in classSequence
    idx = i + 1
    {chapterKey, record} = generateChapter(idx, chapterClass, library, situations, binaryToId, baseSeed, chapterCount, casting, t2e)
    chapters[chapterKey] = record

  {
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

    # Use L.theLowdown for meta-layer file reads — those aren't
    # producer-consumer artifacts and don't need needs-list
    # declaration. Matches the pattern in iching.coffee / lepa.coffee
    # / story_beats.coffee.
    library    = L.theLowdown('data/celarien_story_library.yaml')?.value
    situations = (L.theLowdown('data/iching_situations.yaml')?.value)?.situations ? []
    casting    = L.theLowdown('data/iching_casting.yaml')?.value ? null

    arc = generateArc(library, situations, params, casting)
    n = Object.keys(arc.chapters).length
    console.log "[novel_arc_generator] emitted #{n} chapters (seed=#{arc.seed.sha256_uint32}, author_len=#{String(params.author_description).length})"

    L.make 'celarien_arc_json', arc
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
exports.generateArc          = generateArc
exports.defaultClassSequence = defaultClassSequence
exports.seedFromString       = seedFromString
exports.flipLines            = flipLines
exports.buildBinaryToId      = buildBinaryToId
