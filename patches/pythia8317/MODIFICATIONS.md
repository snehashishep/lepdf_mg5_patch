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
**Date:** August 2026 (files as of 2026-08-21); remnant corrections
October 2026 (2026-10-26 and 2026-10-27, see below).
**Total:** 6 files, 669 inserted lines (590 non-blank), 0 deleted lines, as
counted from `patches/diffs/pythia8317_lepdf.diff`. **No new files** —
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
| `include/Pythia8/BeamRemnants.h` | Declares the photon-grid reader, the two Monte Carlo sampling functions, and the on-shell step for massive remnants with its W decayer. |
| `src/BeamRemnants.cc` | The remnant construction itself: grid loading, companion-density sampling, the per-event initiator/remnant assignment for every resolved-constituent species, and putting massive remnants on shell. |

Notes that bear on using the patch, from the same appendix:

* `isResolvedLeptonBeam` is deliberately independent of PYTHIA's own
  PDG-code-derived beam-kind logic — a resolved-lepton beam is still an
  ordinary lepton beam as far as that logic is concerned — so the flag must
  be set explicitly, which `BeamSetup.cc` does from the run-time settings
  immediately after each `BeamParticle` is constructed.
* The new code in `BeamRemnants` is a nested grid reader,
  `LepdfPhotonGrid`, plus `sampleCompanionX()`, `sampleRadiationZ()` and
  `lepdfOnShell()`.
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

## Changes of October 2026

An audit of the remnant for every initiator species found three wrong
constructions, now fixed:

* A **neutrino** initiator was given the beam lepton as remnant (charge
  conserved, lepton number not). The beam lepton's own charged-current
  partner (ν_μ in a μ⁻ beam, ν̄_μ in a μ⁺ beam) now leaves a W with the
  beam's charge (ℓ → ν W); any other neutrino leaves the companion
  antineutrino plus the beam lepton (Z → νν̄).
* An **opposite-sign lepton of the beam flavour** (μ⁺ in a μ⁻ beam) was
  given a photon remnant, so charge was off by two and PYTHIA rejected
  every such event. It now gets the photon-splitting companion plus the
  beam lepton, like any other sea lepton.
* An **opposite-sign W** (W⁺ in a μ⁻ beam) left a massless, undecayed W
  companion. Its momentum share is now drawn from the same companion
  density, truncated so that the W stays forward once it is massive.

W remnants are massless and collinear when built, like every remnant. The
new `lepdfOnShell()` gives them a Breit–Wigner mass, restricted to
|m − m_W| < 15 Γ_W (MG5_aMC's default `bwcutoff`), by a longitudinal
reshuffle that keeps every pT = 0 and the total four-momentum exact:
first between the two remnant groups (as stock PYTHIA does for massive
lepton-beam remnants), else by a rigid boost of the rest of the event along
the beam axis (ŝ, all pT and all angles within the hard system unchanged).
If neither works, the event is dropped: a real W cannot be emitted. Then
`ResonanceDecays` decays the W. For ν_μ-initiated processes with a
valence-like lepton in the other beam this drops 0.3–0.6% of the events
and needs the boost in 2–3.5% of them; nothing is dropped when both
initiators carry a moderate momentum fraction. A dropped event stays
dropped (PYTHIA does not resample the W mass on its retries), so it is
lost with the probability that no W mass in the window fits. **The W
decay products are not showered**, because the shower has already run
when the remnants are built. They hadronize normally. In ν-initiated
events they are often visible: in 15–20% of them they put more than 20 GeV
of pT into |η| < 2.44. In the event record the decayed W has status −22
(HepMC 22), like a hard-process resonance, and its decay products have
status 63, like other outgoing remnants. A remnant W is told apart from a
hard-process W by its mother, which is the beam particle (entry 1 or 2).

The same step puts every massive remnant on shell, not only W's. A remnant
lepton is built with a near-massless collinear momentum but is stored with
its PDG mass. Until PYTHIA's final `E = √(m² + p²)` reset in
`BeamSetup::boostAndVertex()`, that mass did not match its four-momentum,
and the reset then added m²/2E of energy (visible for a muon below a few
GeV, about 4 in 10⁴ gluon-initiated events). Now m() = mCalc() holds as
soon as the remnants are built, and energy is conserved to ~10⁻¹¹ GeV.
Storing mCalc() as the mass instead would not work: it gives a lepton less
than its PDG mass, down to almost zero. Events whose remnants are all
massless (photons, neutrinos) are unchanged. In the others, momenta change by
O(m²/E), and no showered and hadronized event changes its particle content.

## MG5aMC_PY8_interface, patched in place by the installer

`MG5aMC_PY8_interface.cc` (v1.3) is **not** shipped in this directory and is
**not** part of PYTHIA, but the showering chain depends on it:
`install_lepdf_stack.sh` (`autofix_interface_source`) edits the downloaded
source before building it. It makes three changes:

* **`Main:numberOfEvents`.** MG5 writes `Main:numberOfEvents = -1` to mean
  "use every event in the LHE file", but PYTHIA 8.317 declares this setting
  with `min = 0` and rejects the value. The interface now removes the line
  from a copy of the `.cmd` file (`<cmd file>.autofix`), reads that copy, and
  counts the LHE events itself.
* **`PYTHIA8DATA`.** This environment variable overrides the compiled-in
  `xmldoc` path. A PYTHIA installed elsewhere could then supply settings
  without the `LEPDF:` entries, so the interface unsets it.
* **`pythia.init()`.** The return value is now checked: the interface stops
  with an error instead of continuing with a bad configuration.

The `LEPDF:` settings and the three required switches are not set here. They
come from the hook in `madevent_interface.py` (see above, and
`../mg5/MODIFICATIONS.md`).

## Status

This is a patch against one specific release, not a maintained fork
(guideline 1.1). It is not endorsed by the PYTHIA authors. Results obtained
with it must not be presented as results of the official PYTHIA release;
publications should state that PYTHIA 8.317 was used with this patch, and
cite PYTHIA as usual (see the "Citing" section of the top-level README).
Bugs found in PYTHIA itself, as opposed to in this patch, are reported to
the PYTHIA authors.
