# Modifications to MadGraph5_aMC@NLO v3.5.16

**Base release:** MG5_aMC v3.5.16 (official tarball `MG5_aMC_v3.5.16.tar.gz`).
**Authors of the modifications:** Kirtiman Ghosh, Snehashis Parashar,
Debabrata Sahoo and Rameswar Sahu.
**Date:** July–August 2026; corrections October, November and December 2026
(see `CHANGELOG.md` at the repository root).

Twelve pre-existing MG5_aMC v3.5.16 source files were modified to implement
the polarized fold and the x_safe boundary prescription. Eighteen new files
are added by a full install: the grid-reading module `lepdf_interface.f`,
its sixteen grid/`.info` data files, and the catalogue
`lepdf_pdfsets.index`. Two of those eighteen are shipped here (the module
and the catalogue); the sixteen LePDF data files are GPL-v3 and are
downloaded from the LePDF release by the installer rather than
redistributed in this repository.

No new subroutine or function is defined in any of the twelve modified
files — all new callable code is confined to `lepdf_interface.f`.

The MadGraph5_aMC@NLO license does not require this record; it is here so
that anyone reading the patch, or reproducing a published result with it,
knows exactly what was changed. The upstream copyright header of every
modified file is retained unchanged.

The table below is **Table 15** of the accompanying paper, whose
implementation appendix documents each change in full. Line numbers are
positions in the *patched* file, one range per modified region, counting
code lines only (comment lines at the ends of a region are left out).

## Modified files (Table 15 of the paper)

| File | Modification | Location |
|---|---|---|
| `Template/LO/Source/run.inc` | New shared common block, `LEPDF_ACTIVE(2)`: the per-beam activation flag read everywhere the fold applies. | 112–113 |
| `Template/LO/Source/setrun.f` | Loads the grid(s) and validates x_safe; corrects a pre-existing bug that queried an external PDF for a LePDF-active beam; ignores `polbeam` on a LePDF-active beam, whose helicity content is in the grid; cross-checks `param_card.dat` against the grid's own SM parameters. | 9; 41–45; 119–135; 156–163; 169–170; 181–188 |
| `Template/LO/Source/setrun_gen.f` | Same bug fix as `setrun.f`, for the `gensym` executable's independent, manually parsed run card. | 21; 79–86 |
| `madgraph/iolibs/export_v4.py` | Skips the ordinary flat-flux PDF lines for a LePDF-active beam; links seventeen of the new files (the grid and `.info` files and the catalogue) into every generated subprocess directory; injects the polarized fold into the generated Fortran (the `IDEN_EFF` normalization is in the matrix-element templates below). | 1770–1775; 4292–4309; 4673–4682 |
| `madgraph/interface/madgraph_interface.py` | Forwards the user's `group_subprocesses` setting into `HelasMultiProcessClass`, previously ignored. | 8435 |
| `madgraph/various/banner.py` | Registers the seven new run-card parameters; auto-disables `use_syst` when LePDF is active. | 3983–3996; 4320–4326 |
| `madgraph/iolibs/template_files/matrix_madevent_v4.inc` | Gains access to the grid reader and the activation flag; new `IDEN_EFF` variable implements the corrected normalization. | 14–23; 52; 185–188 |
| `madgraph/iolibs/template_files/matrix_madevent_group_v4.inc` | Same as the ungrouped template above, plus removal of two common-block declarations made redundant (and, once redundant, Fortran-illegal) by that same change. | 14–23; 53; 237–240 |
| `madgraph/iolibs/template_files/madevent_makefile_source` | Adds the new Fortran module to the build, with an explicit compile-order dependency. | 17; 77 |
| `madgraph/iolibs/template_files/madevent_symmetry.f` | Declares the seven run-card parameters, required because this file independently includes `run_card.inc`. | 63–66 |
| `madgraph/iolibs/template_files/madevent_combine_events.f` | Same declaration-only addition as `madevent_symmetry.f`. | 25–28 |
| `Template/LO/Cards/run_card.dat` | Inserts the seven new parameters into the always-visible run-card template, immediately after `ebeam1`/`ebeam2`. | 44–50 |

The physics sits at two points in the generated matrix element. The first
is written into it by `export_v4.py`, the second is part of the two
matrix-element templates: each active beam's
contribution to a fixed-helicity term is reweighted by the corresponding
LePDF flux (divided by that beam's momentum fraction, since the reader
returns x·f(x,Q)), and the flat spin-averaging denominator is replaced by
`IDEN_EFF`, which divides further by MG5_aMC's own helicity count for each
LePDF-active beam (2 for any fermion, neutrinos included). For a neutrino the
grid has no right-handed density, so that term of the fold is zero and each
neutrino leg gives f_ν |M(ν_L)|². This relies on `setrun.f` ignoring
`polbeam` on LePDF beams: stock MG5_aMC sets `polbeam = -100` (`+100`) for a
ν (ν̄) initial state, which would otherwise double the populated helicity a
second time. Versions before 2026-11-23 kept that default and instead set the
neutrino's count to 1; the two give identical cross sections.

## New files shipped here (original work, MIT — see ../../LICENSE §1)

| File | Purpose |
|---|---|
| `Template/LO/Source/lepdf_interface.f` | A self-contained Fortran `MODULE` (`LEPDF_MOD`, 938 lines) that parses the public LePDF grid format directly, independently of LHAPDF, and answers a single query x·f_{i,h}(x,Q) without touching disk after the one-time load. A new reader was required because LHAPDF's interface has no helicity argument and the LePDF grid reuses one PDG code for both helicity states of a fermion. `setrun.f` calls `LEPDF_SET_XSAFE`, `LEPDF_RESOLVE_AND_LOAD` and `LEPDF_CHECK_SM_PARAMS`, and the generated matrix element calls `LEPDF_XF`; the rest are internal. Table 16 of the paper lists the main routines. |
| `Template/LO/SubProcesses/lepdf_pdfsets.index` | Plain-text catalogue of the eight LePDF v1.2 grids (downloaded by the installer), looked up by `LEPDF_CATALOG_LOOKUP` when a run card selects a set by `lepdf_id1/2` rather than by path. |

## One further file, patched in place by the installer

`madgraph/interface/madevent_interface.py` is **not** shipped in this
directory and is **not** one of the twelve files in Table 15, but it is
modified: `install_lepdf_stack.sh` (`apply_lepdf_pythia8_card_patch`) adds a
hook that injects the `LEPDF:` beam settings into the in-memory PY8 card on
each `do_pythia8()` call, built from the final run card, so the showering
step always matches the actual beam configuration. This is the mechanism by
which, as the paper's shower-setup paragraph states, "the interface sets
these options automatically whenever `lepdf1` or `lepdf2` is active in the
run card". It resolves the grid as `LEPDF_RESOLVE_AND_LOAD` does and passes an absolute
path, stopping if the grid cannot be found. It writes nothing to disk and does
nothing for a non-LePDF run. A second insertion, in `do_survey()`, stops a
LePDF run on grouped output (`grouped_matrix = True` in
`SubProcesses/proc_characteristics`).
The change is included in `../diffs/mg5_aMC_v3.5.16_lepdf.diff`, which
therefore covers thirteen modified files.

## Status

This is an independent, unofficial patch against one specific release. It is
not endorsed by or affiliated with the MadGraph5_aMC@NLO developers.
Publications should state that MG5_aMC v3.5.16 was used with this patch, and
cite MG5_aMC@NLO as usual (see the "Citing" section of the top-level README).
