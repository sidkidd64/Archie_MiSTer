from pathlib import Path
import argparse

from oaknut.adfs import ADFS, ADFS_E
from oaknut.basic import BASIC_V, detokenise, tokenise


def build(path, joystick=False):
    if path.exists():
        raise FileExistsError(path)
    name = "JoyCheck" if joystick else "ARM3Check"
    source = Path(__file__).with_name(name + ".bas").read_text(encoding="ascii")
    program = tokenise(source, dialect=BASIC_V)
    readme = (
        "Archie ARM3 timing check\n\n"
        "Use Cache On for the first run. Double-click ARM3Check.\n"
        "The three loops use 2, 8 and 24 ADDs plus SUBS and BNE.\n"
        "Time is in centiseconds. MIPS measures instruction throughput.\n"
        "The program does not change the cache setting or write to disk.\n"
        "Use the same display mode for comparisons. Record all three rows.\n"
        "Source is a plain-text copy of the BASIC V program.\n"
    )
    if joystick:
        readme = (
            "Archie ARM3 TEST10 joystick monitor for RISC OS 3.1 only.\n"
            "Start with no printer or joystick driver running.\n"
            "Double-click JoyCheck and move each pad separately.\n"
            "U D L R and 1 should agree across all three rows.\n"
            "Only Serial Pt has a second fire button. Check probe OK.\n"
            "Press Q to exit. Source holds the plain-text BASIC program.\n"
        )
    with ADFS.create_file(path, ADFS_E, title=name) as disk:
        (disk.root / f"$.{name}").write_bytes(program, filetype=0xFFB)
        (disk.root / "$.ReadMe").write_bytes(readme.encode("ascii"), filetype=0xFFF)
        (disk.root / "$.Source").write_bytes(source.encode("ascii"), filetype=0xFFF)
    with ADFS.from_file(path, read_only=True) as disk:
        entry = disk.root / f"$.{name}"
        if entry.read_bytes() != program or (entry.stat().load_address >> 8) & 0xFFF != 0xFFB:
            raise ValueError("BASIC file verification failed")
        if tokenise(detokenise(program, dialect=BASIC_V), dialect=BASIC_V) != program:
            raise ValueError("BASIC token round-trip failed")
        if (disk.root / "$.Source").read_bytes() != source.encode("ascii"):
            raise ValueError("Source verification failed")
        if path.stat().st_size != 819200:
            raise ValueError("Unexpected ADFS E image size")
        errors = disk.validate()
        if errors:
            raise ValueError(f"ADFS validation failed: {errors}")
        print(disk.title, path.stat().st_size, "bytes", len(program), "BASIC bytes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Build an Archie ARM3 test floppy")
    parser.add_argument("image", type=Path)
    parser.add_argument("--joystick", action="store_true", help="build JoyCheck instead of ARM3Check")
    args = parser.parse_args()
    build(args.image, args.joystick)
