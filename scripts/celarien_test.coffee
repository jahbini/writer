###
  celarien_test.coffee — the celarien test suite (Phase 4 per CELARIEN.md,
  extended per nov_16 Phase E).

  RELOCATED writer-side 2026-11-17: the draw scripts moved back to
  writer/scripts on 2026-11-03 but this suite stayed in puppeteer/scripts,
  broken at require time ("Cannot find module './novel_arc_generator'").
  This is the live copy; paths resolve from the script's own location so
  the suite runs on laptop and mini alike.

  Standalone (no live pipe, no LLM):
    (a)  determinism — same seed, byte-identical arc
    (b)  transformation — every line-set bit-flip resolves to a valid id
    (c)  leak — directives contain no internal vocabulary
    (d)  gates-off — gate guards present in every celarien step
    (e)  no-override regression + the three verified voyage seeds
    (f)  single-chapter override isolation
    (g)  cascade (situation / moving_lines re-derivation)
    (h)  every rejection class, record completeness, sibling independence
    (i)  force — hard refuses (force_attempted), soft waives (as-given)
    (j)  leak scan on override text (reject dirty, accept clean, scan output)
    (k)  acceptance — freeze verbatim, held overrides, re-open, voyage accept

  Run:  cd ~/writer && coffee scripts/celarien_test.coffee
  Exit: 0 = all pass, 1 = any fail.

  Report: writer/GPT/story/celarien_status.md.
###

fs   = require 'fs'
path = require 'path'
yaml = require 'js-yaml'

WRITER  = path.resolve __dirname, '..'
SCRIPTS = __dirname

gen = require path.join(SCRIPTS, 'novel_arc_generator.coffee')
dir = require path.join(SCRIPTS, 'celarien_directive_ite.coffee')
{generateArc, seedFromString, flipLines, buildBinaryToId,
 applyChapterOverrides, applyAcceptance, OVERRIDE_RULES} = gen
{fillArc, freezeDirectives} = dir

library    = yaml.load fs.readFileSync(path.join(WRITER, 'data', 'celarien_story_library.yaml'), 'utf8')
situations = (yaml.load fs.readFileSync(path.join(WRITER, 'data', 'iching_situations.yaml'), 'utf8')).situations
casting    = yaml.load fs.readFileSync(path.join(WRITER, 'data', 'iching_casting.yaml'), 'utf8')

# ── Test framework (tiny) ─────────────────────────────────────────

passes = 0
fails = 0
report = []

test = (name, fn) ->
  try
    fn()
    passes += 1
    report.push {ok: true, name: name}
  catch err
    fails += 1
    report.push {ok: false, name: name, error: String(err?.message ? err)}

assertEq = (a, b, label) ->
  aStr = if typeof a is 'object' then JSON.stringify(a) else String(a)
  bStr = if typeof b is 'object' then JSON.stringify(b) else String(b)
  throw new Error "#{label}: expected #{bStr}, got #{aStr}" unless aStr is bStr

assertTrue = (v, label) ->
  throw new Error "#{label}: expected true, got #{JSON.stringify(v)}" unless v is true

canon = (o) -> JSON.stringify o

# Mute the rejection/freeze console chatter inside tests (the records are
# what we assert on); restore on exit.
_cerr = console.error
_clog = console.log
quiet = (fn) ->
  console.error = (->)
  console.log = (->)
  try fn() finally
    console.error = _cerr
    console.log = _clog

SEED = 'A Celarien voyage arc: standard demonstration seed.'
BASE_PARAMS = {author_description: SEED, chapter_count: 24, act_count: 4}

arcWith = (overrides = null) ->
  p = JSON.parse JSON.stringify(BASE_PARAMS)
  p.chapter_overrides = overrides if overrides?
  quietArc = null
  quiet -> quietArc = generateArc(library, situations, p, casting)
  quietArc

familyOf = (klass) -> library.chapter_classes[klass].internal.family

# ── (a) Determinism ───────────────────────────────────────────────

test '(a) determinism — same seed yields byte-identical arc', ->
  y1 = yaml.dump(arcWith(), {sortKeys: true, noRefs: true})
  y2 = yaml.dump(arcWith(), {sortKeys: true, noRefs: true})
  throw new Error "arcs differ (bytes)" unless y1 is y2

test '(a2) determinism — different seed yields different arc', ->
  a1 = generateArc(library, situations, {author_description: 'seed alpha', chapter_count: 12}, casting)
  a2 = generateArc(library, situations, {author_description: 'seed beta',  chapter_count: 12}, casting)
  throw new Error "arcs identical despite different seed" if canon(a1) is canon(a2)

# ── (b) Transformation ────────────────────────────────────────────

test '(b) transformation — all 64 unique glyph_binary present in situations', ->
  binaries = new Set(s.glyph_binary for s in situations when typeof s?.glyph_binary is 'string')
  assertEq binaries.size, 64, "unique glyph_binary count"
  for b from binaries
    throw new Error "malformed glyph_binary: #{b}" unless /^[01]{6}$/.test(b)

test '(b) transformation — every line-set bit-flip yields a valid situation id', ->
  binaryToId = buildBinaryToId(situations)
  positions = [1, 2, 3, 4, 5, 6]
  chooseK = (arr, k, start = 0, prefix = []) ->
    return [prefix] if prefix.length is k
    return [] if start >= arr.length
    out = []
    for i in [start...arr.length]
      out = out.concat chooseK(arr, k, i + 1, prefix.concat([arr[i]]))
    out
  subsets = []
  subsets = subsets.concat chooseK(positions, k) for k in [3, 4, 5]
  assertEq subsets.length, 41, "line-set count (C(6,3)+C(6,4)+C(6,5))"
  bad = 0
  for s in situations
    for lineSet in subsets
      bad += 1 unless Number.isInteger(binaryToId.get(flipLines(s.glyph_binary, lineSet)))
  assertEq bad, 0, "invalid flips"

# ── (c) Leak ──────────────────────────────────────────────────────
# Forbidden tokens: label-as-key planning vocabulary only. Common English
# words that coincide with spread position names are deliberately absent.

FORBIDDEN_TOKENS = [
  'glyph_binary', 'name_internal', 'moving_lines', 'celarien_arc_version'
  'sha256_uint32', 'kag_emotion_map'
  'anima_forward', 'ethos_forward', 'ethos_hypertrophy_pathos_vacancy', 'logos_inputs'
  'hexagram', 'I Ching', 'iching_situations', 'iching_casting', 'king_wen'
  '\ninternal:', 'lepa_affinity'
]

scanDirectives = (directives) ->
  bodies = directives.map((d) -> "#{d.steer ? ''}\n#{d.directive}").join('\n\n---\n\n')
  hits = (tok for tok in FORBIDDEN_TOKENS when bodies.indexOf(tok) >= 0)
  throw new Error "leak: #{hits.join(', ')}" if hits.length
  m = bodies.match /situation:\s*\d/
  throw new Error "hexagram id leak: '#{m[0]}'" if m

test '(c) leak — directives contain no internal vocabulary', ->
  {directives} = fillArc(arcWith(), library, situations)
  scanDirectives directives

# ── (d) Gates-off guards (source scan, writer-side paths) ─────────

GUARD_RE = /unless L\.param\('use_celarien_arc', false\) is true[\s\S]*?L\.done\(\)[\s\S]*?return/
for stepFile in ['novel_arc_generator', 'celarien_directive_ite', 'celarien_generate_ite', 'celarien_audit_ite', 'celarien_stitch_ite']
  do (stepFile) ->
    test "(d) gates-off — #{stepFile} guards on use_celarien_arc", ->
      src = fs.readFileSync path.join(SCRIPTS, "#{stepFile}.coffee"), 'utf8'
      throw new Error "no gate-off guard found" unless GUARD_RE.test(src)

# ── (e) No-override regression + verified voyage seeds ────────────

test '(e) no-override regression — absent, null, and {} overrides are byte-identical', ->
  plain = generateArc(library, situations, JSON.parse(JSON.stringify(BASE_PARAMS)), casting)
  assertEq canon(arcWith(null)), canon(plain), "null overrides"
  assertEq canon(arcWith({})),   canon(plain), "empty overrides"
  noProv = Object.keys(plain.chapters).every (k) -> not plain.chapters[k].provenance? and not plain.chapters[k].rejections?
  assertTrue noProv, "no provenance/rejections keys on a clean arc"

# Runner-equivalent recipe resolution (include merge, BASE wins; then the
# override layer wins) — the verified seeds depend only on author_description.
isPlainObject = (v) -> v? and typeof v is 'object' and not Array.isArray(v)
deepMerge = (target, source) ->
  return target unless source?
  for own k, v of source
    if v is null then delete target[k]; continue
    if isPlainObject(v) and isPlainObject(target[k]) then deepMerge target[k], v
    else target[k] = (Array.isArray(v) and v.slice()) or v
  target
resolveVoyage = (name) ->
  spec = yaml.load fs.readFileSync(path.join(WRITER, 'config', "#{name}.yaml"), 'utf8')
  merged = JSON.parse JSON.stringify(spec)
  for inc in (spec.include ? [])
    merged = deepMerge merged, yaml.load(fs.readFileSync(path.join(WRITER, 'config', inc), 'utf8'))
  ovPath = path.join(WRITER, 'override', "#{name}.yaml")
  merged = deepMerge(merged, yaml.load(fs.readFileSync(ovPath, 'utf8'))) if fs.existsSync(ovPath)
  merged

VERIFIED_SEEDS = {grain_run: 3600085183, tainaron: 4122582555, siwa_road: 2337430182}

test '(e2) verified seeds — grain_run / tainaron / siwa_road unchanged', ->
  for own name, expected of VERIFIED_SEEDS
    nag = resolveVoyage(name).novel_arc_generator ? {}
    assertEq seedFromString(String(nag.author_description ? '')), expected, "#{name} seed"

# ── (f) Single-chapter override isolation ─────────────────────────

test '(f) isolation — overriding one chapter leaves every other chapter byte-identical', ->
  ref = arcWith()
  ov  = arcWith {ch_0003: {want: 'Suite want: bring the amphorae home unbroken.'}}
  for k in Object.keys(ref.chapters) when k isnt 'ch_0003'
    assertEq canon(ov.chapters[k]), canon(ref.chapters[k]), k
  {directives: dRef} = fillArc(ref, library, situations)
  {directives: dOv}  = fillArc(ov,  library, situations)
  for d, i in dRef when d.chapter_key isnt 'ch_0003'
    assertEq canon(dOv[i]), canon(d), d.chapter_key
  assertTrue dOv[2].directive.indexOf('Suite want: bring the amphorae home unbroken.') >= 0, "override want rendered"
  assertEq ov.chapters.ch_0003.provenance?.want?.source, 'override', "provenance"

# ── (g) Cascade ───────────────────────────────────────────────────

test '(g) cascade — situation override re-derives derived/weather/captain_axis, keeps lines', ->
  ref = arcWith()
  refCh = ref.chapters.ch_0002
  newSit = (id for id in familyOf(refCh.class) when id isnt refCh.internal.situation)[0]
  ch = arcWith({ch_0002: {situation: newSit}}).chapters.ch_0002
  assertEq ch.internal.situation, newSit, "situation applied"
  assertEq canon(ch.internal.moving_lines), canon(refCh.internal.moving_lines), "lines kept"
  sitEntry = (s for s in situations when s.id is newSit)[0]
  expDerived = buildBinaryToId(situations).get(flipLines(sitEntry.glyph_binary, ch.internal.moving_lines)) ? null
  assertEq ch.internal.derived, expDerived, "derived re-derived"
  assertEq ch.provenance?.situation?.source, 'override', "situation provenance"
  assertEq ch.provenance?.derived?.source, 'cascade', "derived provenance"
  assertEq ch.provenance?.situation?.generated, refCh.internal.situation, "generated value recoverable"

test '(g2) cascade — moving_lines override keeps weather (situation-only input)', ->
  ref = arcWith().chapters.ch_0002
  lines = if canon(ref.internal.moving_lines) is canon([1, 2, 3]) then [4, 5, 6] else [1, 2, 3]
  ch = arcWith({ch_0002: {moving_lines: lines}}).chapters.ch_0002
  assertEq canon(ch.internal.moving_lines), canon(lines), "lines applied"
  assertEq canon(ch.internal.weather), canon(ref.internal.weather), "weather untouched"
  assertEq ch.provenance?.moving_lines?.source, 'override', "provenance"

test '(g3) cascade — class override re-draws from the new family; explicit situation survives', ->
  ref = arcWith().chapters.ch_0001
  newClass = if ref.class is 'pirates' then 'games' else 'pirates'
  ch = arcWith({ch_0001: {class: newClass}}).chapters.ch_0001
  assertEq ch.class, newClass, "class applied"
  assertTrue ch.internal.situation in familyOf(newClass), "situation from new family"
  pin = (id for id in familyOf(newClass) when id isnt ref.internal.situation)[0]
  ch2 = arcWith({ch_0001: {class: newClass, situation: pin}}).chapters.ch_0001
  assertEq ch2.internal.situation, pin, "explicit situation survives the re-draw"

# ── (h) Rejection classes ─────────────────────────────────────────

rejOf = (overrides, key = 'ch_0002') -> arcWith(overrides).chapters[key].rejections?[0]

test '(h) rejection — unknown field → overridable_field', ->
  r = rejOf {ch_0002: {hexagram: 5}}
  assertEq r?.rule, 'overridable_field', "rule"
  assertEq canon(r?.allowed), canon(['class', 'situation', 'moving_lines', 'want', 'success_criterion']), "allowed"

test '(h2) rejection — unknown chapter → chapter_exists at arc level', ->
  a = arcWith {ch_9999: {want: 'nope'}}
  assertEq a.rejections?[0]?.rule, 'chapter_exists', "rule"
  assertEq canon(a.chapters), canon(arcWith().chapters), "chapters untouched"

test '(h3) rejection — undefined class → class_defined; sibling override still applies', ->
  a = arcWith {ch_0005: {class: 'kraken', want: 'Suite want: hold the convoy together.'}}
  ch = a.chapters.ch_0005
  assertEq ch.rejections?[0]?.rule, 'class_defined', "rule"
  assertEq ch.class, arcWith().chapters.ch_0005.class, "class unchanged"
  assertEq ch.want, 'Suite want: hold the convoy together.', "sibling want applied"

test '(h4) rejection — nonexistent situation id → situation_exists, record complete', ->
  r = rejOf {ch_0002: {situation: 999}}
  assertEq r?.rule, 'situation_exists', "rule"
  assertTrue r?.chapter is 'ch_0002' and r?.field is 'situation' and r?.value_tried is 999 and
    r?.severity is 'hard' and String(r?.reason ? '').length > 0 and r?.allowed?, "record fields"
  assertTrue String(r?.source ? '').indexOf('iching_situations.yaml') >= 0, "source quotes file"

test '(h5) rejection — out-of-family situation → situation_in_family, allowed = family', ->
  ref = arcWith().chapters.ch_0002
  outside = (s.id for s in situations when s.id not in familyOf(ref.class))[0]
  r = rejOf {ch_0002: {situation: outside}}
  assertEq r?.rule, 'situation_in_family', "rule"
  assertEq canon(r?.allowed), canon(familyOf(ref.class)), "allowed lists the family"

test '(h6) rejection — moving_lines mechanics (dup / count / range)', ->
  for bad in [[1, 1, 2], [1], [0, 2, 9], [1, 2, 3, 4, 5, 6]]
    assertEq rejOf({ch_0002: {moving_lines: bad}})?.rule, 'moving_lines_mechanics', JSON.stringify(bad)

test '(h7) rejection — moving_lines order: rejected, never silently sorted', ->
  a = arcWith {ch_0002: {moving_lines: [5, 3, 1]}}
  assertEq a.chapters.ch_0002.rejections?[0]?.rule, 'moving_lines_order', "rule"
  assertEq canon(a.chapters.ch_0002.internal.moving_lines),
    canon(arcWith().chapters.ch_0002.internal.moving_lines), "generated lines stay"

test '(h8) rejection — a rejected override changes nothing', ->
  ref = arcWith().chapters.ch_0002
  a = arcWith {ch_0002: {situation: 999}}
  ch = JSON.parse canon(a.chapters.ch_0002)
  delete ch.rejections
  assertEq canon(ch), canon(ref), "chapter unchanged apart from the rejection record"

# ── (i) Force ─────────────────────────────────────────────────────

test '(i) force on a HARD rule — still rejected, force_attempted recorded', ->
  r = rejOf {ch_0002: {situation: {value: 999, force: true}}}
  assertEq r?.rule, 'situation_exists', "rule"
  assertEq r?.force_attempted, true, "force_attempted"

test '(i2) force on a SOFT rule — waived, value kept AS GIVEN, shown in provenance', ->
  OVERRIDE_RULES.moving_lines_order.severity = 'soft'
  try
    ch = arcWith({ch_0002: {moving_lines: {value: [5, 3, 1], force: true}}}).chapters.ch_0002
    assertEq canon(ch.internal.moving_lines), canon([5, 3, 1]), "accepted unsorted (never adjusted)"
    assertEq ch.provenance?.moving_lines?.force, true, "force shown"
    assertEq canon(ch.provenance?.moving_lines?.waived), canon(['moving_lines_order']), "waived rule shown"
    r = rejOf {ch_0002: {moving_lines: [5, 3, 1]}}
    assertEq r?.rule, 'moving_lines_order', "soft without force still rejects"
  finally
    OVERRIDE_RULES.moving_lines_order.severity = 'hard'

# ── (j) Leak scan on override text ────────────────────────────────

test '(j) leak — dirty override text rejected (want and criterion)', ->
  assertEq rejOf({ch_0003: {want: 'The hexagram points north.'}}, 'ch_0003')?.rule, 'hygiene_no_internal_vocab', "want"
  assertEq rejOf({ch_0003: {success_criterion: 'Echo qian_creative in the close.'}}, 'ch_0003')?.rule, 'hygiene_no_internal_vocab', "criterion"

test '(j2) leak — clean override text accepted and the full directive set still scans clean', ->
  a = arcWith {ch_0003: {want: 'Bring the grain through the strait before the ice.', success_criterion: 'The quay is paid and the crew walks off whole.'}}
  assertTrue not a.chapters.ch_0003.rejections?, "clean text accepted"
  {directives} = fillArc(a, library, situations)
  scanDirectives directives

test '(j3) leak — natural prose near forbidden shapes does not false-positive', ->
  a = arcWith {ch_0003: {want: 'He kept moving, lines of rigging taut.'}}
  assertTrue not a.chapters.ch_0003.rejections?, "no false positive"

# ── (k) Acceptance (nov_16 Phase D) ───────────────────────────────

test '(k) accept — frozen verbatim from the prior arc; held override rejected', ->
  prior = arcWith {ch_0002: {want: 'Prior steered want.'}}
  fresh = arcWith()
  quiet -> applyAcceptance(fresh, prior, ['ch_0002'], false, {ch_0002: {want: 'New override on accepted.'}})
  ch = fresh.chapters.ch_0002
  assertEq ch.want, 'Prior steered want.', "prior effective state kept"
  assertEq ch.accepted, true, "accepted marker"
  assertEq ch.rejections?[0]?.rule, 'chapter_accepted', "held override rejected"

test '(k2) accept — no prior record → rejection, fresh draw stands', ->
  fresh = arcWith()
  before = canon(fresh.chapters.ch_0004)
  quiet -> applyAcceptance(fresh, null, ['ch_0004'], false, {})
  assertEq fresh.rejections?[0]?.rule, 'chapter_accepted', "arc-level rejection"
  assertEq canon(fresh.chapters.ch_0004), before, "fresh draw stands"

test '(k3) accept — frozen directive survives a re-steered neighbor (leaving flank)', ->
  arcA = arcWith()
  {filledArc: fA, directives: dA} = fillArc(arcA, library, situations)
  steer = (id for id in familyOf(arcA.chapters.ch_0001.class) when id isnt arcA.chapters.ch_0001.internal.situation)[0]
  arcB = arcWith {ch_0001: {situation: steer}}
  {filledArc: fB, directives: dB} = fillArc(arcB, library, situations)
  freshB2 = (d for d in dB when d.chapter_key is 'ch_0002')[0]
  priorA2 = (d for d in dA when d.chapter_key is 'ch_0002')[0]
  throw new Error "test is vacuous — neighbor change did not shift ch_0002" if canon(freshB2) is canon(priorA2)
  quiet -> freezeDirectives(fB, dB, fA, dA, ['ch_0002'], false)
  frozenB2 = (d for d in dB when d.chapter_key is 'ch_0002')[0]
  assertEq canon(frozenB2), canon(priorA2), "directive carried verbatim"
  assertEq fB.chapters.ch_0002.accepted, true, "filled-arc chapter marked accepted"

test '(k4) accept — voyage_accepted freezes every chapter', ->
  prior = arcWith()
  fresh = arcWith()
  quiet -> applyAcceptance(fresh, prior, [], true, {})
  allFrozen = Object.keys(fresh.chapters).every (k) -> fresh.chapters[k].accepted is true
  assertTrue allFrozen, "all chapters frozen"

# ── Report ────────────────────────────────────────────────────────

console.log ""
for r in report
  status = if r.ok then '✓' else '✗'
  msg = if r.ok then '' else "  → #{r.error}"
  console.log "  #{status} #{r.name}#{msg}"
console.log ""
console.log "  #{passes} passed, #{fails} failed"
process.exit(if fails > 0 then 1 else 0)
