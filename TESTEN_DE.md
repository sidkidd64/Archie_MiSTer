# Archie ARM3 – erster experimenteller Core

Referenz: A3000 mit ARM3-Upgrade (25 MHz CPU, 8 MHz Speichertakt).

## Vor dem Test auf dem MiSTer
- Den bisherigen Archie-Core behalten. Der separate ARM3-Build verwendet
  seine eigene RBF-Datei; Umschaltung im OSD ist noch nicht implementiert.
- CMOS-Datei sowie wichtige ADF/HDF-Dateien sichern. Den Prototyp zuerst
  mit entbehrlichen Kopien der Disk-Images testen.
- Den bereits vorhandenen RISC-OS-ROM im Archie-Verzeichnis verwenden.
  (Das Quellpaket enthält keinen RISC-OS-ROM.)
- Falls sich der Prototyp aufhängt, den MiSTer neu starten und wieder den
  bisherigen Archie-Core laden.

## Tests auf der Hardware
1. Ist der normale RISC-OS-Desktop erreichbar? Funktionieren Tastatur,
   Maus, Grafik, Ton, Floppy und IDE?
2. In einem RISC OS mit ARM3Support (z. B. 3.10/3.11) in der Kommandozeile
   die Befehle `*Cache`, `*Cache Off` und `*Cache On` ausführen.
3. Bleibt das System auch bei wiederholtem Umschalten stabil?
4. Ein bekanntes Spiel/Programm mit und ohne Cache ausprobieren.
5. Möglichst ROM-Version, verwendete Geräte und Fehlerbilder notieren;
   zum Vergleich dasselbe Programm im bisherigen Archie-Core starten.

Der Entwurf ist **experimentell**: Er implementiert die 4-KiB-Cache-
Geometrie und die ARM3-kompatible Cache-Steuerung. Die CPU-/Speichertakte
sind Clock-Enable-Raten im bestehenden 42-MHz-Systemtakt. Das historische
N-/S-Zyklus- und Resynchronisationstiming des echten ARM3/MEMC ist noch
nicht exakt nachgebildet. Erst die Tests und Benchmarks auf echter
MiSTer-Hardware können die Kompatibilität und Leistung belegen.

Technische Details, Simulation und Build: [sim/arm3/README.md](sim/arm3/README.md).
