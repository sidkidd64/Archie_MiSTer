# Archie ARM3 – TEST10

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

## TEST10 auf dem MiSTer

1. TEST9 als Vergleichsversion behalten. Den Workflow
   [Build experimental Archie ARM3](https://github.com/sidkidd64/Archie_MiSTer/actions/workflows/arm3-build.yml)
   auf `master` mit aktiver Timing-Optimierung starten. Er holt beim Start
   den aktuellen Stand von `arm3-experimental`. Revision und Timing im
   Bericht prüfen. Die RBF aus dem Artefakt `Archie_ARM3-experimental`
   als `Archie_ARM3_TEST10.rbf` neben TEST9 ablegen.
2. Für beide Gamepads in MiSTer die Tasten **Fire** und **Fire 2** belegen.
   Die vorhandenen Acorn-Anschlüsse, RTFM und The Serial Port sind im
   ARM3-Build gleichzeitig aktiv. Die Auswahl erfolgt im Spiel.
3. Unter RISC OS 3.1 die [JoyCheck-Diskette](sim/arm3/bench/README.md#test10-joystick-monitor)
   in Floppy 0 einlegen und **JoyCheck** doppelklicken. Vorher Drucker-
   und Joysticktreiber deaktivieren. Die Anzeige sollte im Leerlauf
   waagerechte Striche und bei „Serial Port probe“ den Wert **OK** zeigen.
4. Beide Pads einzeln und gemeinsam testen. Auf allen drei Zeilen sollen
   die Richtungen, Diagonalen und die erste Feuertaste übereinstimmen.
   Die zweite Taste erscheint nur bei **Serial Pt**. Mit **Q** beenden.
5. Als Spieltest eignen sich **Enter the Realm** für RTFM und **BlowPipe**
   für The Serial Port. **Fine Racer** prüft gezielt RTFM-Port 2.
   Auf dem Marktbildschirm R und danach Feuer auf Pad 2 drücken.
   Spiele ohne Joysticktreiber oder Tastaturumleitung testen, wenn sie
   das Interface direkt unterstützen.
6. Zum Vergleich mit TEST9 die Bildschirmmodi 25, 27 und 28 durchschalten,
   Cannon Fodder und [ARM3Check](sim/arm3/bench/README.md) mit denselben
   Einstellungen testen. Der CPU- und Videoschaltkreis bleibt unverändert.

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
