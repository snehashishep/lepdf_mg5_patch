#!/usr/bin/env python3
"""
mg5_zh_lepdf_scan.py
-----------------------------------------------------------------------
mu+ mu- -> Z h at a 10 TeV muon collider: LePDF vs EVA, reproducing the
draft's Zh table and both panels of its Zh figure (d sigma / d m_Zh with
the EVA/LePDF ratio, for W+W- fusion and for the total).

Four calculations, each a set of MG5 processes:

  wwfusion      LePDF   w- w+ > z h, w+ w- > z h   (both beam orderings)
  mumu          LePDF   mu- mu+ > z h, mu+ mu- > z h
  eva_wwfusion  EVA     w- w+ > z h                (pdlabel=eva; in EVA a mu-
                                                    beam only emits W-, so the
                                                    swapped ordering is zero)
  nopdf_mumu    no PDF  mu- mu+ > z h              (point-like beams at the
                                                    full 10 TeV, lpp=0)

"Total" is W+W- fusion + mu mu on each side: LePDF wwfusion + mumu, and
EVA wwfusion + the no-PDF mu- mu+ cross section (which sits at
sqrt(shat) = 10 TeV exactly, so it fills the last m_Zh bin). The
e+e-/tau+tau- and q qbar rows of the table (~1e-4 fb) are left out.

-----------------------------------------------------------------------
PHYSICS SETUP (as in the draft)
-----------------------------------------------------------------------
Collider   : mu- (beam 1) on mu+ (beam 2), 10 TeV. LePDF: lepdf_id1=1,
             lepdf_id2=2, lepdf_xsafe=0.99. EVA: pdlabel=eva, lpp1=4, lpp2=-4.
Scale      : mu_F = mu_R = scalefact * sqrt(shat) (dynamical_scale_choice 4),
             scalefact 0.5 / 1 / 2; the central value is scalefact 1.
Cuts       : |y_Z| < 2, |y_h| < 2, m_Zh > 300 GeV.
Slicing    : for the LePDF and EVA calculations, sqrt(shat) is generated in
             slices with lower edges 300, 1000, 1800, 3000, 5000, 7500 GeV
             (dsqrt_shat); the slices are stitched bin by bin on a uniform
             100 GeV grid.

-----------------------------------------------------------------------
USAGE
-----------------------------------------------------------------------
    python3 mg5_zh_lepdf_scan.py all     --mg5-dir /path/to/MG5_aMC_v3_5_16
    python3 mg5_zh_lepdf_scan.py compile --mg5-dir ...   # output the 6 processes
    python3 mg5_zh_lepdf_scan.py launch  --mg5-dir ...   # 93 MadEvent runs
    python3 mg5_zh_lepdf_scan.py analyze                 # table + plots

Useful options:
    --workdir DIR            where process dirs/logs/results go (default ./zh_scan)
    --nevents N              events per run (default 10000)
    --scale-factors 1.0      central scale only (3x faster, no uncertainty band)
    --calc eva_wwfusion      restrict compile/launch to one calculation
    --force                  redo compile/launch steps whose output already exists

The full default run is 5 sliced processes x 6 slices x 3 scale factors
+ 3 no-PDF runs = 93 MadEvent runs. Needs numpy and matplotlib in the
python running this script.
-----------------------------------------------------------------------
"""

from __future__ import annotations

import argparse
import csv
import gzip
import math
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Iterator

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

# Same fonts and sizes as the paper's shower-study figures.
STYLE = {
    "font.family": "serif",
    "font.serif": ["STIXGeneral", "DejaVu Serif"],
    "mathtext.fontset": "stix",
}

# =========================================================================
# CONFIGURATION
# =========================================================================

SQRT_S_GEV = 10000.0
RAPIDITY_MAX = 2.0
MASS_MIN_GEV = 300.0
SLICE_EDGES_GEV = [300.0, 1000.0, 1800.0, 3000.0, 5000.0, 7500.0, 10000.0]
N_SLICES = len(SLICE_EDGES_GEV) - 1
BIN_WIDTH_GEV = 100.0           # every slice edge must sit on a bin edge
PDG_H, PDG_Z = 25, 23
LAUNCH_TIMEOUT_SEC = 3600 * 6
MAX_LAUNCH_RETRIES = 2

# calculation -> (flux, processes). flux: "lepdf", "eva" or "nopdf".
CALCS: dict[str, tuple[str, list[str]]] = {
    "wwfusion":     ("lepdf", ["generate w- w+ > z h", "generate w+ w- > z h"]),
    "mumu":         ("lepdf", ["generate mu- mu+ > z h", "generate mu+ mu- > z h"]),
    "eva_wwfusion": ("eva",   ["generate w- w+ > z h"]),
    "nopdf_mumu":   ("nopdf", ["generate mu- mu+ > z h"]),
}
CALC_TEXT = {
    "wwfusion": "W+ W- fusion", "mumu": "mu+ mu- (direct)",
    "eva_wwfusion": "W+ W- fusion", "nopdf_mumu": "mu- mu+ (no PDF)",
}

# Draft Zh table: central value at scalefact 1 and the band over 0.5-2.
DRAFT = {
    "wwfusion": "21.8 +10.1 -9.6", "mumu": "0.140 +0.000 -0.001",
    "eva_wwfusion": "28.1 +10.5 -10.1", "nopdf_mumu": "0.123",
    "lepdf_total": "21.95 +10.1 -9.6", "eva_total": "28.2 +10.5 -10.1",
}

LEPDF_COLOR, EVA_COLOR = "#1f77b4", "#d62728"


@dataclass
class Settings:
    mg5_dir: Path
    workdir: Path
    nevents: int
    scale_factors: list[float]


# =========================================================================
# MG5 HELPERS
# =========================================================================

def run_mg5_script(cfg: Settings, lines: list[str], log_path: Path) -> None:
    log_path.parent.mkdir(parents=True, exist_ok=True)
    script_path = log_path.with_suffix(".mg5in")
    script_path.write_text("\n".join(lines) + "\n")
    with log_path.open("w") as log_file:
        result = subprocess.run(
            ["./bin/mg5_aMC", str(script_path.resolve())],
            cwd=cfg.mg5_dir, stdout=log_file, stderr=subprocess.STDOUT,
            timeout=LAUNCH_TIMEOUT_SEC,
        )
    if result.returncode != 0:
        # MG5 can exit non-zero after a fully successful run (post-completion
        # HTML report in a headless session); callers check for the output.
        print(f"[warn] MG5 exited with code {result.returncode} (see {log_path})")


def proc_dir(cfg: Settings, calc: str, variant: int) -> Path:
    return (cfg.workdir / f"PROC_zh_{calc}_v{variant}").resolve()


def run_name(calc: str, scalefact: float, slice_index: int | None) -> str:
    tail = "" if slice_index is None else f"_sl{slice_index}"
    return f"zh_{calc}_sf{scalefact:.2f}{tail}".replace(".", "p")


def slices(calc: str) -> list[int | None]:
    return [None] if CALCS[calc][0] == "nopdf" else list(range(N_SLICES))


def lhe_path(cfg: Settings, calc: str, variant: int, scalefact: float,
             slice_index: int | None) -> Path:
    return (proc_dir(cfg, calc, variant) / "Events" /
            run_name(calc, scalefact, slice_index) / "unweighted_events.lhe.gz")


def compile_calc(cfg: Settings, calc: str, force: bool) -> None:
    for i, generate in enumerate(CALCS[calc][1]):
        outdir = proc_dir(cfg, calc, i)
        if outdir.exists() and not force:
            print(f"[compile] {calc}/v{i}: already at {outdir}, skipping")
            continue
        lines = ["set automatic_html_opening False --no_save",
                 "import model sm", "set group_subprocesses False", generate,
                 f"output {outdir} -f --hel_recycling=False"]
        log = cfg.workdir / "logs" / f"compile_{calc}_v{i}.log"
        print(f"[compile] {calc}/v{i}: {generate}")
        run_mg5_script(cfg, lines, log)
        if not outdir.exists():
            raise RuntimeError(f"compile of {calc}/v{i} produced nothing, see {log}")


def flux_lines(flux: str) -> list[str]:
    if flux == "lepdf":
        return ["set lpp1 4", "set lpp2 -4",
                "set lepdf1 True", "set lepdf2 True",
                "set lepdf_id1 1", "set lepdf_id2 2",
                "set lepdf_xsafe 0.99", "set pdlabel none"]
    if flux == "eva":
        return ["set lpp1 4", "set lpp2 -4", "set pdlabel eva"]
    return ["set lpp1 0", "set lpp2 0", "set pdlabel none"]


def launch(cfg: Settings, calc: str, scalefact: float, slice_index: int | None,
           force: bool) -> None:
    flux, procs = CALCS[calc]
    ebeam = SQRT_S_GEV / 2.0
    name = run_name(calc, scalefact, slice_index)
    for i in range(len(procs)):
        target = lhe_path(cfg, calc, i, scalefact, slice_index)
        tag = f"{calc}/v{i}/sf={scalefact}" + ("" if slice_index is None else f"/slice{slice_index}")
        if target.exists() and not force:
            print(f"[launch] {tag}: already have it, skipping")
            continue
        outdir = proc_dir(cfg, calc, i)
        if not outdir.exists():
            raise RuntimeError(f"{calc}/v{i} not compiled yet, run 'compile' first")
        lines = [f"launch {outdir} -n {name}",
                 f"set nevents {cfg.nevents}",
                 f"set ebeam1 {ebeam}", f"set ebeam2 {ebeam}"] + flux_lines(flux) + [
                 "set sde_strategy 2",
                 "set fixed_fac_scale False",
                 "set dynamical_scale_choice 4",
                 f"set scalefact {scalefact}",
                 f"set eta_min_pdg {{23: {-RAPIDITY_MAX}, 25: {-RAPIDITY_MAX}}}",
                 f"set eta_max_pdg {{23: {RAPIDITY_MAX}, 25: {RAPIDITY_MAX}}}",
                 "set use_syst False"]
        if slice_index is not None:
            # With lpp=0 sqrt(shat) is always sqrt(s): nothing to slice.
            lines += ["set hard_survey 3", f"set dsqrt_shat {SLICE_EDGES_GEV[slice_index]}"]
        lines.append("done")
        for attempt in range(1, MAX_LAUNCH_RETRIES + 2):
            suffix = "" if attempt == 1 else f"_retry{attempt - 1}"
            log = cfg.workdir / "logs" / f"launch_{calc}_v{i}_{name}{suffix}.log"
            print(f"[launch] {tag}{f' [attempt {attempt}]' if attempt > 1 else ''} ...")
            run_mg5_script(cfg, lines, log)
            if target.exists():
                break
            # A worker job crashing mid-refine occasionally kills the combine
            # step; a plain retry has always recovered it.
        if not target.exists():
            raise RuntimeError(f"{tag}: no LHE after {MAX_LAUNCH_RETRIES + 1} attempts, see {log}")
        print(f"[launch] {tag}: done")


# =========================================================================
# LHE PARSING AND HISTOGRAMMING
# =========================================================================

@dataclass
class Particle:
    pdg: int
    status: int
    px: float
    py: float
    pz: float
    energy: float


def open_text(path: Path):
    return gzip.open(path, "rt", errors="replace") if path.suffix == ".gz" \
        else path.open("rt", errors="replace")


def init_cross_section_pb(path: Path) -> float:
    rows, inside = [], False
    with open_text(path) as stream:
        for line in stream:
            s = line.strip()
            if s.startswith("<init"):
                inside = True
                continue
            if inside and s.startswith("</init"):
                break
            payload = line.split("#", 1)[0].strip()
            if inside and payload:
                rows.append(payload.replace("D", "E").replace("d", "e").split())
    nprup = int(float(rows[0][9]))
    return sum(float(r[0]) for r in rows[1:1 + nprup])


def iter_events(path: Path) -> Iterator[tuple[float, list[Particle]]]:
    inside, header, nup, weight, particles = False, False, 0, 0.0, []
    with open_text(path) as stream:
        for line in stream:
            s = line.strip()
            if s.startswith("<event"):
                inside, header, particles = True, False, []
                continue
            if inside and s.startswith("</event"):
                if header:
                    yield weight, particles
                inside = False
                continue
            payload = line.split("#", 1)[0].strip()
            if not inside or not payload or payload.startswith("<"):
                continue
            f = payload.replace("D", "E").replace("d", "e").split()
            if not header:
                nup, weight, header = int(f[0]), float(f[2]), True
            elif len(particles) < nup:
                particles.append(Particle(int(f[0]), int(f[1]), float(f[6]),
                                          float(f[7]), float(f[8]), float(f[9])))


def rapidity(p: Particle) -> float:
    num, den = p.energy + p.pz, p.energy - p.pz
    if num <= 0.0 or den <= 0.0:
        return math.copysign(math.inf, p.pz)
    return 0.5 * math.log(num / den)


def pair_mass(a: Particle, b: Particle) -> float:
    e, px, py, pz = a.energy + b.energy, a.px + b.px, a.py + b.py, a.pz + b.pz
    return math.sqrt(max(e * e - px * px - py * py - pz * pz, 0.0))


def selected(particles: list[Particle]) -> tuple[Particle, Particle] | None:
    h = next((p for p in particles if p.status == 1 and p.pdg == PDG_H), None)
    z = next((p for p in particles if p.status == 1 and p.pdg == PDG_Z), None)
    if h is None or z is None:
        return None
    if abs(rapidity(h)) >= RAPIDITY_MAX or abs(rapidity(z)) >= RAPIDITY_MAX:
        return None
    return h, z


@dataclass
class HistResult:
    sigma_pb: float
    sumw_all: float
    hist: np.ndarray
    hist_w2: np.ndarray
    counts: np.ndarray


def histogram_lhe(path: Path, edges: np.ndarray) -> HistResult:
    hist = np.zeros(len(edges) - 1)
    hist_w2 = np.zeros(len(edges) - 1)
    counts = np.zeros(len(edges) - 1, dtype=int)
    sumw = 0.0
    for weight, particles in iter_events(path):
        sumw += weight
        pair = selected(particles)
        if pair is None:
            continue
        m = pair_mass(*pair)
        if m <= MASS_MIN_GEV or m >= edges[-1]:
            continue
        b = int(np.searchsorted(edges, m, side="right") - 1)
        hist[b] += weight
        hist_w2[b] += weight ** 2
        counts[b] += 1
    if abs(sumw) < 1e-300:
        raise ValueError(f"sum of event weights is zero in {path}")
    return HistResult(init_cross_section_pb(path), sumw, hist, hist_w2, counts)


def accepted_sigma_fb(path: Path) -> float:
    """sigma x |y| acceptance for a fixed-energy (no-PDF) sample."""
    sumw = acc = 0.0
    for weight, particles in iter_events(path):
        sumw += weight
        if selected(particles) is not None:
            acc += weight
    return 1e3 * init_cross_section_pb(path) * acc / sumw


def differential_fb_per_tev(r: HistResult, widths: np.ndarray):
    scale = r.sigma_pb / r.sumw_all
    conv = 1.0e6 / widths            # pb/GeV -> fb/TeV
    return scale * r.hist * conv, abs(scale) * np.sqrt(r.hist_w2) * conv


def stitch_slices(results: list[HistResult], widths: np.ndarray, min_count: int):
    """Each bin is taken from the highest slice that has >= min_count events
    in it (the best-populated generation for that part of the spectrum),
    falling back to the lowest slice."""
    values = np.zeros(len(widths))
    errors = np.zeros(len(widths))
    owner = np.full(len(widths), -1)
    for s in range(len(results) - 1, -1, -1):
        v, e = differential_fb_per_tev(results[s], widths)
        take = (owner == -1) & (results[s].counts >= min_count)
        values[take], errors[take], owner[take] = v[take], e[take], s
    v0, e0 = differential_fb_per_tev(results[0], widths)
    rest = owner == -1
    values[rest], errors[rest] = v0[rest], e0[rest]
    return values, errors


def build_edges() -> np.ndarray:
    n = (SLICE_EDGES_GEV[-1] - SLICE_EDGES_GEV[0]) / BIN_WIDTH_GEV
    for edge in SLICE_EDGES_GEV:
        off = (edge - SLICE_EDGES_GEV[0]) / BIN_WIDTH_GEV
        if abs(off - round(off)) > 1e-6:
            # A bin straddling a slice edge would be divided by its full width
            # while only its upper part is populated by the higher slice.
            raise ValueError(f"slice edge {edge} GeV is not on a {BIN_WIDTH_GEV} GeV bin edge")
    return np.linspace(SLICE_EDGES_GEV[0], SLICE_EDGES_GEV[-1], round(n) + 1)


# =========================================================================
# ANALYSIS
# =========================================================================

def analyze_calc(cfg: Settings, calc: str, min_count: int) -> dict:
    """curves[sf] = d sigma / d m in fb/TeV (both orderings summed),
    sigma_fb[sf] = integral, by_ordering[(i, sf)] = per-process integral."""
    edges = build_edges()
    widths = np.diff(edges)
    curves, totals, by_ordering = {}, {}, {}
    for sf in cfg.scale_factors:
        vals = np.zeros(len(widths))
        for i in range(len(CALCS[calc][1])):
            if CALCS[calc][0] == "nopdf":
                # sqrt(shat) = 10 TeV exactly: the whole cross section goes
                # into the last m_Zh bin.
                sig = accepted_sigma_fb(lhe_path(cfg, calc, i, sf, None))
                v = np.zeros(len(widths))
                v[-1] = sig / (widths[-1] / 1000.0)
            else:
                results = [histogram_lhe(lhe_path(cfg, calc, i, sf, s), edges)
                           for s in range(N_SLICES)]
                v, _ = stitch_slices(results, widths, min_count)
            by_ordering[(i, sf)] = float(np.sum(v * widths / 1000.0))
            vals += v
        curves[sf] = vals
        totals[sf] = float(np.sum(vals * widths / 1000.0))
    return {"edges": edges, "curves": curves, "sigma_fb": totals,
            "by_ordering_fb": by_ordering}


def band(sig: dict, central: float = 1.0) -> str:
    c = sig[central]
    if len(sig) == 1:
        return f"{c:.4g}"
    return f"{c:.4g} +{max(sig.values()) - c:.2g} -{c - min(sig.values()):.2g}"


def write_table(cfg: Settings, res: dict[str, dict], out: Path) -> None:
    sfs = cfg.scale_factors
    lines = [
        "mu+ mu- -> Z h, 10 TeV, |y_Z|,|y_h| < 2, m_Zh > 300 GeV",
        f"central scalefact 1; band spans scalefact {', '.join(f'{s:g}' for s in sfs)}",
        "",
        f"{'':<4}{'process (beam 1, beam 2)':<26}{'sigma [fb]':>26}{'draft [fb]':>20}",
    ]
    for side, calcs in (("LePDF", ("wwfusion", "mumu")), ("EVA", ("eva_wwfusion", "nopdf_mumu"))):
        parts = [c for c in calcs if c in res]
        if not parts:
            continue
        lines += ["-" * 76, side]
        for calc in parts:
            lines.append(f"  {CALC_TEXT[calc]}")
            procs = CALCS[calc][1]
            single = len(procs) == 1
            for i, proc in enumerate(procs):
                vals = {sf: res[calc]["by_ordering_fb"][(i, sf)] for sf in sfs}
                lines.append(f"{'':<4}{proc.replace('generate ', ''):<26}{band(vals):>26}"
                             + (f"{DRAFT[calc]:>20}" if single else ""))
            if not single:
                lines.append(f"{'':<4}{'both orderings':<26}"
                             f"{band(res[calc]['sigma_fb']):>26}{DRAFT[calc]:>20}")
        if len(parts) == 2:
            tot = {sf: sum(res[c]["sigma_fb"][sf] for c in parts) for sf in sfs}
            key = "lepdf_total" if side == "LePDF" else "eva_total"
            lines.append(f"  {'total':<28}{band(tot):>26}{DRAFT[key]:>20}")
    lines.append("-" * 76)
    if "wwfusion" in res and "eva_wwfusion" in res:
        r = res["eva_wwfusion"]["sigma_fb"][1.0] / res["wwfusion"]["sigma_fb"][1.0]
        lines.append(f"EVA / LePDF, W+W- fusion: {r:.3f}   (draft 1.29)")
    lines += ["", "The draft's totals also include e+e-/tau+tau- and q qbar (~1e-4 fb each),",
              "which are not generated here."]
    text = "\n".join(lines)
    print("\n" + text + "\n")
    (out / "cross_section_table.txt").write_text(text + "\n")

    with (out / "sigma_by_process.csv").open("w", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(["calculation", "ordering", "process", "scalefact", "sigma_fb"])
        for calc, data in res.items():
            for (i, sf), val in sorted(data["by_ordering_fb"].items()):
                w.writerow([calc, i, CALCS[calc][1][i].replace("generate ", ""), sf, f"{val:.6g}"])


def envelope(curves: dict) -> tuple[np.ndarray, np.ndarray]:
    stack = np.array(list(curves.values()))
    return stack.min(axis=0), stack.max(axis=0)


def ratio_figure(edges_tev, lepdf: dict, eva: dict, eva_label: str, tag: str, path: Path):
    """Upper: d sigma/dm with scale bands. Lower: EVA/LePDF at the central
    scale, band = full envelope of EVA(sf)/LePDF(sf') over all pairs."""
    fig, (ax, axr) = plt.subplots(2, 1, figsize=(8.3, 7.4), sharex=True,
                                  gridspec_kw={"height_ratios": [3, 1.1], "hspace": 0.05})
    for curves, colour, style, label in ((lepdf, LEPDF_COLOR, "-", "LePDF"),
                                         (eva, EVA_COLOR, "--", eva_label)):
        lo, hi = envelope(curves)
        ax.fill_between(edges_tev, np.append(lo, lo[-1]), np.append(hi, hi[-1]),
                        step="post", color=colour, alpha=0.2, linewidth=0)
        ax.stairs(curves[1.0], edges_tev, color=colour, linestyle=style,
                  linewidth=2.2, label=label)
    ax.set_yscale("log")
    ax.set_ylabel(r"$d\sigma/dm$ [fb/TeV]", fontsize=18)
    ax.text(0.05, 0.06, tag, transform=ax.transAxes, fontsize=18)
    ax.legend(fontsize=12, frameon=False, loc="upper right")
    ax.grid(alpha=0.25, linewidth=0.5)

    good = np.all([c > 0 for c in lepdf.values()], axis=0)
    safe = {k: np.where(good, v, 1.0) for k, v in lepdf.items()}
    central = np.where(good, eva[1.0] / safe[1.0], np.nan)
    pairs = np.array([eva[a] / safe[b] for a in eva for b in safe])
    rlo = np.where(good, pairs.min(axis=0), np.nan)
    rhi = np.where(good, pairs.max(axis=0), np.nan)
    axr.fill_between(edges_tev, np.append(rlo, rlo[-1]), np.append(rhi, rhi[-1]),
                     step="post", color=EVA_COLOR, alpha=0.2, linewidth=0)
    axr.stairs(central, edges_tev, color=EVA_COLOR, linewidth=2.2)
    axr.axhline(1.0, color="k", linestyle=":", linewidth=1.2)
    axr.set_ylim(0, 3)
    axr.set_ylabel("EVA / LePDF", fontsize=18)
    axr.set_xlabel(r"$m_{Zh}$ [TeV]", fontsize=18)
    axr.set_xlim(edges_tev[0], edges_tev[-1])
    axr.grid(alpha=0.25, linewidth=0.5)
    fig.savefig(path, dpi=300, bbox_inches="tight")
    plt.close(fig)
    print(f"[analyze] wrote {path}")


def write_outputs(cfg: Settings, res: dict[str, dict]) -> None:
    out = cfg.workdir / "results"
    out.mkdir(parents=True, exist_ok=True)
    write_table(cfg, res, out)

    edges = next(iter(res.values()))["edges"]
    centers = 0.5 * (edges[:-1] + edges[1:]) / 1000.0
    with (out / "dsigma_dmzh.csv").open("w", newline="") as fh:
        w = csv.writer(fh)
        cols = [(c, sf) for c in res for sf in cfg.scale_factors]
        w.writerow(["m_Zh_center_TeV"] + [f"{c}_sf{sf:g}_fb_per_TeV" for c, sf in cols])
        for b, m in enumerate(centers):
            w.writerow([f"{m:.3f}"] + [f"{res[c]['curves'][sf][b]:.6g}" for c, sf in cols])

    if not {"wwfusion", "eva_wwfusion"} <= res.keys():
        return
    edges_tev = edges / 1000.0
    plt.rcParams.update(STYLE)
    ratio_figure(edges_tev, res["wwfusion"]["curves"], res["eva_wwfusion"]["curves"],
                 "EVA", r"$W^+W^-\to Zh$", out / "zh_wwfusion_ratio.png")
    if {"mumu", "nopdf_mumu"} <= res.keys():
        sfs = cfg.scale_factors
        lepdf_tot = {sf: res["wwfusion"]["curves"][sf] + res["mumu"]["curves"][sf] for sf in sfs}
        eva_tot = {sf: res["eva_wwfusion"]["curves"][sf] + res["nopdf_mumu"]["curves"][sf]
                   for sf in sfs}
        ratio_figure(edges_tev, lepdf_tot, eva_tot, r"EVA + $\mu^-\mu^+$ (no PDF)",
                     r"$Zh$ Total", out / "zh_total_ratio.png")


# =========================================================================
# CLI
# =========================================================================

def main() -> int:
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("stage", choices=["compile", "launch", "analyze", "all"])
    p.add_argument("--mg5-dir", type=Path,
                   help="patched MG5_aMC_v3_5_16 directory (needed for compile/launch)")
    p.add_argument("--workdir", type=Path, default=Path("zh_scan"))
    p.add_argument("--nevents", type=int, default=10000)
    p.add_argument("--scale-factors", type=float, nargs="+", default=[0.5, 1.0, 2.0])
    p.add_argument("--calc", choices=list(CALCS), default=None)
    p.add_argument("--min-count", type=int, default=5,
                   help="events a slice needs in a bin to own it when stitching")
    p.add_argument("--force", action="store_true")
    a = p.parse_args()

    if 1.0 not in a.scale_factors:
        p.error("--scale-factors must include the central value 1.0")
    if a.stage in ("compile", "launch", "all"):
        if a.mg5_dir is None or not (a.mg5_dir / "bin" / "mg5_aMC").exists():
            p.error("--mg5-dir must point at a patched MG5_aMC install")
    cfg = Settings(mg5_dir=(a.mg5_dir or Path(".")).resolve(),
                   workdir=a.workdir.resolve(), nevents=a.nevents,
                   scale_factors=sorted(a.scale_factors))
    cfg.workdir.mkdir(parents=True, exist_ok=True)
    calcs = [a.calc] if a.calc else list(CALCS)

    if a.stage in ("compile", "all"):
        for c in calcs:
            compile_calc(cfg, c, a.force)
    if a.stage in ("launch", "all"):
        for c in calcs:
            for sf in cfg.scale_factors:
                for s in slices(c):
                    launch(cfg, c, sf, s, a.force)
    if a.stage in ("analyze", "all"):
        res = {}
        for c in calcs:
            try:
                res[c] = analyze_calc(cfg, c, a.min_count)
            except (FileNotFoundError, OSError) as err:
                print(f"[analyze] {c}: skipped ({err})")
        write_outputs(cfg, res)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
