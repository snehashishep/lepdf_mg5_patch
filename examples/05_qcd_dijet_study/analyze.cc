#include "HepMC/GenEvent.h"
#include "HepMC/IO_GenEvent.h"
#include "HepMC/Units.h"
#include "Pythia8/FJcore.h"
#include <zlib.h>
#include <algorithm>
#include <cmath>
#include <fstream>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <streambuf>
#include <string>
#include <vector>

class GzBuf : public std::streambuf {
 public:
  explicit GzBuf(const std::string& path) : file_(gzopen(path.c_str(), "rb")) {
    if (!file_) throw std::runtime_error("Cannot open " + path);
    setg(buf_, buf_ + sizeof(buf_), buf_ + sizeof(buf_));
  }
  ~GzBuf() override { if (file_) gzclose(file_); }
 protected:
  int_type underflow() override {
    if (gptr() < egptr()) return traits_type::to_int_type(*gptr());
    int n = gzread(file_, buf_, sizeof(buf_));
    if (n <= 0) return traits_type::eof();
    setg(buf_, buf_, buf_ + n);
    return traits_type::to_int_type(*gptr());
  }
 private:
  gzFile file_;
  char buf_[1 << 16];
};

class GzStream : public std::istream {
 public:
  explicit GzStream(const std::string& path) : std::istream(nullptr), buf_(path) { rdbuf(&buf_); }
 private:
  GzBuf buf_;
};

static bool invisible(int id) {
  id = std::abs(id);
  return id == 12 || id == 14 || id == 16;
}

int main(int argc, char** argv) {
  if (argc != 4 && argc != 5) {
    std::cerr << "usage: analyze SAMPLE HEPMC[.gz] OUTPUT.csv [JET_RADIUS]\n";
    return 2;
  }
  try {
    const double radius = argc == 5 ? std::stod(argv[4]) : 0.4;
    if (!(radius > 0.0 && radius <= 2.0))
      throw std::runtime_error("JET_RADIUS must be in (0,2]");
    std::unique_ptr<std::istream> input;
    std::string path = argv[2];
    if (path.size() > 3 && path.substr(path.size()-3) == ".gz")
      input = std::make_unique<GzStream>(path);
    else
      input = std::make_unique<std::ifstream>(path);
    HepMC::IO_GenEvent reader(*input);
    std::ofstream out(argv[3]);
    if (!out) throw std::runtime_error("Cannot create output CSV");
    out << "sample,event,weight,mjj,pt1,pt2\n";
    const fjcore::JetDefinition jetdef(fjcore::antikt_algorithm, radius);
    long read = 0, selected = 0;
    while (true) {
      auto event = std::make_unique<HepMC::GenEvent>();
      if (!reader.fill_next_event(event.get())) break;
      ++read;
      double unit = event->momentum_unit() == HepMC::Units::MEV ? 1e-3 : 1.;
      double weight = event->weights().empty() ? 1. : event->weights()[0];
      std::vector<fjcore::PseudoJet> particles;
      for (auto p = event->particles_begin(); p != event->particles_end(); ++p) {
        if ((*p)->status() != 1 || invisible((*p)->pdg_id())) continue;
        const auto& q = (*p)->momentum();
        if (std::hypot(q.px(), q.py()) < 1e-10) continue;
        particles.emplace_back(unit*q.px(), unit*q.py(), unit*q.pz(), unit*q.e());
      }
      fjcore::ClusterSequence sequence(particles, jetdef);
      auto all = fjcore::sorted_by_pt(sequence.inclusive_jets(20.));
      std::vector<fjcore::PseudoJet> jets;
      for (const auto& jet : all)
        if (std::isfinite(jet.eta()) && std::abs(jet.eta()) < 2.44) jets.push_back(jet);
      if (jets.size() < 2) continue;
      ++selected;
      out << argv[1] << ',' << read << ',' << weight << ','
          << (jets[0]+jets[1]).m() << ',' << jets[0].pt() << ',' << jets[1].pt() << '\n';
    }
    std::cout << argv[1] << " R=" << radius << ": read " << read
              << ", selected " << selected << " dijet events\n";
  } catch (const std::exception& e) {
    std::cerr << "ERROR: " << e.what() << '\n';
    return 1;
  }
}
