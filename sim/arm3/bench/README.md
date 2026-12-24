# ARM3Check

Use the three short ARM loops to compare TEST8, TEST9 and an original ARM3.
The BASIC program measures elapsed centiseconds and reports the number of
loop instructions per second in millions (MIPS). It leaves the cache setting
alone. It never writes to the floppy or changes the displayed screen mode.

## MiSTer or Archimedes

Load the ADFS E floppy, select Cache On and double-click **ARM3Check** in
the RISC OS filer. Keep the display mode constant. Record all three times
and MIPS readings before pressing a key to quit. Repeat once and record
the RISC OS version, screen mode and cache setting. The optional Cache Off
comparison can take considerably longer. If no floppy is available, import
the plain-text source into BBC BASIC V using TEXTLOAD, then RUN.

To build the 800 KiB floppy from the repository root, use Python 3.12
or newer with the following packages in a virtual environment.

```sh
python3 -m pip install oaknut-adfs==16.1.1 oaknut-basic==16.1.1
python3 sim/arm3/bench/build_disk.py ARM3Check.adf
```

The builder refuses to replace an existing file, reopens the image,
validates the directory and map, and verifies the BASIC token stream
and the plain-text source.

## TEST10 joystick monitor

Build the separate ADFS E floppy using the same environment.

```sh
python3 sim/arm3/bench/build_disk.py --joystick JoyCheck.adf
```

On the **Archie ARM3 TEST10** core with RISC OS 3.1, double-click
**JoyCheck** with printer and joystick drivers inactive. Move each
pad separately, then test both together. The RTFM, Serial Pt and Acorn
rows should agree for U/D/L/R and fire 1. Only Serial Pt tracks fire 2.
The probe checks both printer data patterns `&DF` and `&FF`. Press Q to quit.

JoyCheck uses 26-bit ARM code to read hardware directly. Run it only on
this core. It stops before writing if a printer IRQ is enabled, leaves
the printer data latch at `&FF`, clears the ACK event only if none was
pending before the scan, and leaves interrupt masks unchanged.

## What the simulation measures

Run `bash sim/arm3/run.sh` from the repository root. The CPU testbench
boots a small original program, configures CP15, then calls the loop
in logical RAM with a return address in R14. It uses the MEMC and SDRAM controller RTL with a pin-level SDRAM
model. It counts 100 iterations between equivalent SUBS completions
after two warm-up iterations. It then verifies the return and accumulator.
The simulated loop count is shortened to 255. The desktop tool uses
7,000,000, 3,500,000 and 1,500,000 iterations respectively.

Each iteration consists of the specified number of ADDs, one SUBS and
one BNE. The taken branch currently requires two extra pipeline advances.
The RISC OS test includes the final untaken branch and a small amount of
call overhead. Timer resolution, interrupts and other real-system effects
can change the measured times. The desktop figures cannot identify the
calibration method of other speed utilities.

## TEST8 baseline

The original simulation ran its loop in high ROM.

| ADDs | CP15 c2 | System cycles | CPU advances | Loop instructions | External words | MIPS |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 2 | 3, cache on | 1,008 | 600 | 400 | 0 | 16.67 |
| 8 | 3, cache on | 2,016 | 1,200 | 1,000 | 0 | 20.83 |
| 24 | 3, cache on | 4,704 | 2,800 | 2,600 | 0 | 23.21 |
| 8 | 7, monitor | 6,300 | 1,200 | 1,000 | 0 | 6.67 |
| 8 | 0, cache off | 9,450 | 1,200 | 1,000 | 1,200 | 4.44 |

The table is a TEST8 regression baseline, using the portable RAM model
and a nominal 42 MHz system clock. All three warm cache-on loops advance
at 25 million CPU steps per second. The three desktop workloads would
each take about 168 centiseconds in the idealized warmed model. Monitor
mode uses the 8 MHz enable. The uncached figure depends on this particular
bus model and the absence of competing DMA. These are simulation results,
not measurements of an original Acorn machine.

## TEST9 comparison

Both RTL versions used the same aligned logical RAM loop and display
load for this comparison. Figures are MIPS with the ARM3 cache disabled.
The TEST8 comparison used its archived RTL with the video stimulus
connected and the TEST9-specific timing assertions omitted.

| Display load | TEST8, 2 ADD | 8 ADD | 24 ADD | TEST9, 2 ADD | 8 ADD | 24 ADD |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| No display DMA | 3.20 | 4.44 | 4.95 | 4.00 | 5.33 | 5.94 |
| Mode 25 | 3.13 | 4.39 | 4.88 | 3.60 | 4.80 | 5.36 |
| Mode 27 | 3.16 | 4.07 | 4.54 | 2.42 | 3.25 | 3.62 |
| Mode 28 | 2.64 | 3.97 | 4.43 | 0.86 | 1.15 | 1.27 |

These short samples use the default clock and display phases. The
testbench generates 640 active pixels every 800 pixels with a nominal
25.175 MHz pixel rate and 1, 4 or 8 bits per pixel. Horizontal blanking
is included. Vertical blanking, cursor, sound and RISC OS are absent
from this measurement, so desktop results will differ. Mode 28 nearly
saturates the bus during the visible part of a scanline. A warm cache
still gives 16.67, 20.83 and 23.21 MIPS in the three loops.

For N additions, the loop fetches N + 4 instruction words, including
the two prefetches discarded by the taken branch. With an aligned start,
each group of up to four words costs one additional tick. The three
loops therefore use 8, 15 and 35 memory ticks per iteration before DMA.
The bench adds five ticks per accepted display burst and adjusts for
the difference in pending bus work at the start and end of the sample.

The core simulation accepts `+VIDEO_MODE=0`, `25`, `27` or `28`,
`+VIDEO_X=0` through `799`, and `+WB_PHASE=0`, `2` or `4` (ns).
The default suite checks all three uncached loop lengths with no DMA
and with modes 25 and 27. It also checks the 8-ADD loop with cache on
and off under mode 28 load. The display stress bench checks all three
clock phases independently.

## Whole-frame comparison

For an optional longer run, use `ARM3_FULL_FRAME=1 bash sim/arm3/run.sh`.
This runs the default suite and then measures each of the three uncached
loops over one synthetic VGA frame in each mode. The CPU runs continuously.
Each frame has 525 lines of 800 pixel periods, including 45 blank lines.
Flyback ends after 12 blank lines so the display FIFO can prefetch.
The bench checks valid bytes, FIFO readout, accepted DMA bursts, frame
duration, CPU register results and partial loop progress. This option
uses a long loop counter and stops sampling at the frame boundary.

| Mode | TEST8, 2 ADD | 8 ADD | 24 ADD | TEST9, 2 ADD | 8 ADD | 24 ADD |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 25 | 3.15 | 4.40 | 4.90 | 3.64 | 4.85 | 5.41 |
| 27 | 3.15 | 4.10 | 4.57 | 2.56 | 3.41 | 3.80 |
| 28 | 2.69 | 4.01 | 4.47 | 1.12 | 1.50 | 1.67 |

All values are simulated MIPS. Vertical blanking gives more of the bus
to the CPU than in the active-line tests. The display fetches 38,400,
153,600 or 307,200 visible bytes per frame, respectively, and prefetches
another 128 bytes. These runs omit interrupt handlers, cursor and audio
traffic. Monitor settings and real software can change the results.
