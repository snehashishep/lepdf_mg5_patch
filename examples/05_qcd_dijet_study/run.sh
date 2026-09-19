#!/usr/bin/env bash
# QCD dijet production from the hadronic content of the muon (draft Table 12,
# 10 TeV column), followed by Pythia8 shower + hadronisation of the same
# samples and the showered m_jj / leading-jet pT spectra.
#
#   ./run.sh            generate + table + shower + plots   (= xsec, then shower)
#   ./run.sh xsec       generate the eight 2->2 channels and print Table 12
#   ./run.sh shower     shower the existing samples, cluster jets, plot
#
# Environment:
#   MG5_DIR     patched MG5_aMC v3.5.16 install (required; full stack for 'shower')
#   OUT_DIR     where process dirs, csv/, plots/, logs/ go  (default: ./output)
#   NEVENTS     unweighted events per channel               (default: 10000)
#   EBEAM       beam energy in GeV                          (default: 5000 -> 10 TeV)
#   PYTHON      python with numpy+matplotlib for the plots  (default: python3)
#   CHANNELS    space-separated subset of channel tags      (default: all eight)
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
: "${MG5_DIR:?set MG5_DIR to your LePDF-patched MG5_aMC_v3_5_16 directory}"
mg=$(cd -- "$MG5_DIR" && pwd)
out=${OUT_DIR:-$here/output}
nevents=${NEVENTS:-10000}
ebeam=${EBEAM:-5000.0}
python=${PYTHON:-python3}
stage=${1:-all}
mkdir -p "$out"/{procs,logs,csv,csv_parton,plots}
out=$(cd -- "$out" && pwd)

# tag | MG5 process lines (';'-separated), pure QCD (QED=0). The mixed
# q/g initial states and q qbar -> q qbar are generated in both beam orderings;
# q qbar -> g g uses the single ordering q (mu- beam) qbar (mu+ beam), as in
# Table 12.
declare -A PROC=(
  [qq_qq]="generate q q > q q QED=0"
  [qqbar_qqbar]="generate q qbar > q qbar QED=0; add process qbar q > q qbar QED=0"
  [qbarqbar_qbarqbar]="generate qbar qbar > qbar qbar QED=0"
  [qqbar_gg]="generate q qbar > g g QED=0"
  [gq_gq]="generate g q > g q QED=0; add process q g > g q QED=0"
  [gqbar_gqbar]="generate g qbar > g qbar QED=0; add process qbar g > g qbar QED=0"
  [gg_qqbar]="generate g g > q qbar QED=0"
  [gg_gg]="generate g g > g g QED=0"
)
ALL="qq_qq qqbar_qqbar qbarqbar_qbarqbar qqbar_gg gq_gq gqbar_gqbar gg_qqbar gg_gg"
read -r -a channels <<< "${CHANNELS:-$ALL}"
for c in "${channels[@]}"; do
  [[ -n "${PROC[$c]:-}" ]] || { echo "unknown channel '$c' (choose from: $ALL)" >&2; exit 1; }
done

lhe_of() { echo "$out/procs/$1/Events/run_01/unweighted_events.lhe.gz"; }

# ---------------------------------------------------------------------------
# 1. Parton-level generation, one MG5 script per channel.
# ---------------------------------------------------------------------------
generate() {
  local c=$1 card="$out/logs/$1.mg5"
  if [[ -f "$(lhe_of "$c")" ]]; then
    echo "[$c] already generated, skipping (delete $out/procs/$c to redo)"
    return
  fi
  rm -rf "$out/procs/$c"
  {
    echo "set automatic_html_opening False --no_save"
    echo "import model sm-no_b_mass"
    echo "set group_subprocesses False"
    echo "define q = u d s c b"
    echo "define qbar = u~ d~ s~ c~ b~"
    tr ';' '\n' <<< "${PROC[$c]}" | sed 's/^ *//'
    echo "output $out/procs/$c --hel_recycling=False"
    echo "launch $out/procs/$c"
    sed 's/^/  /' "$here/run_settings.txt" | sed "s/@NEVENTS@/$nevents/; s/@EBEAM@/$ebeam/g"
    echo "  done"
  } > "$card"
  echo "[$c] generating $nevents events ..."
  # MG5 can exit non-zero after a successful run (headless HTML report);
  # the LHE check below is the real success test.
  (cd "$mg" && ./bin/mg5_aMC "$card" > "$out/logs/${c}_generate.log" 2>&1) || true
  [[ -f "$(lhe_of "$c")" ]] || { echo "[$c] no LHE produced, see $out/logs/${c}_generate.log" >&2; exit 1; }
}

if [[ $stage == all || $stage == xsec ]]; then
  for c in "${channels[@]}"; do generate "$c"; done
  "$python" "$here/xsec_table.py" "$out" "${channels[@]}" | tee "$out/table12_10TeV.txt"
fi

[[ $stage == all || $stage == shower ]] || exit 0

# ---------------------------------------------------------------------------
# 2. Shower. MG5's LePDF live-card hook (installed into madevent_interface.py)
#    sees lepdf1/lepdf2 in the run_card and adds LEPDF:resolvedBeamA/B and the
#    photon grids to the Pythia8 command file by itself. ISR, MPI and the
#    beam check are switched off here explicitly as well.
# ---------------------------------------------------------------------------
[[ -f "$mg/HEPTools/pythia8/lib/libpythia8.so" ]] \
  || { echo "No Pythia8 under $mg/HEPTools -- install the full stack (installer option 2)." >&2; exit 1; }
for c in "${channels[@]}"; do
  proc="$out/procs/$c"
  [[ -f "$(lhe_of "$c")" ]] || { echo "[$c] no LHE; run './run.sh xsec' first" >&2; exit 1; }
  if ls "$proc/Events/run_01/"*pythia8_events.hepmc.gz >/dev/null 2>&1; then
    echo "[$c] already showered, skipping"
    continue
  fi
  cp -f "$proc/Cards/pythia8_card_default.dat" "$proc/Cards/pythia8_card.dat"
  cat >> "$proc/Cards/pythia8_card.dat" <<'CARD'

! LePDF resolved-lepton beams: no ISR/MPI from the beams, no beam check
PartonLevel:ISR = off
PartonLevel:MPI = off
Check:beams = off
CARD
  echo "[$c] showering ..."
  (cd "$proc" && echo "pythia8 run_01" | ./bin/madevent > "$out/logs/${c}_shower.log" 2>&1) || true
  grep -q "Detected a resolved-lepton-beam" "$out/logs/${c}_shower.log" \
    || { echo "[$c] LePDF Pythia8 hook did not fire, see $out/logs/${c}_shower.log" >&2; exit 1; }
  hep=$(ls "$proc/Events/run_01/"*pythia8_events.hepmc.gz 2>/dev/null) \
    || { echo "[$c] no HepMC output, see $out/logs/${c}_shower.log" >&2; exit 1; }
  n_l=$(gzip -cd "$(lhe_of "$c")" | grep -c '<event>')
  n_h=$(gzip -cd "$hep" | grep -c '^E ')
  [[ $n_l -eq $n_h ]] || { echo "[$c] LHE has $n_l events but HepMC has $n_h" >&2; exit 1; }
  echo "[$c] showered $n_h events"
done

# ---------------------------------------------------------------------------
# 3. Jets: anti-kt R=0.4 on stable visible particles, two leading jets with
#    pT>20 GeV, |eta|<2.44 (fjcore from the Pythia8 build).
# ---------------------------------------------------------------------------
g++ -O2 -std=c++17 -Wno-deprecated-declarations "$here/analyze.cc" \
  -I"$mg/HEPTools/hepmc2/include" -I"$mg/HEPTools/pythia8/include" \
  -L"$mg/HEPTools/hepmc2/lib" -L"$mg/HEPTools/pythia8/lib" \
  -lHepMC -lpythia8 -lz -Wl,-rpath,"$mg/HEPTools/hepmc2/lib" \
  -Wl,-rpath,"$mg/HEPTools/pythia8/lib" -o "$out/analyze"
pids=()
for c in "${channels[@]}"; do
  "$out/analyze" "$c" "$(ls "$out/procs/$c/Events/run_01/"*pythia8_events.hepmc.gz)" \
    "$out/csv/$c.csv" 0.4 > "$out/logs/${c}_analyze.log" &
  pids+=($!)
done
for p in "${pids[@]}"; do wait "$p"; done
for c in "${channels[@]}"; do tail -1 "$out/logs/${c}_analyze.log"; done

# 4. Parton-level reference straight from the LHE files.
for c in "${channels[@]}"; do
  "$python" "$here/lhe_dijet.py" "$c" "$(lhe_of "$c")" "$out/csv_parton/$c.csv"
done

# 5. Plots.
"$python" "$here/plot.py" "$out" "${channels[@]}"
echo "Done. Plots in $out/plots/"
