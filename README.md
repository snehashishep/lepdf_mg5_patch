# LePDF for MadGraph5_aMC@NLO and Pythia8

A patch that lets **MadGraph5_aMC@NLO v3.5.16** generate events at lepton
colliders with **resolved, helicity-polarized lepton beams**, using the
[LePDF](https://github.com/DavidMarzocca/LePDF) parton distributions of the
electron and muon (JHEP 09 (2023) 107, arXiv:2303.16964). It comes with a
companion patch to **Pythia 8.317** that builds beam remnants for a resolved
lepton, so the events can be showered and hadronized.

With the patch, every parton in the LePDF grids can start a hard process: the
valence lepton, the photon, the transverse and longitudinal W and Z, the
neutrinos, the sea leptons, and the QCD-evolved quarks and gluons. Each is
convolved with the helicity-resolved matrix element (the *polarized fold*). A
calibrated treatment of the $x \to 1$ valence peak (`lepdf_xsafe`) is included,
with per-helicity weights fixed by chirality conservation, and the Pythia8 remnants conserve
momentum, charge, flavour and colour event by event.

This repository contains the two patches, an installer that applies them and
builds the rest of the stack, and five worked examples that reproduce results
from the accompanying paper.

> **Paper:** K. Ghosh, S. Parashar, D. Sahoo and R. Sahu, *Helicity-resolved
> PDFs for Lepton Colliders in MadGraph5_aMC@NLO with Parton Shower
> Capabilities*,
> [arXiv:2612.13130](https://arxiv.org/abs/2612.13130). Appendices A–D of
> the paper document every modified file; this README covers installation
> and usage.

---

## Contents

```
install_lepdf_stack.sh        installer (MG5 patch only, or the full MG5 + Pythia8 stack)
patches/
  mg5/                        the 14 patched/new MG5_aMC v3.5.16 files, laid out as in the MG5 tree
  pythia8317/                 the 6 patched Pythia 8.317 files, laid out as in the Pythia tree
  diffs/                      the same changes as unified diffs against stock sources (for reading)
                              each of the two directories has its own LICENSE and MODIFICATIONS.md
VERSION                       release version of this checkout (see CHANGELOG.md)
CHANGELOG.md                  release notes and the versioning rule
CITATION.cff                  citation metadata (GitHub's "Cite this repository")
LICENSE                       which terms apply to which files (MIT, MG5_aMC, GPL v2-or-later)
licenses/                     verbatim upstream license texts and the MCnet Guidelines
docs/
  PATCH_NOTES_v2.md           development notes: x -> 1 calibration and neutrino spin-state fix
  PATCH_NOTES_v3.md           development notes: lepdf_xsafe as a run-card parameter
                              (historical: the shipped default is now 0.99, not 0.9999)
examples/
  01_zw_to_wh/                Z W+ -> W+ h            (massive vector-boson partons)
  02_mumu_to_ww/              mu- mu+ -> W+ W-        (the beam muons themselves)
  03_gg_to_jj/                g g -> j j              (the muon's gluon content)
  04_zh_scan/                 mu+ mu- -> Z h, LePDF vs EVA (table + both figure panels)
  05_qcd_dijet_study/         QCD dijets: Table 12 + showered m_jj and pT(j) spectra
```

---

## Requirements

| What | Needed for |
|---|---|
| MG5_aMC **v3.5.16** (unmodified), from <https://launchpad.net/mg5amcnlo> | everything |
| Python 3.7+ (the one MG5 runs with) and `gfortran` | everything (MG5's own requirements) |
| `curl` or `wget` | downloading the LePDF grids and the Pythia stack |
| `gcc g++ make cmake autoconf automake libtool rsync unzip`, zlib headers | the full stack only |
| Python with `numpy` and `matplotlib` | the analysis scripts in examples 04 and 05 |

On Debian/Ubuntu, the full-stack build tools are:

```bash
sudo apt-get install -y gcc g++ gfortran make cmake autoconf automake libtool rsync unzip curl zlib1g-dev
```

The patches were developed and validated against exactly MG5_aMC 3.5.16 and
Pythia 8.317. The installer warns you and asks before it patches any other
version.

---

## Installation

1. Get an unmodified MG5_aMC v3.5.16 and unpack it anywhere:

   ```bash
   tar xzf MG5_aMC_v3.5.16.tar.gz        # -> MG5_aMC_v3_5_16/
   ```

2. Clone this repository and run the installer from it:

   ```bash
   git clone https://github.com/snehashishep/lepdf_mg5_patch
   cd lepdf_mg5_patch
   ./install_lepdf_stack.sh
   ```

   The installer checks the build tools and asks which of two things to
   install:

   - **[1] MG5 patch only.** Copies the patched files into MG5, including
     the grid catalog `lepdf_pdfsets.index`, and downloads the public LePDF
     v1.2 grids from GitHub into `Template/LO/SubProcesses/`. No compiler
     needed. This is enough to generate LHE files with resolved lepton beams.
   - **[2] Full stack.** Everything in [1], plus a from-source build of
     HepMC2, HepMC3, **Pythia 8.317 with the LePDF beam-remnant patch** and
     the MG5aMC_PY8_interface, all under `MG5_aMC_v3_5_16/HEPTools/`. MG5 is
     configured to use them, so `launch ... shower=Pythia8` produces a
     showered HepMC file with no manual steps.

   It then lists every package the chosen option needs and where it comes
   from, asks whether to download the public ones itself (`auto`) or let you
   fetch them by hand (`self`), and finally asks for the path to your MG5_aMC
   install.

   To run it without prompts:

   ```bash
   ./install_lepdf_stack.sh --option 2 \
       --mg5dir /path/to/MG5_aMC_v3_5_16 --fetch auto --jobs 8
   ```

   Other flags: `--workdir DIR` (where downloads and the build area go;
   defaults to this repository, and both are git-ignored), `--force` (rebuild
   stages that already exist). `./install_lepdf_stack.sh --help` lists
   everything.

Both options also install a small hook in
`madgraph/interface/madevent_interface.py`. When a run card has `lepdf1` or
`lepdf2` set, the hook adds these settings to the Pythia8 command file:

```
LEPDF:resolvedBeamA = on           (and/or B)
LEPDF:photonGridA   = <grid file>  (and/or B)
PartonLevel:ISR = off
PartonLevel:MPI = off
Check:beams     = off
```

The grid is found the same way the Fortran reader finds it (`lepdf_fileN`,
then `lepdf_idN`, then the sign of `lppN`) and is passed to Pythia8 as an
absolute path. If it cannot be found, the shower step stops with an error
rather than letting Pythia8 fall back to the Weizsäcker–Williams photon. Look
for `Detected a resolved-lepton-beam run_card` in the shower log to confirm it
ran. It does nothing for ordinary runs.

The same file also gets a check that stops a LePDF run on grouped output (see
below).

**Applying the patches by hand.** The files under `patches/mg5/` and
`patches/pythia8317/` go straight into the corresponding source trees. The
diffs in `patches/diffs/` also apply with `patch -p1` from the top of a stock
MG5_aMC 3.5.16 or Pythia 8.317 tree. You still need the LePDF grids: copy
`LePDF/LePDF_*_0000.dat` and `LePDF/LePDF_*.info` from LePDF release v1.2 into
`MG5_aMC_v3_5_16/Template/LO/SubProcesses/`.

---

## Usage

### Generating a process

Use MG5 as usual, with two differences: **output with
`--hel_recycling=False`**, and set the LePDF parameters in the run card.

```text
cd /path/to/MG5_aMC_v3_5_16
./bin/mg5_aMC
MG5_aMC> import model sm
MG5_aMC> set group_subprocesses False
MG5_aMC> generate a w+ > w+ h
MG5_aMC> output my_proc --hel_recycling=False
MG5_aMC> launch my_proc
   ...  edit Cards/run_card.dat (see below), or use "set" commands  ...
```

Initial-state particles are the LePDF partons: `mu- mu+`, `a`, `z`, `w+`/`w-`,
`vm`/`vm~`, `e+ e- ta+ ta-`, quarks and `g`. **Beam 1 supplies the first
initial-state particle and beam 2 the second.** If you want both orderings of
an asymmetric initial state, generate them explicitly, e.g.
`generate a w+ > w+ h` and `add process w+ a > w+ h`. When one ordering is far
smaller than the other, it is safer to generate the two as separate processes
and add the cross sections (example 04 does this).

`set group_subprocesses False` is required. With grouped output the fold can
use the PDG codes or beam of the wrong process, so a LePDF launch on grouped
output stops with an error.

Examples 01–03 are plain MG5 scripts, so you can run one non-interactively
from the MG5 directory:

```bash
./bin/mg5_aMC /path/to/lepdf_mg5_patch/examples/01_zw_to_wh/run_zw_wh.txt
```

### Run-card parameters

A minimal muon-collider block, 10 TeV, $\mu^-$ on beam 1 and $\mu^+$ on beam
2:

```text
set lpp1 4                  # +-3 = e-/e+, +-4 = mu-/mu+  (sign = beam charge)
set lpp2 -4
set ebeam1 5000.0
set ebeam2 5000.0
set lepdf1 True             # use the LePDF flux on beam 1
set lepdf2 True             # ... and on beam 2
set lepdf_id1 1             # catalog: 1 = mu- grid
set lepdf_id2 2             #          2 = mu+ grid
set pdlabel none            # required for a LePDF beam
set lepdf_xsafe 0.99        # x -> 1 calibration cutoff (value used in the paper)
```

**The seven new parameters:**

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `lepdf1`, `lepdf2` | bool | `False` | Take this beam's flux from a helicity-resolved LePDF grid (the polarized fold). `False` leaves the beam exactly as in stock MG5. |
| `lepdf_id1`, `lepdf_id2` | int | `0` | Grid catalog number (table below). `0` means "not set". Ignored if `lepdf_fileN` is set. |
| `lepdf_file1`, `lepdf_file2` | string | blank | Explicit grid file. Overrides `lepdf_idN`. Use this for a grid that isn't in the catalog. |
| `lepdf_xsafe` | real | `0.99` | Below this $x$ the grid interpolation is used as is. At or above it, the grid is replaced by a flat piece. Its weight for each helicity follows from chirality conservation: the net right-chiral lepton number and the net left-chiral doublet number (lepton plus its neutrino) are each 1/2, and the flat piece holds what the grid below `lepdf_xsafe` leaves of each. Must be in (0, 1). Results do not depend on it for $10^{-2} \gtrsim 1-x_\mathrm{safe} \gtrsim 4.4\times10^{-7}$ (the last grid node below $x=1$), but event generation gets 10–30 times slower towards the upper end, so leave it at 0.99 unless you are checking this. Earlier versions used the number and L/R-ratio conditions of Phys. Rev. D 112 (2025) 055038 instead. |

If a beam has neither `lepdf_idN` nor `lepdf_fileN`, its 6FS grid is inferred
from `lppN`: $+4 \to \mu^-$, $-4 \to \mu^+$, $+3 \to e^-$, $-3 \to e^+$.

`polbeam1`/`polbeam2` are ignored on a LePDF beam (a message is printed). The
grids describe an unpolarized beam, and the helicity content of every parton,
neutrinos included, already comes from the grid. This also covers the
`polbeam = -100`/`+100` that MG5_aMC writes by default when a process has a
neutrino/antineutrino initial state, so neutrino-initiated rates don't depend
on it.

**Grid catalog** (`Template/LO/SubProcesses/lepdf_pdfsets.index`):

| id | grid | beam | scheme |
|---|---|---|---|
| 1 | `LePDF_mu_6FS_0000.dat` | $\mu^-$ | 6FS (default muon) |
| 2 | `LePDF_mub_6FS_0000.dat` | $\mu^+$ | 6FS (default antimuon) |
| 3 | `LePDF_mu_5FS_0000.dat` | $\mu^-$ | 5FS |
| 4 | `LePDF_mub_5FS_0000.dat` | $\mu^+$ | 5FS |
| 5 | `LePDF_e_6FS_0000.dat` | $e^-$ | 6FS (default electron) |
| 6 | `LePDF_eb_6FS_0000.dat` | $e^+$ | 6FS (default positron) |
| 7 | `LePDF_e_5FS_0000.dat` | $e^-$ | 5FS |
| 8 | `LePDF_eb_5FS_0000.dat` | $e^+$ | 5FS |

Use the 6FS grids unless you are matching a 5-flavour calculation.

**Existing MG5 parameters that must change:**

| Parameter | Value for a LePDF beam |
|---|---|
| `lpp1`, `lpp2` | $\pm 3$ ($e^-/e^+$) or $\pm 4$ ($\mu^-/\mu^+$), sign matching each beam's charge |
| `pdlabel` (`pdlabel1`, `pdlabel2`) | `none` |

Set `pdlabel none` explicitly. Otherwise MG5 switches lepton beams to
`pdlabel = eva`, which can't handle quark or gluon initial states. For a LePDF
beam, $\alpha_s$ is taken from the param card rather than from a PDF set.
`use_syst` is forced to `False` automatically whenever LePDF is active,
because MG5's systematics module can't handle helicity-resolved fluxes.

Scale choices behave as usual. The examples use `dynamical_scale_choice 4`
($\mu_F = \mu_R = \mathtt{scalefact} \times \sqrt{\hat{s}}$) with
`fixed_fac_scale False`.

### Showering

If you installed the full stack, add `shower=Pythia8` to the launch, or run
`echo "pythia8 run_01" | ./bin/madevent` in a process directory that already
has LHE events. The hook adds the `LEPDF:` settings on its own. If you shower
LePDF LHE files with your own Pythia 8.317 build, apply `patches/pythia8317/`
to it and set the `LEPDF:` options shown above yourself.

### Limitations

- **$Z/\gamma$ and $h/Z_L$ interference PDFs are not implemented.** If a
  process would need one, the run stops with an explicit error rather than
  silently returning zero. In $W^+h$ at 10 TeV, the missing $Z/\gamma$ piece
  is about −2.6% (Marzocca and Stanzione, arXiv:2408.13191).
- **Leading order, MadEvent (LO) only.** The patch touches only the LO
  templates. NLO (`[QCD]`) processes are not supported.
- **Vector-boson PDFs switch on at $\mu_F \approx 80$ GeV.** The W/Z columns
  of the grid are zero at the Q = 72.8 GeV node and nonzero from 80.4 GeV.
  With $\mu_F = \sqrt{\hat{s}}/2$, W/Z-initiated processes therefore start at
  $\sqrt{\hat{s}} \approx 145$ GeV, independent of kinematics. Keep this in
  mind for low-mass W/Z-initiated final states.
- **$W\gamma/Z\gamma \to jj$ need a generation-level mass cut.** At
  $\sqrt{\hat{s}} \to m_V$ these processes have a soft-photon endpoint
  singularity, so use e.g. `mmjj = 100` or MadEvent produces NaNs.
- **The Pythia8 remnant is a minimal exclusive model.** It is not a full
  backward evolution through the LePDF history. Observables sensitive to
  forward spectator multiplicity or kinematics depend on the remnant model.
  See the paper's section on the resolved-lepton beam remnant.
- **Neutrino-initiated events carry a decayed W remnant.** The W is put on
  shell and decayed but not showered, and its decay products often reach
  the central detector. When there is no room for an on-shell W
  (0.3–0.6% of ν_μ-initiated events with a valence-like lepton on the
  other side) the event is dropped, so normalise showered samples to the
  accepted events. See `patches/pythia8317/MODIFICATIONS.md`.

---

## Examples

All examples use a 10 TeV $\mu^+\mu^-$ collider ($\mu^-$ = beam 1, $\mu^+$ =
beam 2), the 6FS grids and `lepdf_xsafe = 0.99`. The "expected" numbers below
come from running the files in this repository on the patched install; the
draft values are shown for comparison. Monte Carlo errors are for the default
event counts. Timings were measured on a 22-core machine.

### 01 — `Z W+ > W+ h`: massive vector-boson partons

```bash
cd /path/to/MG5_aMC_v3_5_16
./bin/mg5_aMC /path/to/lepdf_mg5_patch/examples/01_zw_to_wh/run_zw_wh.txt
```

The Z comes from the $\mu^-$ beam and the $W^+$ from the $\mu^+$ beam. The
cuts match the paper's $W^+h$ comparison: $m_{Wh} = \sqrt{\hat{s}} > 500$ GeV
(`dsqrt_shat`) and $\lvert\eta(W)\rvert, \lvert\eta(h)\rvert < 2$, with
$\mu_F = \sqrt{\hat{s}}$. The script writes `work/zw_wh/` and 10,000 events to
`work/zw_wh/Events/run_01/unweighted_events.lhe.gz`.

**Expected:** `Cross-section : 0.003483 +- 1.3e-05 pb`, i.e. **3.48 fb**. This
is one beam ordering of the paper's $ZW^+$ row (3.68 fb), which also includes
the reversed ordering `w+ z > w+ h` (0.197 fb). About 2 minutes.

### 02 — `mu- mu+ > W+ W-`: the beam muons as partons

```bash
./bin/mg5_aMC /path/to/lepdf_mg5_patch/examples/02_mumu_to_ww/run_mumu_ww.txt
```

This is direct annihilation of the valence muons. Its flux is dominated by the
$x \to 1$ peak, so it directly tests the `lepdf_xsafe` calibration. The cuts
match the paper's boson-pair section: $m_{WW} > 300$ GeV,
$\lvert\eta(W)\rvert < 2$, $\mu_F = \sqrt{\hat{s}}$. The output goes to
`work/mumu_ww/`.

**Expected:** `Cross-section : 0.008011 +- 3.3e-05 pb`, i.e. **8.01 fb**. For
comparison, the point-like fixed-order value at $\sqrt{\hat{s}} = 10$ TeV is
8.78 fb. The folded rate lies below it because $W$ emission turns part of the
left-handed muon into $\nu_\mu$, so less $\mu_L$ is left to annihilate (an
electroweak Sudakov suppression of this exclusive channel). The paper gives
8.00 fb. About 2 minutes.

### 03 — `g g > j j`: the gluon content of the muon

```bash
./bin/mg5_aMC /path/to/lepdf_mg5_patch/examples/03_gg_to_jj/run_gg_jj.txt
```

These are QCD dijets from gluons in the muon, which arise from
$\mu \to \mu\gamma \to q\bar{q}$ followed by QCD evolution. The cuts are those
of Table 12: $p_T(j) > 20$ GeV, $\lvert\eta(j)\rvert < 2.44$, no $\Delta R$
cut, $\mu_F = \sqrt{\hat{s}}/2$. The output goes to `work/gg_jj/`. With the
full stack, uncomment `#shower=Pythia8` in the script to also get
`Events/run_01/tag_1_pythia8_events.hepmc.gz`.

**Expected:** `Cross-section : 0.8564 +- 0.0026 pb`, i.e. **856 fb**. This
matches $gg \to gg$ + $gg \to q\bar{q}$ in Table 12 (827 + 30 = 857 fb). About
2 minutes.

### 04 — `mg5_zh_lepdf_scan.py`: $\mu^+\mu^- \to Zh$, LePDF vs EVA

This reproduces the paper's Zh table and both panels of its Zh figure:
$d\sigma/dm_{Zh}$ with the EVA/LePDF ratio, for $W^+W^-$ fusion and for the
total. The script runs four calculations, each as separate MG5 processes:

| calculation | processes | flux |
|---|---|---|
| `wwfusion` | `w- w+ > z h`, `w+ w- > z h` | LePDF (both beam orderings) |
| `mumu` | `mu- mu+ > z h`, `mu+ mu- > z h` | LePDF |
| `eva_wwfusion` | `w- w+ > z h` | MG5's EVA (`pdlabel eva`). In EVA a $\mu^-$ beam only emits $W^-$, so the swapped ordering is zero. |
| `nopdf_mumu` | `mu- mu+ > z h` | none: point-like beams at the full 10 TeV (`lpp 0`) |

"Total" is $W^+W^-$ fusion + $\mu\mu$ on each side: LePDF `wwfusion + mumu`,
and EVA `eva_wwfusion` + the no-PDF $\mu^-\mu^+$ cross section. The no-PDF
value sits at $\sqrt{\hat{s}} = 10$ TeV exactly, so it fills the last $m_{Zh}$
bin, as in the paper. The $e^+e^-/\tau^+\tau^-$ and $q\bar{q}$ rows of the
paper's table ($\sim 10^{-4}$ fb) are not generated.

For the LePDF and EVA calculations, $\sqrt{\hat{s}}$ is generated in six
slices (300, 1000, 1800, 3000, 5000, 7500, 10000 GeV) so the high-mass tail is
populated, and the slices are stitched on a 100 GeV grid. Every run is done at
scalefact 0.5, 1 and 2. The cuts are the paper's:
$\lvert y_Z\rvert, \lvert y_h\rvert < 2$ and $m_{Zh} > 300$ GeV.

```bash
cd examples/04_zh_scan
python3 mg5_zh_lepdf_scan.py all --mg5-dir /path/to/MG5_aMC_v3_5_16
# quicker: central scale only, fewer events
python3 mg5_zh_lepdf_scan.py all --mg5-dir /path/to/MG5_aMC_v3_5_16 \
        --scale-factors 1.0 --nevents 2000
# re-analyse existing runs without regenerating
python3 mg5_zh_lepdf_scan.py analyze
```

The stages (`compile`, `launch`, `analyze`) can be run separately, and each
skips work that is already done. `--calc eva_wwfusion` restricts compile and
launch to one calculation. Use the Python that has numpy and matplotlib; MG5
itself is run with its own interpreter. The default is 93 MadEvent runs of
10,000 events each (5 sliced processes × 6 slices × 3 scales, plus 3 no-PDF
runs), about 30 minutes on 22 cores.

**Output** (in `zh_scan/results/`):

- `cross_section_table.txt`: $\sigma$ for every process and each side's total,
  with the scale band, next to the paper's values
- `zh_wwfusion_ratio.png`: $d\sigma/dm_{Zh}$ for $W^+W^-$ fusion, LePDF vs
  EVA, with EVA/LePDF below (the first panel of the paper's figure)
- `zh_total_ratio.png`: the same for the total, LePDF vs EVA + $\mu^-\mu^+$
  (no PDF) (the second panel)
- `sigma_by_process.csv` and `dsigma_dmzh.csv`: the numbers behind them

In both figures the bands in the upper panel are the scale-factor envelopes.
The ratio band is the full range of $\mathrm{EVA}(sf)/\mathrm{LePDF}(sf')$
over all pairs of scale factors.

**Expected table:**

```
    process (beam 1, beam 2)                  sigma [fb]          draft [fb]
----------------------------------------------------------------------------
LePDF
  W+ W- fusion
    w- w+ > z h                            21.9 +10 -9.7
    w+ w- > z h                     0.0549 +0.075 -0.038
    both orderings                        21.96 +10 -9.7     21.8 +10.1 -9.6
  mu+ mu- (direct)
    mu- mu+ > z h               0.1388 +0.00063 -0.00047
    mu+ mu- > z h             2.088e-05 +8.9e-06 -6.4e-06
    both orderings              0.1388 +0.00062 -0.00046 0.140 +0.000 -0.001
  total                                   22.09 +10 -9.7    21.95 +10.1 -9.6
----------------------------------------------------------------------------
EVA
  W+ W- fusion
    w- w+ > z h                            28.23 +10 -10    28.1 +10.5 -10.1
  mu- mu+ (no PDF)
    mu- mu+ > z h                       0.1227 +0 -3e-05               0.123
  total                                    28.35 +10 -10    28.2 +10.5 -10.1
----------------------------------------------------------------------------
EVA / LePDF, W+W- fusion: 1.286   (draft 1.29)
```

The fusion entries agree with the paper to within about 1%, and EVA/LePDF for
$W^+W^-$ fusion is 1.286 (paper: 1.29). The direct $\mu^+\mu^-$ row
(0.139 fb) agrees with the paper (0.140 fb).

### 05 — `qcd_dijet_study/`: Table 12 and showered dijets (full stack)

This reproduces the 10 TeV column of the paper's QCD dijet table (Table 12),
then showers the same events with the patched Pythia8 and plots the jet
spectra.

```bash
cd examples/05_qcd_dijet_study
MG5_DIR=/path/to/MG5_aMC_v3_5_16 PYTHON=/path/to/python-with-matplotlib ./run.sh
```

The script runs two stages, which you can also run separately with
`./run.sh xsec` and `./run.sh shower`:

1. **`xsec`** generates the eight LO $2 \to 2$ QCD channels (`q q > q q`,
   `q qbar > q qbar`, `qbar qbar > qbar qbar`, `q qbar > g g`, `g q > g q`,
   `g qbar > g qbar`, `g g > q qbar`, `g g > g g`, with q = u d s c b). The
   mixed q/g initial states and $q\bar{q} \to q\bar{q}$ are generated in both
   beam orderings. $q\bar{q} \to gg$ uses one ordering (q from the $\mu^-$
   beam), as in the paper's table. The cuts are $p_T(j) > 20$ GeV and
   $\lvert\eta(j)\rvert < 2.44$, with $\mu_F = \sqrt{\hat{s}}/2$ (settings in
   `run_settings.txt`). The script prints the table next to the paper's values
   and saves it as `output/table12_10TeV.txt`.
2. **`shower`** showers every sample with Pythia8. It checks that the LePDF
   hook ran and that the LHE and HepMC event counts match. It then clusters
   anti-$k_t$ $R = 0.4$ jets from stable visible particles (`analyze.cc`, with
   Pythia's fjcore), keeps the two leading jets with $p_T > 20$ GeV and
   $\lvert\eta\rvert < 2.44$, and writes plots to `output/plots/`:
   - `mjj.png`: $d\sigma/dm_{jj}$ for 0–1000 GeV
   - `ptj1.png`: leading-jet $d\sigma/dp_T$ for 0–500 GeV
   - `ptj2.png`: subleading-jet $d\sigma/dp_T$ for 0–500 GeV

   Each figure has two panels on a shared log y axis, with 10 GeV bins: parton
   level on the left (the two outgoing partons of the $2 \to 2$ process) and
   the showered, jet-clustered result on the right. Both panels show four
   channel groups and their total. Every event is weighted
   $\sigma/N_\mathrm{generated}$, so the showered panel includes the loss from
   the jet selection.

Environment options: `NEVENTS` (default 10000 per channel), `OUT_DIR` (default
`./output`), `CHANNELS` (a subset, e.g. `"gg_gg gq_gq"`), and `EBEAM` (default
5000; the table's reference values are for 10 TeV only). Finished stages are
skipped when you rerun.

**Expected table:**

```
QCD dijets from the muon's hadronic content, mu+ mu- at 10 TeV
LePDF 6FS, mu_F = mu_R = sqrt(shat)/2, pT(j) > 20 GeV, |eta(j)| < 2.44

process                        this run [fb]  draft [fb]   ratio
----------------------------------------------------------------
q q       -> q q               73.68 +- 0.26        74.0   0.996
q qbar    -> q qbar            156.8 +- 0.49       158.0   0.993
qbar qbar -> qbar qbar         73.74 +- 0.23        74.0   0.997
q qbar    -> g g             2.484 +- 0.0078         2.5   0.993
g q       -> g q                532.1 +- 1.9       530.0   1.004
g qbar    -> g qbar             532.4 +- 2.1       530.0   1.005
g g       -> q qbar           29.94 +- 0.078        30.0   0.998
g g       -> g g                827.2 +- 2.6       827.0   1.000
----------------------------------------------------------------
Total                          2228.4 +- 3.9      2225.5   1.001
```

All eight channels agree with the paper to within 1%.

With the default 10,000 events per channel, the parton-level stage takes about
20 minutes and the shower stage a few minutes on 22 cores. After the jet
selection, 45–77% of events are kept, depending on the channel. The showered
$m_{jj}$ peaks just above $2 p_{T,\mathrm{min}} \approx 40$ GeV, with a small
tail below it from out-of-cone radiation. Above ~500 GeV the spectra are
limited by statistics; raise `NEVENTS` to populate the tail.

---

## Validation summary

| Quantity | This repository | Paper |
|---|---|---|
| $ZW^+ \to W^+h$, one beam ordering (ex. 01) | 3.48 fb | 3.68 fb, of which the reversed ordering is 0.20 fb |
| $\mu^-\mu^+ \to W^+W^-$ (ex. 02) | 8.01 fb | 8.00 fb |
| $gg \to jj$ (ex. 03) | 856 fb | 857 fb |
| Table 12 total, 10 TeV (ex. 05) | 2228 fb | 2225.5 fb |
| Zh, LePDF $W^+W^-$ fusion / $\mu\mu$ (ex. 04) | 21.96 / 0.139 fb | 21.8 / 0.140 fb |
| Zh, EVA $W^+W^-$ fusion / no-PDF $\mu^-\mu^+$ (ex. 04) | 28.23 / 0.1227 fb | 28.1 / 0.123 fb |

---

## License

This repository is not a single work under a single license. Three sets of
terms apply, and [`LICENSE`](LICENSE) states which files fall under each:

| Files | Terms |
|---|---|
| The installer, the examples, the docs, and the two new files `lepdf_interface.f` and `lepdf_pdfsets.index` | MIT |
| `patches/mg5/**` (modified MG5_aMC v3.5.16 files) | the MadGraph5_aMC@NLO license (University of Illinois/NCSA-adapted) |
| `patches/pythia8317/**` (modified Pythia 8.317 sources) | GNU GPL v2 or later |

Verbatim upstream license texts are in [`licenses/`](licenses/), together
with the MCnet Guidelines that Pythia is distributed with.

**This repository distributes a modified Pythia 8.317.** The six files in
`patches/pythia8317/` change Pythia's beam-particle and beam-remnant
handling so that a lepton beam resolved by an external helicity-dependent
lepton PDF gets a physically complete remnant — stock Pythia cannot build
one, which is why the change exists. Each of the six files carries a notice
below the upstream Pythia header naming the modifying authors, the date and
the reason (GPL v2 §2(a)), every change site is marked with a `LEPDF PATCH`
comment, and
[`patches/pythia8317/MODIFICATIONS.md`](patches/pythia8317/MODIFICATIONS.md)
lists them per file. The changes are additions only, inert unless a beam is
explicitly declared resolved, so an ordinary Pythia run is unaffected.
Because these files are modified Pythia, Pythia's linking exception does not
apply to them and they carry plain GPL v2-or-later; the complete
corresponding source is the official Pythia 8.317 release with these files
substituted in, which is what the installer does. Results obtained with the
patch should be reported as Pythia 8.317 *with this patch*, not as results of
the official release.

Both patches are independent and unofficial. Neither is endorsed by or
affiliated with the MadGraph5_aMC@NLO or Pythia developers.

The LePDF grids themselves are GPL v3 and are **not** redistributed here;
the installer downloads them from the
[LePDF repository](https://github.com/DavidMarzocca/LePDF) (tag v1.2).

---

## Citing

If you use this patch, please cite the paper above (K. Ghosh, S. Parashar,
D. Sahoo, R. Sahu, arXiv:2612.13130), the LePDF paper (F.
Garosi, D. Marzocca, S. Trifinopoulos, JHEP 09 (2023) 107, arXiv:2303.16964),
MG5_aMC@NLO (J. Alwall et al., JHEP 07 (2014) 079), and Pythia 8.3 (C.
Bierlich et al., SciPost Phys. Codebases 8 (2022)).

For reproducibility, state the versions used: this patch (the release tag,
see `VERSION`), MG5_aMC v3.5.16, Pythia 8.317 and the LePDF v1.2 grids.
Results obtained with the Pythia patch are results of Pythia 8.317 *with
this patch*, not of the official Pythia release.
