# Archie ARM3 TEST8 · MiSTer hardware milestone

[Download the tested RBF](https://github.com/sidkidd64/Archie_MiSTer/raw/refs/heads/arm3-test8-milestone/releases/ARM3_TEST8/Archie_ARM3_TEST8_20261219.rbf) · [Exact source](https://github.com/sidkidd64/Archie_MiSTer/tree/121af17f2a47e836270b8cc4c8b67c6219a93054) · [Build run](https://github.com/sidkidd64/Archie_MiSTer/actions/runs/50495409867)

This milestone preserves the original 19 December 2026 bitstream built from
`121af17f2a47e836270b8cc4c8b67c6219a93054`. Only the filename changed.
The build used Quartus Prime Lite 17.0.2 with timing-driven synthesis enabled.
The source is included in this branch. Ongoing work lives on `arm3-experimental`.

## Using this build

Keep a copy of your working core, CMOS and disk images. Copy the RBF to
the MiSTer computers directory and load it with your existing Archie ROM.
No RISC OS ROM or commercial software is included. See the [German hardware
test guide](../../TESTEN_DE.md) and [implementation notes](../../sim/arm3/README.md).
Verify the downloaded RBF with `sha256sum -c SHA256SUMS` from this directory.

## Verified baseline

- ARM3-compatible 4 KiB cache and CP15. Average 25 MHz fast and 8 MHz
  memory enables in the 42 MHz system domain. The decrement-after block
  transfer address is computed directly in parallel with base writeback.
- The portable and Quartus RAM simulations passed in the build. The
  MiSTer tester reported normal operation and good Cannon Fodder audio.
- Two utilities reported 21 MHz and 24.996 MHz. The measurement methods
  are unknown. Cycle-exact historical ARM3/MEMC timing remains unverified.

| Setup slack | TEST5 | TEST8 |
| --- | ---: | ---: |
| System | −1.106 ns | +0.675 ns |
| SDRAM | +0.482 ns | +0.731 ns |
| Video | +0.355 ns | +0.393 ns |
| HDMI | +0.173 ns | +0.690 ns |

Minimum reported hold slack was +0.245 ns. The fitter used 17,507 of
41,910 ALMs. See the [timing summary](Archie_ARM3.sta.summary) and
[fitter summary](Archie_ARM3.fit.summary) for the compiled design.
The reported margins apply to the constrained paths of this build.

## Provenance

The SHA-256 of the GitHub Actions RBF ZIP was
`bc5875c34f53ca7e23a1294511c4a1e2953435061efdbf2111f4ddb15421c379`.
The raw RBF hash is in [SHA256SUMS](SHA256SUMS). To rebuild from the tested
source, check out the exact source commit above, run `bash sim/arm3/run.sh`,
and use the recorded [synthesis setting](arm3-build-config.txt) for
`Archie_ARM3.qpf`. Rebuilding may produce different placement and timing.

This is an experimental fork of [Archie_MiSTer](https://github.com/MiSTer-devel/Archie_MiSTer).
The original notices and license terms are preserved in the source files.
See also [component notices](NOTICES.txt).
