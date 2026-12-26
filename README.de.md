<img src="assets/logo.svg" width="128" alt="Logo von TOTP-Import: ein Schlüssel, dessen Kopf das Eckquadrat eines QR-Codes ist">

# TOTP-Import

[English](README.md) | **Deutsch**

Liest die Export-QR-Codes aus Google Authenticator und speichert die Konten als verschlüsselte KeePass-Datenbank (`.kdbx`) für KeePassXC oder KeePass 2.x.

Die Oberfläche gibt es auf Deutsch, Englisch, Französisch, Spanisch und Italienisch. Sie richtet sich nach der Systemsprache, bei anderen Sprachen erscheint Englisch.

Die App läuft in der macOS-Sandbox ohne Netzwerkrecht, sie kann also nichts versenden.

## Installation

Benötigt macOS 14 oder neuer, Apple Silicon oder Intel (auf Intel bisher nicht getestet).

1. Unter [Releases](https://github.com/pickluxx/google-authenticator-to-keepassxc/releases/latest) die Datei `TOTP-Import-1.5.zip` laden und entpacken.
2. `TOTP-Import.app` in den Ordner „Programme“ ziehen und öffnen.
3. macOS blockiert den ersten Start, weil die App nicht von Apple beglaubigt ist. Die Meldung schließen, **nicht** in den Papierkorb legen.
4. Systemeinstellungen → Datenschutz & Sicherheit öffnen, nach unten scrollen und bei TOTP-Import auf „Dennoch öffnen“ klicken. Das ist nur einmal nötig.

Gib nur Apps frei, denen du vertraust. Der Quellcode liegt hier offen, und du kannst die App auch [selbst bauen](#selbst-bauen).

### Download prüfen (optional)

Beide Dateien des Releases in denselben Ordner laden und dort im Terminal ausführen:

```bash
shasum -a 256 -c TOTP-Import-1.5.zip.sha256
```

Die Prüfsumme zeigt, ob der Download vollständig angekommen ist. Sie liegt an derselben Stelle wie die App und beweist deshalb nicht, von wem sie stammt. Wer sichergehen will, prüft den Quellcode und [baut die App selbst](#selbst-bauen). Ausgabe bei Erfolg: `TOTP-Import-1.5.zip: OK`. Hat der Browser die ZIP-Datei automatisch entpackt, fehlt sie für die Prüfung.

## Benutzung

1. Google Authenticator: Menü → Konten übertragen → Konten exportieren.
2. `TOTP-Import.app` öffnen, „Kamera starten“ und die QR-Codes nacheinander in die Kamera halten. Alternativ Bilder der QR-Codes in das Feld ziehen.
3. Die angezeigten Codes mit dem Handy vergleichen.
4. „Für KeePass speichern …“, das eigene Programm wählen und ein Passwort für die Übergabedatei festlegen. „Passwort erzeugen“ erstellt ein sicheres, das sich kopieren lässt.
5. **Vorher eine Sicherungskopie der eigenen Datenbank anlegen.** Dann die Datei übernehmen:
   - **KeePassXC:** Die eigene Datenbank öffnen, im Menü „Datenbank“ das Zusammenführen aus einer Datenbank wählen (englisch: Database → Merge From Database) und die Übergabedatei angeben.
   - **KeePass 2.x (ab 2.47):** Die eigene Datenbank öffnen, File → Import, Format „KeePass KDBX (2.x)“ wählen und die Übergabedatei angeben. Codes liefert der Platzhalter `{TIMEOTP}`. Dieses Format ist noch nicht mit KeePass selbst getestet.

Die Konten liegen danach in der Gruppe „Google Authenticator“. Nur einmal übernehmen, sonst entstehen doppelte Einträge.

**TOTP in einen vorhandenen Eintrag übernehmen:** In TOTP-Import auf das Schlüsselsymbol klicken und das Secret in KeePassXC beim Eintrag unter „TOTP einrichten“ einfügen. Bei 8 Stellen oder SHA256/SHA512 dort auch die Einstellungen anpassen.

## Schutz in der App

- Kopierte Secrets und Passwörter bleiben auf diesem Mac. Die App löscht sie beim Beenden aus der Zwischenablage, Secrets spätestens nach 30 Sekunden, Passwörter nach 2 Minuten.
- Nach 5 Minuten ohne Nutzung entfernt die App alle eingelesenen Konten.
- Vorhandene Dateien überschreibt sie nie.
- Geschweifte Klammern in Kontonamen werden durch runde ersetzt, damit KeePass sie nicht als Platzhalter ausführt.

Sicherheitslücken bitte wie in [SECURITY.md](SECURITY.md#deutsch) beschrieben melden.

## Danach aufräumen

- Übergabedatei und Bilder der QR-Codes löschen, auch aus dem Papierkorb. Wer die Bilder hat, kann deine Codes erzeugen.
- Google Authenticator erst leeren, wenn die Codes in KeePassXC stimmen.

## Grenzen

Zählerbasierte Konten (HOTP) und MD5 werden nicht unterstützt. Die App zeigt sie an, exportiert sie aber nicht.

## Selbst bauen

Benötigt nur die Xcode Command Line Tools (`xcode-select --install`). Im Projektordner ausführen:

```bash
./build.sh
```

## Tests

```bash
python3 Tests/test.py
```

Der Test prüft, ob alle Übersetzungen vollständig sind, nutzt erfundene Konten und entschlüsselt die erzeugte Datei unabhängig vom Swift-Code. Das Zusammenführen wurde von Hand mit KeePassXC 2.7.12 unter macOS 27.2.1 (Apple Silicon) geprüft, automatisiert getestet ist es nicht.

## Übersetzungen

Die Texte liegen in `Resources/<Sprache>.lproj/Localizable.strings`. Korrekturen sind willkommen, besonders für Französisch, Spanisch und Italienisch: Diese Übersetzungen hat noch niemand mit dieser Muttersprache geprüft.

## Lizenz

[MIT](LICENSE). Dieses Projekt steht in keiner Verbindung zu Google oder KeePassXC.
