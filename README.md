# MacCommander

Kostenloser Zwei-Fenster-Dateimanager für macOS – bunt, übersichtlich und mit der Tastatur bedienbar.
Verbindet sich auch mit FTP-, SFTP- und Netzwerk-Servern, zum Beispiel mit dem eigenen 3D-Drucker.

## Herunterladen
**[MacCommander.dmg herunterladen](https://github.com/PcManny/MacCommander/releases/latest/download/MacCommander.dmg)**
– öffnen und MacCommander in den Ordner „Programme“ ziehen.
Die App ist mit einer Developer ID signiert und von Apple beglaubigt (notarisiert) und startet ohne Warnung.

Voraussetzung: macOS 14 (Sonoma) oder neuer, Apple-Chip oder Intel.

## Funktionen
- Zwei Seiten mit Tabs, Pfadzeile, Filter und Laufwerksmenü (⇥ wechselt die Seite)
- Schnellleiste je Seite: Macintosh HD, Daten, Netzwerk, Benutzer, Schreibtisch, Dokumente, Downloads, Programme, iCloud Drive, Papierkorb
- Ansichten: Liste, Kurz, Symbole (mit Vorschaubildern)
- F-Tasten: F2 Umbenennen · F3 Ansehen · F4 Bearbeiten · F5 Kopieren · F6 Verschieben · F7 Neuer Ordner · F8 Löschen
- ⏎ öffnen, ⌫ hoch, ⌘I Informationen, ⌘U Seiten tauschen
- Leertaste öffnet die Vorschau, mit den Pfeiltasten blätterst du weiter, Leertaste schließt sie wieder
- Versteckte Dateien ein-/ausblenden, Auswahl verstecken
- Rechtsklick auf Dateien: Kopieren, Einsetzen, Drucken (auch ⌘P), Teilen (AirDrop, Nachrichten …), per E-Mail senden
- Symbolleiste anpassen: Rechtsklick auf die Leiste, Symbole verschieben, entfernen und hinzufügen
- Ordner mit Finder-Tag erscheinen farbig, Einfärben per Rechtsklick → „Farbe (Tag)“
- Drag & Drop, ZIP erstellen, Terminal hier öffnen, Pfad kopieren
- **Verbindungen (⌘K):** FTP, FTPS (explizit und implizit), SFTP (SSH), SMB, WebDAV
  - Vorlagen für 3D-Drucker: Bambu Lab (FTPS, Port 990) und Klipper/Raspberry Pi (SFTP)
  - Passwort wahlweise im Schlüsselbund speichern oder jedes Mal neu eingeben
  - Dateien auf dem Server direkt bearbeiten – beim Sichern wird hochgeladen

## Hinweise
- **Papierkorb:** Dafür braucht MacCommander den Festplattenvollzugriff. Die App öffnet beim ersten Mal die passende Einstellung – dort nur den Schalter bei MacCommander einschalten.
- **FTPS (z. B. Bambu-Lab-Drucker)** benötigt Python 3. Fehlt es, zeigt das Verbindungsfenster einen Knopf „Python installieren“ (Apples kostenlose Befehlszeilenwerkzeuge) oder den Link zu [python.org](https://www.python.org/downloads/macos/). FTP, SFTP, SMB und WebDAV funktionieren ohne Zusatz.

## Vorschläge und Fehler
Gern über [Issues](https://github.com/PcManny/MacCommander/issues) melden.

## Selbst bauen
```bash
./build.sh            # build/MacCommander.app
./build.sh --public   # zusätzlich beglaubigt, ZIP + DMG
```
Benötigt Xcode. Das App-Symbol entsteht mit `swift Tools/make_icon.swift Resources`.

---

**English:** MacCommander is a free, colorful dual-pane file manager for macOS 14+ with FTP/FTPS/SFTP/SMB/WebDAV
connections (including presets for Bambu Lab and Klipper 3D printers). The interface is in German.
[Download the DMG](https://github.com/PcManny/MacCommander/releases/latest/download/MacCommander.dmg). MIT license.
