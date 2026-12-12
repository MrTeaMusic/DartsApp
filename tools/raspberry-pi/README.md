# Raspberry Pi 5 „morphlab“ einrichten

Ein Skript richtet den Pi als Dart-Rechner ein: Autodarts Desktop (Wurferkennung),
DartLab im Vollbild und Autodarts Play im Browser, dazu Firewall (nur Heimnetz),
automatische Updates und Desktop-Symbole.

## Vorher (am PC, Raspberry Pi Imager)

1. **Raspberry Pi OS (64-bit)** mit Desktop wählen (nicht „Lite“).
2. Unter „Einstellungen bearbeiten“: Hostname `morphlab`, Benutzer + Passwort,
   WLAN (Name, Passwort, Land DE), SSH an (Passwort).
3. Karte schreiben, in den Pi, Kameras direkt an den Pi, starten.

## Auf dem Pi (Terminal)

```bash
curl -fsSL https://raw.githubusercontent.com/MrTeaMusic/DartsApp/main/tools/raspberry-pi/morphlab-setup.sh -o morphlab-setup.sh
bash morphlab-setup.sh
sudo reboot
```

Optionen: `--no-kiosk` (DartLab nicht automatisch starten), `--uninstall`
(DartLab-Teile entfernen, Daten bleiben). Ein zweiter Lauf repariert/aktualisiert.

## Was das Skript macht

| Bereich | Was |
| --- | --- |
| System | `apt full-upgrade`, Hostname `morphlab`, Desktop-Autologin, Bildschirm bleibt an |
| Abschottung | `ufw`: eingehend alles zu, nur aus privaten Netzen (Heimnetz) SSH 22, Autodarts 3180, mDNS. SSH ohne root-Login, 3 Versuche. Automatische Sicherheitsupdates (`unattended-upgrades`) |
| Autodarts | offizieller Installer `curl -fsSL https://autodarts.sh \| bash -s -- --desktop` (AppImage, aktualisiert sich selbst). Board-ID/API-Key/Kalibrierung macht man in Autodarts Desktop selbst |
| DartLab | neuestes Release `DartLab-linux-arm64.tar.gz` nach `~/dartlab`, Befehl `dartlab-update`, Update bei jedem Start, Dart-Quelle beim ersten Mal auf Autodarts lokal |
| Desktop | Symbole + Startmenü: Autodarts Desktop, DartLab, Autodarts Play (Chromium-App-Fenster) |
| Autostart | Autodarts Desktop; DartLab im Vollbild, sobald Port 3180 antwortet (Esc/F11 = Vollbild aus) |
| Grafik | DartLab läuft auf dem Pi 5 über X11 (`GDK_BACKEND=x11`), weil unter Wayland kein OpenGL-Kontext entsteht (auf echtem Pi 5 geprüft, 2026-12-12) |

Protokolle: `~/morphlab-setup.log`, `~/.cache/dartlab-start.log`.

## Stand der Prüfung

Getestet in der Cloud: Syntax, `dartlab-update` lädt und entpackt das echte
arm64-Release. **Noch nicht auf einem echten Pi gelaufen**: Firewall, Autostart
unter labwc, Desktop-Symbole, Autodarts Desktop als AppImage auf dem Pi,
DartLab-Grafik/Vollbild.
