# Changelog

Versions follow `MAJOR.MINOR.PATCH`, read in terms of what matters for
reproducing published numbers:

- **PATCH** (1.0.x): documentation, messages, installer fixes; cross sections
  and event samples are unchanged.
- **MINOR** (1.x.0): new features or options; default results unchanged.
- **MAJOR** (x.0.0): any change that moves a cross section or a
  distribution, e.g. a physics fix.

The version of a checkout is in `VERSION`; each release is a git tag `vX.Y.Z`.

## Unreleased

- Installer: Pythia 8.317 is downloaded from its new pythia.org location
  (`/releases/pythia83/`); the old `/download/pythia83/` path and the
  particle.thep.lu.se mirror no longer respond. The GitLab fallback is
  unchanged. The same URL is corrected in `LICENSE` and
  `patches/pythia8317/LICENSE`. No change to results.

## 1.0.0 (2026-12-08)

First public release, accompanying the paper (arXiv:2612.13130). Patches MG5_aMC v3.5.16 and
Pythia 8.317, for the LePDF v1.2 grids. This is the code used for the
paper's results.

### Pre-release history (private development)

- **2026-12-08** Installer keeps the shipped `lepdf_pdfsets.index` instead of
  writing its own copy. Corrected the `lepdf_xsafe` run-card help text
  ("chirality-calibrated"). License and documentation corrections. No change
  to results.
- **2026-11-26** Clearer message when a LePDF run is launched on grouped
  output.
- **2026-11-25** Endpoint weights: the truncated number integrals near x = 1
  are summed on points spaced logarithmically in 1-x, which removes the
  spurious collapse of the cross section for 1 - x_safe below about 1e-5.
  Results at the default x_safe = 0.99 are unchanged. An x exceeding 1 by a
  rounding error is accepted. The Pythia8 hook resolves the grid as the
  Fortran reader does and passes an absolute path (stops if the grid is
  missing). A LePDF run on grouped output now stops with an error.
  `lpp = +-3` selects the electron grids. Removed the unused Pythia setting
  `LEPDF:companionFlavour`.
- **2026-11-23** Neutrino helicity count: MG5_aMC's generic count is used and
  `polbeam` is ignored on LePDF beams. Default results unchanged; `polbeam`
  can no longer change a LePDF rate.
- **2026-11-07** Antiparticle helicity tags: charged-antilepton and antiquark
  grid columns were read with reversed helicity; fixed. The x -> 1 endpoint
  weights are now fixed by chirality conservation. Both change results; for
  example, `mu- mu+ > w+ w-` (example 02) goes from 9.615 to 8.011 fb.
- **2026-10-26 / 2026-10-27** Pythia beam remnants: neutrino and
  opposite-sign W remnants corrected; all massive remnants are put on shell,
  and W remnants are given a Breit-Wigner mass and decayed.
- **2026-10-01** Licensing (MIT / MG5_aMC license / GPL v2-or-later).
- **2026-09-19** First version: MG5_aMC and Pythia 8 patches, installer,
  examples.
