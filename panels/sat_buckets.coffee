###
  panels/sat_buckets.coffee — three-tier SAT bucket dashboard
  ============================================================

  Shows this pipe's placement in the three-tier ladder:

    Tier 1: elementary reading    (out/elementary_verdict.yaml .bucket)
                                     → can_read | cannot_read
    Tier 2: diary (fixed spine)   (out/sat_verdict_<config>_<side>.yaml .passed)
                                     → can_diary | cannot_diary
    Tier 3: story (fixed spine)   (out/sat_story_verdict.yaml .bucket)
                                     → can_story | cannot_story

  Applies whenever any of those artifact files exist on disk. Each tier
  row renders "— pending" until the corresponding step has run, so this
  panel is safe to show as soon as any tier's recipe has fired.

  DATA SOURCE (rebuilt 2026-11-02): reads generated verdicts from
  <CWD>/out/ — the portfolio location (see writer/GPT/portfolio.md) and the
  same files puppeteer/ui/sat_grades.html scans. The pre-2026-10-27 panel
  read <CWD>/params/ with a 2-file adapted/base naming that sat_ladder no
  longer produces; it now reads the 4-config ablation matrix
  (baseline/kag/chunks/both × adapted/base) that sat_ladder actually writes.

  render_hint is 'table' (was 'custom'): the writer ships no custom client
  renderer, so 'custom' fell back to a raw JSON dump. 'table' renders real
  content with the framework's built-in table renderer, no client JS.
###

yaml = require 'js-yaml'

CONFIGS = ['baseline', 'kag', 'chunks', 'both']
SIDES   = ['adapted', 'base']

# verdict pass flag: sat_ladder's elementary_sat_ite emits `.passed`;
# tolerate the older `.pass` too.
isPass = (v) -> v?.passed ? v?.pass ? false

exports.panel =
  title:        'SAT Buckets'
  render_hint:  'table'
  column:       'after-outputs'
  eager:        true
  poll_seconds: 15

  applies: (ctx) ->
    {fs, path, CWD} = ctx
    probes = ['elementary_verdict.yaml', 'sat_story_verdict.yaml']
    for c in CONFIGS
      for s in SIDES
        probes.push "sat_verdict_#{c}_#{s}.yaml"
    for f in probes
      return true if fs.existsSync(path.join(CWD, 'out', f))
    false

  endpoint: (ctx) ->
    {fs, path, CWD} = ctx
    readYaml = (file) ->
      p = path.join(CWD, 'out', file)
      return null unless fs.existsSync(p)
      try yaml.load(fs.readFileSync(p, 'utf8')) catch then null

    # Tier 1 — elementary reading.
    elem = readYaml 'elementary_verdict.yaml'
    tier1 =
      tier:    'Tier 1 — Elementary Reading'
      verdict: (elem?.bucket ? (if elem? then (if isPass(elem) then 'can_read' else 'cannot_read') else '— pending'))
      detail:  (if elem? then "bucket=#{elem?.bucket ? '?'}" else 'no out/elementary_verdict.yaml yet')

    # Tier 2 — diary, 4-config ablation × adapted/base. can_diary iff the
    # adapted side passes in ANY config (best-of); detail lists each cell.
    cells = []
    anyAdaptedPass = false
    anyPresent = false
    for c in CONFIGS
      a = readYaml "sat_verdict_#{c}_adapted.yaml"
      b = readYaml "sat_verdict_#{c}_base.yaml"
      anyPresent = true if a? or b?
      anyAdaptedPass = true if a? and isPass(a)
      mark = (v) -> if not v? then '·' else (if isPass(v) then '✓' else '✗')
      cells.push "#{c} A#{mark(a)}/B#{mark(b)}"
    tier2 =
      tier:    'Tier 2 — Diary (fixed spine)'
      verdict: (if not anyPresent then '— pending' else (if anyAdaptedPass then 'can_diary' else 'cannot_diary'))
      detail:  (if anyPresent then cells.join('  ') else 'no out/sat_verdict_*_*.yaml yet')

    # Tier 3 — story.
    story = readYaml 'sat_story_verdict.yaml'
    tier3 =
      tier:    'Tier 3 — Story (fixed spine)'
      verdict: (story?.bucket ? (if story? then (if isPass(story) then 'can_story' else 'cannot_story') else '— pending'))
      detail:  (if story? then "bucket=#{story?.bucket ? '?'}" else 'no out/sat_story_verdict.yaml yet')

    columns: [
      {key: 'tier',    label: 'Tier'}
      {key: 'verdict', label: 'Verdict'}
      {key: 'detail',  label: 'Detail'}
    ]
    rows: [tier1, tier2, tier3]
