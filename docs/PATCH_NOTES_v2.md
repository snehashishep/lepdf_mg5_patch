# LePDF-MG5 patch update (v2)

This update touches **exactly two files** from the original
`lepdf_mg5_patch_package_neutrino_fix` package. No other file in the
package (grid data, `.info` files, catalog, `run_card.dat` template,
`setrun.f`, `setrun_gen.f`, `run.inc`, `madgraph_interface.py`,
`banner.py`, the `madevent_*` template files) was modified in any way —
verified with a full recursive diff against the original package.

Two independent bugs were found and fixed, both discovered while
validating computed cross sections against Table 1 of the LePDF
phenomenology paper (Capdevilla, Garosi, Marzocca & Stechauner,
arXiv:2410.21383). Together they closed a systematic ~2x deficit
(muon-valence-dominated channels) and a systematic ~2-4x excess
(neutrino-initiated channels) down to a few percent agreement across
all five processes in that table.

---

## 1. `Template/LO/Source/lepdf_interface.f`

**Problem:** the valence lepton's PDF is sharply peaked as x->1 (the
residual "no resolvable emission" / Sudakov delta-function-like piece).
The grid file's own raw tabulated value at x=1 is a large-but-finite
numerical proxy for this piece, not a genuine function value. No
correction for this existed in the original patch package at all --
`LEPDF_XF` returned the bare bilinearly-interpolated grid value
unconditionally, everywhere, including this artifact-prone region.

**Fix, following the two-condition prescription of Asadi, Homiller,
Radick & Yu (arXiv:2412.14235, Sec 3.1):**

- New subroutine `LEPDF_COMPUTE_RESCALE(IBEAM)`, called once per beam
  at `LEPDF_LOAD` time. It:
  - Auto-detects which of the 4 candidate (particle, antiparticle)
    column pairs -- {eL,eR}, {eLb,eRb}, {muL,muR}, {muLb,muRb} -- is
    this beam's true valence pair (largest value at x=x_max, Q=Q_min),
    and algebraically derives its charge-conjugate partner columns via
    the grid's fixed +/-9 column offset.
  - Computes the valence pair's "bulk" NUMBER integral (integral of f,
    not x*f) via a fine two-segment quadrature (log-spaced x_min->0.9,
    uniform 0.9->`LEPDF_XSAFE`), using the exact same interpolation
    (`LEPDF_XF_RAW`) MadEvent samples from at run time. Integration
    deliberately STOPS at `LEPDF_XSAFE` = 0.999 rather than continuing
    to x=1: extending it further was found empirically to interpolate
    into the grid's discretized delta-function artifact, manufacturing
    spurious extra area that *grows* with Q -- confirmed directly, the
    naive all-the-way-to-1 version gave a valence integral that
    *increased* with Q, when momentum/number conservation requires it
    to decrease (radiation depletes the valence peak as Q grows).
  - Computes the antiparticle partner columns' NUMBER integral over
    the *full* x-range via plain grid-node trapezoidal sum (safe: these
    are small, smooth, sea-like content with no near-x=1 structure).
  - Fixes the missing probability via the paper's condition (1): total
    muon number (summing signed muon + anti-muon contributions) equals
    unity, restricted to only the 4 muon-flavor columns (NOT a
    momentum sum over all 59 species, which was an earlier, incorrect
    version of this same idea).
  - Splits the missing probability between the two valence columns via
    condition (2): preserves the bulk's own separately-integrated L/R
    ratio (`NUM_VAL1/NUM_VAL2`), not a point-wise ratio at any single x.
- `LEPDF_XF` now returns the raw interpolated value unchanged for
  x < `LEPDF_XSAFE`, and replaces it entirely with a wide top-hat bump
  spanning `[LEPDF_XSAFE, 1]` (height = c(Q)/(1-`LEPDF_XSAFE`), i.e.
  area = c(Q)) for x >= `LEPDF_XSAFE`. No narrow transition window is
  used (an earlier attempt with a narrow erf window and a 1e-4-wide
  bump was tried and found to make cross sections *worse*, because
  with a window that narrow the fine-quadrature calibration -- before
  the x_safe fix -- found zero missing probability to inject, so the
  window suppressed real, already-correct probability with nothing to
  compensate it).

**Result:** the two muon-valence-dominated channels in Table 1 went
from ~52% and unphysically-signed deficits to 0.4% and 3.1% agreement
with the paper.

## 2. `madgraph/iolibs/export_v4.py`

**Problem:** the generic MG5 routine used to determine each beam's
number of physical spin states (`get_spin_state_initial()`, calling
`get_helicity_states()` in `base_objects.py`) returns 2 for *any*
spin-1/2 particle, with no awareness of a model's coupling structure.
A muon genuinely has 2 populated helicity states. An SM neutrino does
not: only one chirality ever couples to anything (there is no
right-handed neutrino / left-handed antineutrino field in the model at
all), and the LePDF grid itself reflects this -- neutrino flux is a
single tabulated column, never split into two helicities the way muL/
muR are. Using the generic value of 2 for a neutrino-initiated beam
over-divides `IDEN_EFF`, inflating the cross section by a factor of 2
per neutrino leg (4x when both beams are neutrino-initiated).

**Fix:** at both call sites that populate `replace_dict['nb_spin_state1']`
/ `['nb_spin_state2']` (the single-process and grouped-process export
paths), added an explicit PDG-based override: if the corresponding
beam's initial-state particle has `abs(pdg) in (12, 14, 16)` (an SM
neutrino flavor), force that beam's spin-state count to 1 instead of
using the generic result.

**Result:** the three neutrino-initiated channels in Table 1, which
had been high by measured factors of 2.03x, 3.99x, and 3.76x, came
into agreement with the paper at 1.5%, 0.2%, and 6% respectively.

---

## Combined validation: Table 1 of arXiv:2410.21383, 3 TeV column

| Process | Channel | This patch | Paper | Ratio |
|---|---|---|---|---|
| mu- mu+ > vm vm~ h  | CC | 478.5 fb  | 480.3 (+0.8/-0.7) fb | 0.996 |
| mu- mu+ > mu- mu+ h | NC | 49.2 fb   | 47.7 (+0.6/-0.8) fb  | 1.031 |
| mu- vm~ > mu- vm~ h | NC | 2.437 fb  | 2.4 (+1.6/-1.2) fb   | 1.015 |
| vm vm~ > mu- mu+ h  | CC | 0.1895 fb | 0.19 (+0.45/-0.15) fb| 0.998 |
| vm vm~ > vm vm~ h   | NC | 0.0751 fb | 0.08 (+0.17/-0.06) fb| 0.939 |

All five processes generated with `group_subprocesses=False`,
`dynamical_scale_choice=4`, `scalefact=0.5` (mu_F = sqrt(shat)/2, per
the paper's own convention), no ISR/PDF on the "bare" comparisons and
both beams LePDF-active for the folded numbers above.

Note: `group_subprocesses=False` remains required for the fold to
apply at all -- with the default `group_subprocesses=True`, MadGraph
compiles the ALOHA-optimized `matrix1_optim.f` rather than the plain
`matrix.f`/`matrix1_orig.f` this patch modifies, and the fold is
silently skipped entirely. This was a pre-existing limitation of the
original patch package, not something this update changes; propagating
the fold into the optimized/grouped export path is a separate,
not-yet-addressed piece of future work.
