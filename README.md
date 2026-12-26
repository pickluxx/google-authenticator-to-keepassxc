# TOTP-Import

Liest die Export-QR-Codes aus Google Authenticator und speichert die Konten als verschlüsselte KeePass-Datenbank (`.kdbx`), die sich in KeePassXC zusammenführen lässt.

Die App läuft in der macOS-Sandbox ohne Netzwerkrecht, sie kann also nichts versenden.

## Installation

Benötigt macOS 14 oder neuer und die Xcode Command Line Tools. Im Projektordner ausführen:

```bash
./build.sh
```

Danach liegt `TOTP-Import.app` im Projektordner und kann nach „Programme“ verschoben werden.

## Benutzung

1. Google Authenticator: Menü → Konten übertragen → Konten exportieren.
2. `TOTP-Import.app` öffnen, „Kamera starten“ und die QR-Codes nacheinander in die Kamera halten. Alternativ Bilder der QR-Codes in das Feld ziehen.
3. Die angezeigten Codes mit dem Handy vergleichen.
4. „Für KeePassXC speichern …“ und ein Passwort für die Übergabedatei festlegen.
5. **Vorher eine Sicherungskopie der eigenen Datenbank anlegen.** Dann in KeePassXC die eigene Datenbank öffnen, im Menü „Datenbank“ das Zusammenführen aus einer Datenbank wählen (englisch: Database → Merge From Database) und die Übergabedatei angeben.

Die Konten liegen danach in der Gruppe „Google Authenticator“. Nur einmal zusammenführen, sonst entstehen doppelte Einträge.

**TOTP in einen vorhandenen Eintrag übernehmen:** In TOTP-Import auf das Schlüsselsymbol klicken und das Secret in KeePassXC beim Eintrag unter „TOTP einrichten“ einfügen. Bei 8 Stellen oder SHA256/SHA512 dort auch die Einstellungen anpassen.

## Danach aufräumen

- Übergabedatei und Bilder der QR-Codes löschen, auch aus dem Papierkorb. Wer die Bilder hat, kann deine Codes erzeugen.
- Google Authenticator erst leeren, wenn die Codes in KeePassXC stimmen.

## Grenzen

Zählerbasierte Konten (HOTP) und MD5 unterstützt KeePassXC nicht. Die App zeigt sie an, exportiert sie aber nicht.

## Tests

```bash
python3 Tests/test.py
```

Der Test nutzt erfundene Konten und entschlüsselt die erzeugte Datei unabhängig vom Swift-Code. Das Zusammenführen in KeePassXC selbst ist nicht automatisiert getestet.

## Lizenz

[MIT](LICENSE). Dieses Projekt steht in keiner Verbindung zu Google oder KeePassXC.
