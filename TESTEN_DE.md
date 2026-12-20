# Archie ARM3 – TEST9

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

## Vergleich mit TEST8

1. TEST8 als Rückfallversion behalten. Für TEST9 den Workflow
   [Build experimental Archie ARM3](https://github.com/sidkidd64/Archie_MiSTer/actions/workflows/arm3-build.yml)
   auf `master` mit aktiver Timing-Optimierung starten. Er holt
   `arm3-experimental` beim Start. Im Bericht die Quellrevision und
   das Timing prüfen. Die RBF aus dem Artefakt `Archie_ARM3-experimental`
   als `Archie_ARM3_TEST9.rbf` neben TEST8 ablegen.
2. Mit `*Cache On` die Modi 25, 27 und 28 mehrmals wechseln.
   Auf verschobene Zeilen, flackernde Pixel und den Mauszeiger achten.
   Cannon Fodder mit derselben Spielszene und Lautstärke vergleichen.
3. [ARM3Check](sim/arm3/bench/README.md) mit `*Cache Off` in Mode 25 und
   Mode 27 ausführen. Für jeden Lauf die Zeiten und MIPS aller drei
   Zeilen notieren. Danach mit `*Cache On` gegenprüfen. Die Simulation
   erwartet einen größeren Unterschied zwischen den Modi als bei TEST8.
   Der Test mit deaktiviertem Cache kann in Mode 28 deutlich länger dauern.

## Weitere Tests auf der Hardware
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
