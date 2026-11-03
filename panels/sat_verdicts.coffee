###
  panels/sat_verdicts.coffee — writer's Elementary SAT Verdicts panel
  ===================================================================

  Renders the per-check pass/fail verdicts emitted by
  ~/writer/scripts/elementary_sat_ite.coffee, as aliased 8× in
  sat_ladder.yaml — one verdict per (config, side) across the diary
  ablation matrix:

      config ∈ {baseline, kag, chunks, both}   side ∈ {adapted, base}

  Each lands on disk at  <CWD>/out/sat_verdict_<config>_<side>.yaml.

  A pipe `applies` for this panel iff at least one of those files exists.

  Verdict shape (as produced by elementary_sat_ite):
    { side, passed,
      checks: {
        structureCount:   {passed, ...}, characterLock: {passed, ...},
        freshnessCopy:     {passed, ...}, premiseAdherence: {passed, ...},
        checkStructureOrder:{passed, ...}, checkInvariantPreserving:{passed, ...}
      } }

  DATA SOURCE (rebuilt 2026-11-02): reads <CWD>/out/ (the portfolio
  location — see writer/GPT/portfolio.md) with the 4-config ablation
  naming. The pre-2026-10-27 panel read <CWD>/params/sat_verdict_<side>.yaml
  (a 2-file naming sat_ladder no longer emits). render_hint is 'table'
  (was 'custom' with no client renderer → JSON dump); one row per cell,
  one column per check, ✓/✗ cells.
###

yaml = require 'js-yaml'

CONFIGS = ['baseline', 'kag', 'chunks', 'both']
SIDES   = ['adapted', 'base']

# The six checks, in render order. label = compact column head.
CHECKS = [
  {key: 'structureCount',           label: 'struct'}
  {key: 'characterLock',            label: 'charLock'}
  {key: 'freshnessCopy',            label: 'fresh'}
  {key: 'premiseAdherence',         label: 'premise'}
  {key: 'checkStructureOrder',      label: 'order'}
  {key: 'checkInvariantPreserving', label: 'invariant'}
]

exports.panel =
  title:        'Elementary SAT'
  render_hint:  'table'
  column:       'after-outputs'
  eager:        true
  poll_seconds: 15

  applies: (ctx) ->
    {fs, path, CWD} = ctx
    for c in CONFIGS
      for s in SIDES
        return true if fs.existsSync(path.join(CWD, 'out', "sat_verdict_#{c}_#{s}.yaml"))
    false

  endpoint: (ctx) ->
    {fs, path, CWD} = ctx
    mark = (b) -> if b then '✓' else '✗'
    rows = []
    for c in CONFIGS
      for s in SIDES
        p = path.join(CWD, 'out', "sat_verdict_#{c}_#{s}.yaml")
        continue unless fs.existsSync(p)
        v = try yaml.load(fs.readFileSync(p, 'utf8')) catch then null
        row = {config: c, side: s, passed: (if v? then mark(v?.passed ? v?.pass ? false) else '?')}
        for chk in CHECKS
          row[chk.key] = (if v?.checks?[chk.key]? then mark(v.checks[chk.key].passed) else '·')
        rows.push row

    columns: [
      {key: 'config', label: 'Config'}
      {key: 'side',   label: 'Side'}
      {key: 'passed', label: 'Pass'}
    ].concat(CHECKS.map (chk) -> {key: chk.key, label: chk.label})
    rows: rows
