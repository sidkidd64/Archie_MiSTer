# Archie ARM3 experiment

Target: Acorn A3000 with an ARM3 upgrade (25 MHz FCLK / 8 MHz MCLK).
Upstream: MiSTer-devel/Archie_MiSTer, commit
`f12623a9f2dbb080fdf5f0302ad715b375633c92`.

## TEST10 joystick interfaces

Both add-ons mirror the same two MiSTer inputs as the existing Acorn
ports. They are enabled together in the ARM3 build. No Main_MiSTer changes,
external ROM, hotkey or OSD selection are needed. The standard build keeps
its single-button Acorn ports. For a live test see [JoyCheck](bench/README.md#test10-joystick-monitor).

* **RTFM** uses the Econet socket, IOC bank 2. At `&033A0004`, right,
  left, down, up and fire correspond to bits 0, 1, 2, 3 and 4. At
  `&033A0008` they correspond to bits 3, 5, 6, 7 and 4. Both are active
  high. The asymmetry matches the IC3/IC1 wiring in the
  [RTFM board schematic](https://github.com/reeshub/archimedes-rtfm-joystick-interface/blob/master/Darren%20Shepherd/RTFM2Project/RTFM.sch)
  and the ReadJoy example provided with the driver. Unused data bits
  read as zero. Offsets 0 and 12 retain open-bus reads. Writes are ignored.
* **The Serial Port / Vertical Twist** uses the parallel printer port.
  Write active-low selections to `&03350010`. Bits 0–4 select up, down,
  left, right and fire, bit 5 is the identification link, bit 6 selects
  fire 2 and bit 7 is ignored. Pad 1 drives BUSY (IRQ A status bit 0).
  Pad 2 drives /ACK (IOC control bit 6), whose falling edge latches
  IRQ A bit 2. Writing `&DF` selects the link on both ports, `&FF`
  releases them. The firmware should leave the printer port idle when
  done. See the [A3000 technical manual](https://chrisacorns.computinghistory.org.uk/docs/Acorn/Manuals/Acorn_A3000TRM.pdf#page=8)
  and the [interface model](https://github.com/mamedev/mame/blob/master/src/devices/bus/centronics/spjoy.cpp).

The joystick regression in `run.sh` drives the CPU bus of `archimedes_top`
in both configurations with the real MEMC decode, latches and IOC. It
checks both port layouts, all 256 printer writes, live inputs, identification,
IRQ masking, clearing and simultaneous events, privilege checks and reset.
It omits Amber, video and drives for this test. Test the final fitted core
with real software too, especially titles that probe multiple adapters.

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
  clock edges over 42 cycles. Cached reads advance on the fast enable,
  or on the memory enable in monitor mode. RAM uses the TEST9 timing
  model below. Each word has its own CPU Wishbone handshake.
- RAM overlay, physical RAM, IOC and low ROM/VIDC/MEMC ranges bypass L1;
  high ROM reads can be cached. Physical writes and MEMC mapping/control
  writes conservatively flush the cache in addition to the CP15 mask.
  Explicit bus error termination avoids an invalid-address deadlock.

## Limits

This is a functional ARM3-compatible experiment, not a transistor-level
replica, not cycle accurate, and not a verified RISC OS implementation.
The average 25/8 MHz enables are not separate physical clock oscillators.
A cache miss still waits for a complete four-word fill. TEST9 models
RAM bandwidth and display contention. ROM, peripherals, sound arbitration,
DRAM refresh, FCLK/MCLK synchronization and exact bus phase remain approximate.
The monitor control bit slows the CPU but does not recreate external
logic-analyzer tracing pins. SWP keeps Wishbone CYC active between accesses,
but exact historical external DMA lock timing is not reproduced.
Only the portions of ROM the present MEMC actually backs are cacheable.
Test caches are synchronously read and use virtual lookahead; the
historical CAM/BRAM implementation and replacement sequence are not cloned.

The existing project `Archie.qpf` is the fallback; no OSD mode switch yet.
Use the separate `Archie_ARM3.qpf` for the experiment.

## Timing reference and TEST9

The [hardware milestone](https://github.com/sidkidd64/Archie_MiSTer/tree/arm3-test8-milestone/releases/ARM3_TEST8)
archives the tested RBF, SHA-256, source revision and Quartus summaries.
The [ARM3Check benchmark](bench/README.md) runs the same three ARM loops
on a MiSTer or original machine and in the CPU/MEMC/SDRAM testbench.
It separates CPU enables, pipeline advances, instructions and bus reads.
TEST9 is an experimental successor to the archived TEST8 build.

### RAM and display timing

The [VLSI ARM Family Data Manual](https://manuals.plus/m/9e82dd3ea4da4818d0250769a1c1836a141c2a99a3a86755a9a6fb1d5fd8acf2.pdf)
describes the VL86C020 clock behavior in sections 3-63 to 3-64 and
the VL86C110 processor and DMA accesses in sections 4-12 to 4-13.

In ARM3 mode MEMC acknowledges the requested RAM word as soon as the
first beat is buffered. It holds the SDRAM read address, direction and
ownership through the fourth beat. A waiting CPU write or DMA request
cannot take over during that interval. Only a complete line becomes valid.
The ARM2 path, SDRAM mailbox, video clocks and audio mixer are unchanged.

The ARM3 fetch unit budgets two 8 MHz ticks for a new RAM access and one
for each consecutive word in the same aligned 16-byte group. Direction,
privilege changes and exclusive accesses break the sequence. Each RAM
cache fill costs five ticks. MEMC signals one display reservation on
the first accepted word of each video or cursor burst. Each reservation
adds five ticks, even when the CPU can read from the MEMC line buffer.

The two counters track total bus work and the current CPU deadline.
A new nonsequential RAM request includes outstanding display work.
Sequential accesses keep the group's deadline so later DMA requests
can wait until the next group. FCLK hits continue while reservations
drain. A bias of two allows up to two late ticks to carry into a stream.
Both counters saturate at 63. A delayed, buffered RAM read may retire on
a system edge between memory enables. The model approximates average
bandwidth and never releases the CPU before the data is ready.
Overload beyond the counter range can lose reservations.

The timing bench runs from logical RAM and checks 100 iterations against
the access counts, including pending work at the measurement boundaries.
The display stress bench checks 7,680 ordered bytes per phase, ring wrap,
simultaneous masked writes and reads, and SDRAM refresh. The RAM tail
test injects gaps between beats, a cancelled read, queued DMA, a write
and reset. See [measurements and limitations](bench/README.md#test9-comparison).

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

TEST2 measured 58 uncached reads in 420 system clocks, up from 36.
TEST9 now checks for 64 in this sequential stream. Cache tags survive video/sound pointer writes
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

### Register operand selection (TEST7)

TEST7 starts from the exact TEST5 tree after the TEST6 cache-bank experiment
was reverted. The worst TEST5 setup path started at the CPU mode bits and
passed through the register bank, ALU and cache way selection. Register the
one-hot execution mode alongside the original two-bit mode, and select Rm
and Rn from their mutually exclusive physical banks in parallel. RDS keeps
its separate user-mode override; PC/status formatting, register writes,
stall behavior, cache geometry, MEMC/SDRAM, VIDC and clock enables are
unchanged. No additional pipeline cycles or timing exceptions are added.

The dedicated reference-model regression checks 30,720 operand and PC
values across all four modes, user-bank load/store overrides,
stalled writes, reset and distinct bank contents. It also passes with the
original TEST5 register bank. The CPU integration test checks the registered
one-hot encoding every active cycle. Both complete portable and Quartus RAM
model regression suites pass. A full placement/routing and timing report
and real MiSTer testing are still required to establish improvement.
Project-authored descriptive HDL comments were removed without changing
the executable tokens; upstream license notices and synthesis directives
were retained.

### Direct decrement-after block transfer address (TEST8)

TEST7 worsened system setup slack from -1.106 ns to -1.650 ns; the
register-bank experiment is reverted to the exact TEST5 implementation.
The descriptive-comment cleanup and register-bank reference test remain.

Only address selector 6 (the initial LDMDA/STMDA transfer) is changed for
ARM3: decode registers the signed word offset 1 minus the number of
registers in parallel with the original immediate. Execute adds that
offset directly to the base register's word address, preserving its
low two bits. This is equivalent to the old ALU subtraction followed
by addition of four, including modulo-32-bit wraparound. The original
ALU result still provides base writeback. ARM2 retains the original
address computation. No stages or wait cycles are added.

The dedicated unit test makes 8,704 comparisons with the original
arithmetic across all register counts (0 through 16), address alignment,
wraparound and random inputs. The integrated CPU tests execute STMDA
and LDMDA with writeback and verify their initial addresses, loaded data,
base writeback and cache-on/cache-off execution, against both simplified
and pin-level SDRAM models. All existing portable and vendor RAM model
regressions pass. The full Quartus fitter report is needed to determine
whether this change improves timing; hardware testing remains necessary.
