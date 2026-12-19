# ARM3Check

Use the three short ARM loops to compare TEST8 with an original ARM3.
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

## What the simulation measures

Run `bash sim/arm3/run.sh` from the repository root. The CPU testbench
boots a small original program, configures CP15, then calls the loop via
BL. It uses the MEMC and SDRAM controller RTL with a pin-level SDRAM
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
