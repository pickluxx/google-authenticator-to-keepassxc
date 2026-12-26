<img src="assets/logo.svg" width="128" alt="TOTP-Import logo: a key whose head is the corner square of a QR code">

# TOTP-Import

**English** | [Deutsch](README.de.md)

Reads the export QR codes from Google Authenticator and saves the accounts as an encrypted KeePass database (`.kdbx`) for KeePassXC or KeePass 2.x.

The interface is available in English, German, French, Spanish and Italian. It follows your system language and falls back to English.

The app runs in the macOS sandbox without network permission, so it cannot send anything.

## Installation

Requires macOS 14 or later, Apple silicon or Intel (not yet tested on Intel).

1. Download `TOTP-Import-1.5.zip` from [Releases](https://github.com/pickluxx/google-authenticator-to-keepassxc/releases/latest) and unzip it.
2. Drag `TOTP-Import.app` into the Applications folder and open it.
3. macOS blocks the first launch because the app is not notarized by Apple. Close the message. Do **not** move the app to the Trash.
4. Open System Settings → Privacy & Security, scroll down and click “Open Anyway” next to TOTP-Import. You only need to do this once.

Only allow apps you trust. The source code is available here, and you can also [build the app yourself](#build-it-yourself).

### Verify the download (optional)

Download both files of the release into the same folder and run this there in Terminal:

```bash
shasum -a 256 -c TOTP-Import-1.5.zip.sha256
```

The checksum shows whether the download arrived intact. It is stored in the same place as the app, so it does not prove who created it. To be certain, review the source code and [build the app yourself](#build-it-yourself). Output on success: `TOTP-Import-1.5.zip: OK`. If your browser unzipped the file automatically, the ZIP needed for this check is missing.

## Usage

1. Google Authenticator: Menu → Transfer accounts → Export accounts.
2. Open `TOTP-Import.app`, click “Start camera” and show the QR codes to the camera one after the other. Alternatively, drag images of the QR codes into the box.
3. Compare the displayed codes with your phone.
4. Click “Save for KeePass…”, choose your app and set a password for the transfer file. “Generate password” creates a secure one that you can copy.
5. **Back up your own database first.** Then import the file:
   - **KeePassXC:** Open your database, choose Database → Merge From Database and select the transfer file.
   - **KeePass 2.x (2.47 or later):** Open your database, choose File → Import, select the format “KeePass KDBX (2.x)” and then the transfer file. The `{TIMEOTP}` placeholder generates the codes. This format has not yet been tested with KeePass itself.

The accounts are then in the group “Google Authenticator”. Import the file only once, otherwise you get duplicate entries.

**Adding a TOTP to an existing entry:** Click the key icon in TOTP-Import and paste the secret into the entry's TOTP setup in KeePassXC. For 8 digits or SHA256/SHA512, adjust the settings there as well.

## Protection in the app

- Copied secrets and passwords stay on this Mac. The app removes them from the clipboard when you quit, secrets after 30 seconds and passwords after 2 minutes at the latest.
- After 5 minutes of inactivity, the app removes all scanned accounts.
- It never overwrites existing files.
- Curly braces in account names are replaced with round ones so that KeePass does not run them as placeholders.

Please report vulnerabilities as described in [SECURITY.md](SECURITY.md).

## Clean up afterwards

- Delete the transfer file and any images of the QR codes, including from the Trash. Anyone who has the images can generate your codes.
- Only clear Google Authenticator once the codes in KeePassXC are correct.

## Limitations

Counter-based accounts (HOTP) and MD5 are not supported. The app shows them but does not export them.

## Build it yourself

Requires only the Xcode Command Line Tools (`xcode-select --install`). Run this in the project folder:

```bash
./build.sh
```

## Tests

```bash
python3 Tests/test.py
```

The test checks that all translations are complete, uses made-up accounts and decrypts the generated file independently of the Swift code. Merging was checked by hand with KeePassXC 2.7.12 on macOS 27.2.1 (Apple silicon); it is not covered by automated tests.

## Translations

The texts are in `Resources/<language>.lproj/Localizable.strings`. The keys are the German texts from the source code. Corrections are welcome, especially for French, Spanish and Italian, which have not yet been reviewed by native speakers.

## License

[MIT](LICENSE). This project is not affiliated with Google or KeePassXC.
