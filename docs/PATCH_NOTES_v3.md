# LePDF-MG5 patch update (v3)

> **Note (current code):** the default of `lepdf_xsafe` was later changed from
> 0.9999 to **0.99**, the value the paper uses after its x_safe plateau scan.

Builds on `CHANGELOG_v2.md` (the x->1 valence-peak calibration fix and the
neutrino spin-state fix). This update makes one further change: the
near-x=1 cutoff `x_safe` used by the calibration in
`LEPDF_COMPUTE_RESCALE` -- previously a hardcoded Fortran `PARAMETER`
(`LEPDF_XSAFE = 0.999D0`) -- is now a genuine run_card.dat parameter,
`lepdf_xsafe`, with a default of **0.9999**.

This was requested specifically because `x_safe` is known to matter (v2's
own validation showed moving it from 0.99 to 0.999 closed most of the
residual gap in the Higgs CC channel), and no systematic stability scan
across values had yet been done -- exactly the kind of check
Ref.~arXiv:2412.14235 performs for their own analogous window width
`epsilon`. Exposing it as a run_card parameter allows that scan (or any
future retuning) to be done by editing a run card and relaunching, rather
than hand-editing Fortran and rebuilding each time.

## Files changed relative to v2 (5 additional files; the 2 files from v2
remain changed for the same reasons documented in `CHANGELOG_v2.md`, plus
one further edit to `lepdf_interface.f` described below)

### `Template/LO/Source/lepdf_interface.f` (further edit beyond v2)

`LEPDF_XSAFE` changed from a compile-time `PARAMETER` to a settable
module-level variable (`DOUBLE PRECISION, SAVE :: LEPDF_XSAFE = 0.9999D0`),
with a new public setter subroutine `LEPDF_SET_XSAFE(VAL)`.
`LEPDF_SET_XSAFE` must be called before `LEPDF_LOAD` for any beam:
`LEPDF_LOAD` triggers `LEPDF_COMPUTE_RESCALE`, which reads `LEPDF_XSAFE`
during calibration, so calling the setter afterward would leave that
beam's calibration permanently based on the default rather than the
run_card value.

### `madgraph/various/banner.py`

Registers the new run-card parameter:
```python
self.add_param("lepdf_xsafe", 0.9999, fortran_name="lepdf_xsafe_rc", hidden=True,
                comment="x-cutoff for the near-x=1 valence-peak calibration ...")
```
Note the `fortran_name` is `lepdf_xsafe_rc`, not `lepdf_xsafe`: the plain
name clashes with the module-level `LEPDF_XSAFE` symbol that `use
LEPDF_MOD` brings into scope in every file that uses the module (Fortran
is case-insensitive), which caused a genuine compile error
(`Error: Symbol 'lepdf_xsafe' ... conflicts with symbol from module
'lepdf_mod'`) during testing before this rename. The user-facing
parameter name in run_card.dat is unaffected by this and is still simply
`lepdf_xsafe` -- `fortran_name` only controls the internal Fortran
variable name used in the auto-generated `run_card.inc`, not the
run_card.dat key or its %(lepdf_xsafe)s template placeholder.

### `Template/LO/Cards/run_card.dat`

Adds the visible template line
`%(lepdf_xsafe)s = lepdf_xsafe ! x-cutoff for near-x=1 valence-peak calibration (0<x<1)`
alongside the six existing LePDF parameter lines, plus an explanatory
comment block above it (matching the style already used for the other
six parameters).

### `Template/LO/Source/setrun.f`

Declares the local variable `lepdf_xsafe_rc` (matching the `fortran_name`
above -- required because the auto-generated `run_card.inc` only contains
an assignment statement, e.g. `LEPDF_XSAFE_RC = 9.999D-01`, not a
declaration; the variable must already be declared in scope beforehand,
exactly as the six pre-existing LePDF run-card variables already are).
After `include 'run_card.inc'` populates it, and before either
`lepdf_resolve_and_load` call, a simple range check
(0 < lepdf_xsafe < 1, falling back to the 0.9999 default with a warning
otherwise) is applied, then `call lepdf_set_xsafe(lepdf_xsafe_rc)` pushes
the value into the module.

### `madgraph/iolibs/template_files/madevent_symmetry.f` and
`madevent_combine_events.f`

Both already declare (but do not use) the six pre-existing LePDF
run-card variables locally, purely because they independently `include
run_card.inc` and Fortran requires every file that does so to separately
declare the corresponding variables (documented in the original patch's
own notes as "declaration-only additions"). Both received the identical
one-line addition, `double precision lepdf_xsafe_rc`, for the same
reason: without it, `run_card.inc`'s auto-generated assignment statement
for `LEPDF_XSAFE_RC` fails to compile in these files with "Symbol ...
has no IMPLICIT type".

## Validation performed

Regenerated `mu- mu+ > vm vm~ h` (the CC channel of the earlier Table 1
validation) fresh against this patch:

- Left at the new default (`lepdf_xsafe=0.9999`): 475.2 fb (vs. paper's
  480.3 fb, ~1% low -- consistent with the earlier v2 result of 478.5 fb
  at `x_safe=0.999`, as expected for a nearby cutoff choice).
- Explicitly overridden to `lepdf_xsafe=0.99` via the run card only (no
  Fortran edit, no rebuild beyond the normal `launch` step): 483.6 fb --
  confirming the value is genuinely read from the run card and does
  change the physics, not silently defaulting regardless of what is set.

No systematic scan across several `x_safe` values (the kind of stability
check performed in Ref. arXiv:2412.14235 for their analogous width) has
been done yet with this version; that is exactly what this change is
intended to make practical, and is left as a next step.
