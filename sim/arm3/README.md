# Archie ARM3 experiment — development milestone 1

Target: Acorn A3000 with an ARM3 upgrade (25 MHz FCLK / 8 MHz MCLK).
Upstream: MiSTer-devel/Archie_MiSTer, commit
`f12623a9f2dbb080fdf5f0302ad715b375633c92`.

## Design

- Keep Amber A23's ARMv2a execution pipeline, existing ARM3 ID
  (0x41560300), and CP15. A separate fetch path is instantiated only for
  the new ARM3 project.
- 4 KiB unified virtual-address cache, four sets of 64 ways, 16 bytes per
  line, pseudo-random replacement after filling empty ways. Read allocate;
  write through with byte enables. A fill is not made valid until all four
  words are accepted; errored fills/writes cannot corrupt valid data.
- CP15 control, cacheable, updateable, disruptive masks, c1 flush, and
  shared/separate user and supervisor tags. SWP reads bypass L1. Writes
  always use the bus. User-mode CP15 transfer instructions trap.
- Keep the 42 MHz hardware domain and existing MEMC, VIDC, IOC and SDRAM
  domains. Fractional enables supply exactly 25/42 and 8/42 of the master
  clock edges over 42 cycles. Cache-off and monitor modes use MCLK-paced
  CPU advancement. External transfers use MCLK-paced requests and CPU
  retirement. One complete Wishbone cycle per word avoids the native
  MEMC adapter's assumptions about bursts.
- RAM overlay, physical RAM, IOC and low ROM/VIDC/MEMC ranges bypass L1;
  high ROM reads can be cached. Physical writes and MEMC mapping/control
  writes conservatively flush the cache in addition to the CP15 mask.
  Explicit bus error termination avoids an invalid-address deadlock.

## Limits

This is a functional ARM3-compatible experiment, not a transistor-level
replica, not cycle accurate, and not a verified RISC OS implementation.
The average 25/8 MHz enables are not separate physical clock oscillators.
A miss retires only after a complete four-word fill, rather than original
ARM3 critical-word-first CPU restart. SDRAM, MEMC and DMA timings are
still the existing MiSTer implementation; exact N/S cycles, resynchronizing
FCLK/MCLK latency and historical peripheral access timing are future work.
The monitor control bit slows the CPU but does not recreate external
logic-analyzer tracing pins. SWP keeps Wishbone CYC active between accesses,
but exact historical external DMA lock timing is not reproduced.
Only the portions of ROM the present MEMC actually backs are cacheable.
Test caches are synchronously read and use virtual lookahead; the
historical CAM/BRAM implementation and replacement sequence are not cloned.

The existing project `Archie.qpf` is the fallback; no OSD mode switch yet.
Use the separate `Archie_ARM3.qpf` for the experiment.

## Simulate

`bash sim/arm3/run.sh` (Icarus Verilog).
The data RAM explicitly instantiates Cyclone V M10K `altsyncram`: the prior
inferred array used 32,768 data flip-flops and failed routing. The standalone
Quartus 17.0.2 RAM synthesis now reports 32,768 block-memory bits and zero
logic registers. All 1024 words and 16 byte-enable masks are tested.
To test the actual Intel model rather than the portable behavioral model, set
`ALTERA_MF_SIM=/path/to/quartus/eda/sim_lib/altera_mf.v` before running the script.
The two implementations have the same synchronous read latency and discard
read responses on cache writes, when mixed-port read data is unspecified.

The standalone fetch test checks fills, cache hits, full set associativity,
clock ratios and sustained 25/42 cache-hit throughput, write-through/bytes, SWP, CP15 masks, flushes, cache disable,
abort and reset. The integration test runs original ARMv2a test instructions
on Amber and the actual MEMC RTL with a simplified SDRAM slave; validates
CP15 identification/settings, the ROM overlay transition, RAM read/write,
SWP, cache activity, video and sound DMA requests through MEMC, and a data-abort vector for an unmapped logical address. It does not boot RISC OS or instantiate VIDC,
IOC, peripherals or the complete MiSTer system.

### Sound/uncached-access regression (second hardware test)

The MEMC-only sound test issues consecutive register writes, verifies exactly
one acknowledgement per local command without a dummy SDRAM access, and
requests a sound-buffer pointer change during an active four-word burst.
It checks all eight DMA addresses and the buffer-IRQ state. The updated CPU
integration test also programs MEMC sound registers in real ARM code and
checks eight returned sound DMA words.

The variable-latency fetch test measures 58 uncached read retirements in 420
system clocks (previously 36); the 8 MHz retirement ceiling and 25 MHz fast
cache-hit enable are unchanged. Cache tags survive video/sound pointer writes
unless CP15 marks them disruptive; physical alias/mapping/configuration writes
still invalidate. These are simulation results, not measured game performance.
The VIDC mixer and its sample clock are unchanged in this candidate; hardware
retest and timing closure remain necessary.

### VIDC audio alignment (third hardware test)

The ARM3-only aligned mixer requests a FIFO sample at the divider tick and
mixes the returned byte only with its valid flag. The legacy mixer assigned
the previous byte to the current stereo slot; the use of an explicit
three-bit SIR index also makes the channel-7 register wrap unambiguous.
The original divider, sample conversion and stereo weights are preserved.
For an empty FIFO, mute the output while retaining the channel position until
valid data resumes, rather than permanently shifting voices. This is a
conservative underrun policy, not a measured model of an original VIDC's
underrun behavior. The standard ARM2 build selects the original mixer.

The new VIDC regression uses the real DMA FIFO and mixer, checks eight voices,
seven stereo positions, positive/negative samples, slot cadence, and resumes
a deliberately interrupted DMA burst. It does not assess analogue filtering.

The third build also retries Quartus timing-driven synthesis with the M10K
cache implementation and exports real post-fit worst-path reports for both
system and SDRAM clocks. Timing constraints and clock frequencies are unchanged.

### SDRAM clock-domain isolation (fourth hardware test)

TEST3 TimeQuest reported the same root for the worst system/setup (-4.542 ns)
and memory/setup (-4.413 ns) paths: the raw 126 MHz SDRAM ready signal
propagated through the 42 MHz CPU/MEMC logic and back to SDRAM I/O.
TEST4 synchronizes ready into the chipset clock domain. The ARM3-only
request mailbox holds a registered address, data and byte mask until a
synchronized completion toggle is observed; the fast FSM snapshots the
payload before ACT and retains the command type through the entire cycle.
A write has one ACK regardless of MEMC's CTI=010; BL8 reads retain one
or four 32-bit ACKs according to CTI, including wrap within the 16-byte line.
The new bridge finishes outstanding commands even if the request is
withdrawn, but does not acknowledge an abandoned request. The legacy
ARM2 build still selects the original bus protocol. The shared DQ output
is expressed as explicit data and output enable rather than a procedural
inout register, for portable simulation and synthesis.

The regression runs all 16 byte masks with consecutive writes, all four
starting words of a wrapped read burst, single reads, refresh, canceled
reads and PLL restart at three relative clock phases. The ARM program is also run through the actual SDRAM controller
plus a small pin-level SDRAM model rather than only the simplified slave;
it checks the original CPU results, SWP, data abort, cache hits/fills,
and all eight sound DMA and four video DMA words. Both portable and
Intel M10K-model suites pass; standalone Quartus 17.0.2 analysis and
synthesis of the new controller passed. The SDRAM model does not model
electrical margins, retention or board-specific paths.

The safe request/response handshake adds latency to external memory
accesses. The 25/8 MHz enables, VIDC sound logic and clock constraints
are unchanged. Actual timing closure and speed still need the complete
MiSTer fitter/STA build and hardware benchmarks.

### Video mode change / DMA reserve (fifth hardware test)

TEST4 feedback: Mode 28 showed image corruption after a mode switch;
TEST3 did not. The new SDRAM mailbox is retained because both SDRAM and
clock-crossing setup paths met timing in TEST4. Its added burst latency,
however, exposes an insufficient video DMA reserve. In the new pin-level
SDRAM/MEMC/VIDC DMA regression at a 25 MHz byte consumption rate, the TEST4
8-word video FIFO underruns at byte 208 during a 640-pixel line with CPU
memory traffic. Increasing the buffer alone makes that line pass, but
still delivers old-buffer data at byte zero following a video-only
reset, without a MEMC flyback edge.

For ARM3 only, increase the video FIFO from 8 to 32 words (32 to 128
bytes), synchronize the video reset into the MEMC clock domain, and
treat video PLL reconfiguration as a video-only flyback for DMA.
IOC's vertical interrupt still uses the real VIDC flyback. An old burst
finishes in MEMC but its FIFO request is discarded; new FIFO requests
are held until the old video/cursor ownership drains and Vinit/Cinit
reload. The sound FIFO and mixer, SDRAM handshake, CPU/cache and clocks
are unchanged. The deeper FIFO is a compatibility/stability tradeoff
rather than the exact historical VIDC FIFO depth.

The new automated regression checks 1,920 ordered display bytes,
concurrent CPU reads, 12 sound DMA words and 16 cursor bytes; it changes
the framebuffer during a simulated video-only reset with a burst in
flight, then tests a short flyback with a pending burst. It is not a
full RISC OS mode-change test: the video consumer and SDRAM chip are
behavioral models, while MEMC, SDRAM controller and asynchronous
DMA channels are the actual RTL. Hardware validation of Mode 28 and
the next full fitter/STA build are required.

### Parallel physical cache banks (sixth hardware test)

TEST5's worst CPU setup path (-1.106 ns) ran from the execute mode/
register bank through barrel shift, ALU/address generation, late set
selection, tag comparison and M10K read address. The fitted set-select
node had 1,412 loads in the detailed TimeQuest path. TEST6 removes the
late 4:1 tag mux by comparing all four sets independently and encoding
the 64 ways of each set with balanced reductions. Four 256x32 M10K
banks are read in parallel; the registered VA[5:4] chooses the matching
bank's data, hit and way after the synchronous RAM read. Writes target
only the addressed bank. The total capacity (4 KiB), four sets of 64
ways, replacement, fill and hit latency, CP15 behavior, and 25/8 MHz
clock enables are unchanged. No new timing exceptions or clock changes.
The parallel lookup may consume more logic than the previous tag mux.

The expanded fetch regression fills all 256 lines and reads all 1,024
words, applies all 16 byte masks in every bank, checks replacement
isolation, and verifies 250 cache hit retirements in 420 system cycles
with a different bank on every access. The original TEST5 RTL and new
TEST6 RTL both pass the same expanded test (7,106 checks), including
the identical 58-word uncached stream result. The full portable and
Intel M10K-model suites pass, including the TEST5 graphics regression.
An isolated 256x32 bank synthesized in Quartus 17.0.2 with 8,192
block-memory bits and zero data registers. The complete fetch module
also synthesized with 32,768 block-memory bits and 5,838 control/tag
registers. This confirms the four data banks remain in RAM, not
32K data flip-flops. Full FPGA timing closure and physical resource
usage must be measured by the GitHub build.

## Build

In Quartus Prime Lite 17.0.2 with Cyclone V support:

```sh
quartus_sh --flow compile Archie_ARM3.qpf
```

This should produce `output_files/Archie_ARM3.rbf`. Before running it,
check the fitter and TimeQuest reports for resource usage, negative timing
slack and errors.

Alternative with Docker:
```sh
docker run --rm -v "$PWD:/build" -w /build ghcr.io/raetro/quartus:mister \
    quartus_sh --flow compile Archie_ARM3.qpf
```

A manually triggered GitHub Actions workflow runs tests, compiles and
retains the candidate bitstream and reports. The separate project does not
replace the established Archie release. No RISC OS ROM is included in
the experimental source archive.

## Hardware validation plan

1. Preserve original Archie RBF and back up the existing Archie configuration
   and disk images. Test with disposable copies of disks.
2. Load the experimental RBF with your existing legal RISC OS ROM.
3. Check ROM boot, desktop, keyboard/mouse, video/audio, floppy and IDE.
4. In RISC OS 3 check `*Cache`, `*Cache Off`, `*Cache On` and test
   programs that change MEMC mappings or use DMA. Compare with the
   original core, including cache-off compatibility.
5. Benchmark cold/hot instruction and data loops against a real 25 MHz ARM3
   A3000 with 8 MHz memory, then tune the FCLK/MCLK cycle model.
