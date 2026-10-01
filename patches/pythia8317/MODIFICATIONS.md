# Modifications to PYTHIA 8.317

Each of the six files carries, directly below the upstream PYTHIA header, a
notice stating that it was modified, by whom, when and why — as GPL v2
section 2(a) requires ("prominent notices stating that you changed the files
and the date of any change") and as MCnet guideline 1.3 asks for. Each
individual change site additionally carries a `// LEPDF PATCH` comment
stating its reason. This file is the per-file summary; it reproduces
**Table 17** of the accompanying paper, whose Appendix on the Pythia patch
documents the implementation in full.

**Base release:** PYTHIA 8.317 (official tarball `pythia8317.tgz`).
**Authors of the modifications:** Kirtiman Ghosh, Snehashis Parashar,
Debabrata Sahoo and Rameswar Sahu.
**Date:** August 2026 (files as of 2026-08-21).
**Total:** 6 files, 527 inserted lines, 0 deleted lines. **No new files** —
unlike the MG5_aMC side, the entire implementation lives inside the existing
`BeamRemnants`/`BeamParticle` class pair.

No upstream line is removed or rewritten: every change is an addition,
inert unless a beam is explicitly declared a resolved lepton beam (see the
settings below, all default `off`/empty). An ordinary PYTHIA run follows
exactly the stock code path.

## Why the change exists

With LePDF, the hard process is initiated by a parton taken from a lepton —
a photon, a W or Z, a neutrino, a sea lepton, or a QCD-evolved quark or
gluon. Stock PYTHIA treats a lepton beam as either unresolved or as carrying
its ordinary QED lepton PDF, and in neither case can it build a beam remnant
for such an initiator, so the event cannot be showered or hadronized with
momentum, charge, flavour and colour conserved. These additions give such a
beam a physically complete remnant.

## Files (Table 17 of the paper)

| File | Role |
|---|---|
| `share/Pythia8/xmldoc/BeamRemnants.xml` | Registers the five new run-time settings, activating the construction for each beam. |
| `include/Pythia8/BeamParticle.h` | New `isResolvedLeptonBeam` flag and its accessors. |
| `src/BeamParticle.cc` | Suppresses the ordinary lepton valence-content bookkeeping for a resolved-lepton beam. |
| `src/BeamSetup.cc` | Wires the new flags into each `BeamParticle` at initialization. |
| `include/Pythia8/BeamRemnants.h` | Declares the photon-grid reader and the two Monte Carlo sampling functions. |
| `src/BeamRemnants.cc` | The remnant construction itself: grid loading, companion-density sampling, and the per-event initiator/remnant assignment for every resolved-constituent species. |

Notes that bear on using the patch, from the same appendix:

* `isResolvedLeptonBeam` is deliberately independent of PYTHIA's own
  PDG-code-derived beam-kind logic — a resolved-lepton beam is still an
  ordinary lepton beam as far as that logic is concerned — so the flag must
  be set explicitly, which `BeamSetup.cc` does from the run-time settings
  immediately after each `BeamParticle` is constructed.
* The new code in `BeamRemnants` is a nested grid reader,
  `LepdfPhotonGrid`, plus `sampleCompanionX()` and `sampleRadiationZ()`.
  PYTHIA and MG5_aMC share no memory or process state, so the photon-PDF
  lookup is implemented independently here, parsing the same public grid
  format and interpolating it bilinearly in (ln x, ln Q). It returns
  x·f_γ(x,Q), so the companion density divides by x at the point of use.
  Without a usable grid path, the companion density falls back to the
  ordinary Weizsäcker–Williams formula, with one warning at initialization.
* Activating the construction also requires `PartonLevel:MPI = off`,
  `PartonLevel:ISR = off` and `Check:beams = off`, since a resolved-lepton
  beam is not one PYTHIA's own beam-consistency bookkeeping can validate.
  **The patched PYTHIA does not enforce any of the three itself.** For a run
  driven through MG5_aMC they are set for you: the installer's hook in
  `madevent_interface.py` adds all three, plus `LEPDF:resolvedBeamA/B` and
  `LEPDF:photonGridA/B`, to the Pythia8 command file whenever the run card
  has `lepdf1`/`lepdf2` active. Driving the patched PYTHIA directly means
  setting all of them by hand.
* Of the five registered settings, four are read: `LEPDF:resolvedBeamA/B`
  (activate the construction per beam) and `LEPDF:photonGridA/B` (the grid
  file each beam's photon-PDF reader consumes). The fifth,
  `LEPDF:companionFlavour`, is documented as forcing a fixed companion-quark
  flavour for debugging but is not read anywhere in the patched code: the
  flavour sampling always uses its default, physically correct N_c·e_q²
  weighting.

## Status

This is a patch against one specific release, not a maintained fork
(guideline 1.1). It is not endorsed by the PYTHIA authors. Results obtained
with it must not be presented as results of the official PYTHIA release;
publications should state that PYTHIA 8.317 was used with this patch, and
cite PYTHIA as usual (see the "Citing" section of the top-level README).
Bugs found in PYTHIA itself, as opposed to in this patch, are reported to
the PYTHIA authors.
