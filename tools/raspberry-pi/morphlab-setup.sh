#!/usr/bin/env bash
# morphlab-setup.sh: richtet einen Raspberry Pi 5 als Dart-Rechner ein.
#
#   * System aktualisieren, Hostname "morphlab", Desktop-Autologin,
#     Bildschirm bleibt an
#   * Abschottung: Firewall (nur Heimnetz darf rein), SSH nur im Heimnetz,
#     automatische Sicherheitsupdates
#   * Autodarts Desktop (offizieller Installer, aktualisiert sich selbst)
#   * DartLab (neuestes Release von GitHub, Update bei jedem Start)
#   * Desktop-Symbole: Autodarts Desktop, DartLab, Autodarts Play (Browser)
#   * Autostart: Autodarts Desktop, danach DartLab im Vollbild
#
# Aufruf auf dem Pi (als normaler Benutzer, nicht mit sudo):
#   bash morphlab-setup.sh            einrichten bzw. reparieren/aktualisieren
#   bash morphlab-setup.sh --no-kiosk DartLab nicht automatisch starten
#   bash morphlab-setup.sh --uninstall DartLab-Teile wieder entfernen
#
# Mehrfach ausführbar: ein zweiter Lauf repariert und legt nichts doppelt an.
# Board-ID, API-Key und Kalibrierung macht das Skript NICHT, das passiert in
# Autodarts Desktop von Hand.
set -euo pipefail

HOSTNAME_WANTED="morphlab"
REPO="MrTeaMusic/DartsApp"
ASSET="DartLab-linux-arm64.tar.gz"
PLAY_URL="https://play.autodarts.io"

BIN="$HOME/.local/bin"
APPS="$HOME/.local/share/applications"
AUTOSTART="$HOME/.config/autostart"
DARTLAB_DIR="$HOME/dartlab"
DARTLAB_DATA="$HOME/.local/share/de.dartlab.dartlab"
ICONS="$HOME/.local/share/icons/morphlab"
LOG="$HOME/morphlab-setup.log"

KIOSK=1
MODE=install
for arg in "$@"; do
  case "$arg" in
    --no-kiosk) KIOSK=0 ;;
    --uninstall) MODE=uninstall ;;
    -h|--help) sed -n 2,20p "$0"; exit 0 ;;
    *) echo "Unbekannte Option: $arg (siehe --help)"; exit 1 ;;
  esac
done

exec > >(tee -a "$LOG") 2>&1
echo
echo "=== morphlab-setup $(date '+%Y-%m-%d %H:%M:%S') ==="

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
ok()   { printf '    \033[32mOK\033[0m %s\n' "$*"; }
warn() { printf '    \033[33mACHTUNG\033[0m %s\n' "$*"; }
die()  { printf '\n\033[1;31mABBRUCH:\033[0m %s\n' "$*"; exit 1; }

desktop_dir() { xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop"; }

# ---------------------------------------------------------------- Deinstallation
if [[ $MODE == uninstall ]]; then
  say "Entferne DartLab-Teile (Daten in $DARTLAB_DATA bleiben erhalten)"
  rm -rf "$DARTLAB_DIR" "$DARTLAB_DIR.old" "$ICONS"
  rm -f "$BIN/dartlab-update" "$BIN/dartlab-start" "$BIN/morphlab-wait-autodarts"
  rm -f "$APPS/dartlab.desktop" "$APPS/autodarts-play.desktop"
  rm -f "$AUTOSTART/dartlab.desktop" "$AUTOSTART/autodarts-desktop.desktop"
  d=$(desktop_dir)
  rm -f "$d/dartlab.desktop" "$d/autodarts-play.desktop" "$d/autodarts-desktop.desktop"
  ok "erledigt. Autodarts selbst entfernst du mit: curl -fsSL https://autodarts.sh | bash -s -- --uninstall"
  ok "Firewall/SSH-Einstellungen bleiben, wie sie sind."
  exit 0
fi

# ---------------------------------------------------------------- Vorab prüfen
say "Prüfe das System"
[[ $EUID -ne 0 ]] || die "Bitte NICHT mit sudo/als root starten, sondern als dein normaler Benutzer."
[[ $(uname -m) == aarch64 ]] || die "Kein 64-Bit-System ($(uname -m)). Bitte Raspberry Pi OS (64-bit) installieren."
model=$(tr -d '\0' </proc/device-tree/model 2>/dev/null || echo unbekannt)
case "$model" in
  *"Raspberry Pi 5"*) ok "$model" ;;
  *"Raspberry Pi 4"*) warn "$model: geht, ist aber für Autodarts + DartLab knapp." ;;
  *) warn "Unbekanntes Gerät: $model" ;;
esac
[[ -r /etc/os-release ]] && . /etc/os-release && ok "${PRETTY_NAME:-unbekanntes System}"
if ! ls /usr/share/wayland-sessions/*.desktop /usr/share/xsessions/*.desktop >/dev/null 2>&1; then
  die "Kein Desktop gefunden. Bitte 'Raspberry Pi OS (64-bit)' MIT Desktop installieren, nicht die Lite-Version."
fi
ok "Desktop vorhanden"
command -v sudo >/dev/null || die "sudo fehlt."
curl -fsS --max-time 15 -o /dev/null https://api.github.com || die "Keine Internetverbindung (GitHub nicht erreichbar)."
ok "Internet"
mem_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
ok "Arbeitsspeicher: ${mem_mb} MB"
root_dev=$(findmnt -no SOURCE / || true)
[[ $root_dev == /dev/mmcblk* ]] && warn "System läuft von der SD-Karte. Geht, eine SSD wäre schneller und hält länger."

echo
echo "Für Systemeinstellungen fragt das Skript jetzt einmal nach deinem Passwort."
sudo -v

# ---------------------------------------------------------------- System
say "System aktualisieren (kann beim ersten Mal 5 bis 15 Minuten dauern)"
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get -y full-upgrade
ok "aktuell"

say "Pakete installieren"
pkgs=(curl tar ca-certificates ufw unattended-upgrades xdg-user-dirs
      libgtk-3-0 gstreamer1.0-plugins-base gstreamer1.0-plugins-good)
# AppImage (Autodarts Desktop) braucht FUSE 2. Name je nach Debian-Version.
if apt-cache show libfuse2t64 >/dev/null 2>&1; then pkgs+=(libfuse2t64); else pkgs+=(libfuse2); fi
# Browser für Autodarts Play (auf Pi OS meist schon da).
if ! command -v chromium >/dev/null && ! command -v chromium-browser >/dev/null; then
  if apt-cache show chromium >/dev/null 2>&1; then pkgs+=(chromium); else pkgs+=(chromium-browser); fi
fi
sudo DEBIAN_FRONTEND=noninteractive apt-get -y install "${pkgs[@]}"
ok "${pkgs[*]}"
xdg-user-dirs-update || true

say "Hostname, Autologin, Bildschirm"
if command -v raspi-config >/dev/null; then
  if [[ $(hostname) != "$HOSTNAME_WANTED" ]]; then
    sudo raspi-config nonint do_hostname "$HOSTNAME_WANTED"
    ok "Hostname $HOSTNAME_WANTED (gilt nach dem Neustart, dann erreichbar als $HOSTNAME_WANTED.local)"
  else
    ok "Hostname ist schon $HOSTNAME_WANTED"
  fi
  sudo raspi-config nonint do_boot_behaviour B4 && ok "Desktop startet ohne Anmeldung"
  sudo raspi-config nonint do_blanking 1 && ok "Bildschirm schaltet sich nicht ab"
else
  warn "raspi-config fehlt (kein Raspberry Pi OS?). Hostname/Autologin bitte von Hand setzen."
fi

# ---------------------------------------------------------------- Abschottung
say "Abschottung: nur dein Heimnetz darf auf den Pi"
# Private Adressbereiche = Heimnetz. Aus dem Internet kommt so nichts rein,
# selbst wenn am Router versehentlich ein Port freigegeben wäre.
LAN4=(192.168.0.0/16 10.0.0.0/8 172.16.0.0/12)
sudo ufw --force reset >/dev/null
sudo ufw default deny incoming >/dev/null
sudo ufw default allow outgoing >/dev/null
for net in "${LAN4[@]}"; do
  sudo ufw allow from "$net" to any port 22 proto tcp comment 'SSH nur Heimnetz' >/dev/null
  sudo ufw allow from "$net" to any port 3180 proto tcp comment 'Autodarts Board-Seite nur Heimnetz' >/dev/null
  sudo ufw allow from "$net" to any port 5353 proto udp comment 'mDNS (morphlab.local)' >/dev/null
done
sudo ufw allow from fe80::/10 to any port 5353 proto udp comment 'mDNS IPv6' >/dev/null
sudo ufw --force enable >/dev/null
sudo systemctl enable ufw >/dev/null 2>&1 || true
ok "Firewall an: eingehend alles zu, außer SSH (22), Autodarts (3180) und mDNS aus dem Heimnetz"
ok "DartLab-Ports (3190/3191) sind von außen zu; auf dem Pi selbst funktionieren sie weiter"

# SSH: an, aber nur aus dem Heimnetz (Firewall), kein root, wenige Versuche.
sudo install -d -m 755 /etc/ssh/sshd_config.d
sudo tee /etc/ssh/sshd_config.d/10-morphlab.conf >/dev/null <<'EOF'
# morphlab-setup: SSH abgesichert (Zugriff von außen sperrt zusätzlich ufw)
PermitRootLogin no
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
EOF
if command -v raspi-config >/dev/null; then sudo raspi-config nonint do_ssh 0; fi
sudo systemctl restart ssh 2>/dev/null || sudo systemctl restart sshd 2>/dev/null || true
ok "SSH an (nur Heimnetz, kein root-Login)"

# Automatische Sicherheitsupdates fürs System.
sudo tee /etc/apt/apt.conf.d/20auto-upgrades >/dev/null <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
ok "automatische Sicherheitsupdates an"

# ---------------------------------------------------------------- Autodarts
say "Autodarts Desktop (offizieller Installer von autodarts.sh)"
if [[ -x "$BIN/autodarts-desktop.AppImage" ]]; then
  ok "schon installiert (aktualisiert sich selbst)"
else
  curl -fsSL https://autodarts.sh | bash -s -- --desktop
  [[ -x "$BIN/autodarts-desktop.AppImage" ]] || die "Autodarts Desktop wurde nicht gefunden ($BIN/autodarts-desktop.AppImage)."
  ok "installiert"
fi
# Kamerazugriff
if ! id -nG | grep -qw video; then sudo usermod -aG video "$USER"; ok "Benutzer in Gruppe video (gilt nach Neustart)"; fi

# ---------------------------------------------------------------- DartLab
say "DartLab"
mkdir -p "$BIN" "$APPS" "$AUTOSTART" "$ICONS"

# dartlab-update: holt das neueste Release, tauscht ~/dartlab aus, Daten bleiben.
cat >"$BIN/dartlab-update" <<EOF
#!/usr/bin/env bash
# Aktualisiert DartLab auf das neueste Release. Daten bleiben unberührt
# (liegen in $DARTLAB_DATA). Option --quiet: nur Fehler ausgeben.
set -euo pipefail
REPO="$REPO"; ASSET="$ASSET"; DIR="$DARTLAB_DIR"
q=0; [[ \${1:-} == --quiet ]] && q=1
log() { [[ \$q == 1 ]] || echo "\$*"; }
if pgrep -x dartlab >/dev/null; then echo "DartLab läuft gerade. Bitte erst schließen."; exit 1; fi
json=\$(curl -fsSL --max-time 20 "https://api.github.com/repos/\$REPO/releases/latest")
tag=\$(printf '%s' "\$json" | grep -m1 '"tag_name"' | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/')
url=\$(printf '%s' "\$json" | grep '"browser_download_url"' | grep "/\$ASSET\"" | head -1 | sed -E 's/.*"(https:[^"]+)".*/\1/')
[[ -n \$tag && -n \$url ]] || { echo "Kein Linux-arm64-Paket im neuesten Release gefunden."; exit 1; }
have=\$(cat "\$DIR/.release-tag" 2>/dev/null || true)
if [[ \$have == "\$tag" && -x \$DIR/dartlab ]]; then log "DartLab \$tag ist aktuell."; exit 0; fi
log "Lade DartLab \$tag ..."
tmp=\$(mktemp -d); trap 'rm -rf "\$tmp"' EXIT
curl -fsSL --max-time 300 -o "\$tmp/d.tar.gz" "\$url"
tar -xzf "\$tmp/d.tar.gz" -C "\$tmp"
[[ -x \$tmp/dartlab/dartlab ]] || { echo "Paket kaputt (dartlab/dartlab fehlt)."; exit 1; }
echo "\$tag" >"\$tmp/dartlab/.release-tag"
rm -rf "\$DIR.old"
[[ -d \$DIR ]] && mv "\$DIR" "\$DIR.old"
mv "\$tmp/dartlab" "\$DIR"
rm -rf "\$DIR.old"
log "DartLab \$tag installiert."
EOF
chmod +x "$BIN/dartlab-update"

# Wartet, bis Autodarts auf Port 3180 antwortet (höchstens N Sekunden).
cat >"$BIN/morphlab-wait-autodarts" <<'EOF'
#!/usr/bin/env bash
max=${1:-90}
for ((i = 0; i < max; i++)); do
  curl -fs --max-time 2 -o /dev/null http://127.0.0.1:3180/ && exit 0
  sleep 1
done
exit 1
EOF
chmod +x "$BIN/morphlab-wait-autodarts"

# dartlab-start: beim Hochfahren aktualisieren, auf Autodarts warten, starten.
cat >"$BIN/dartlab-start" <<EOF
#!/usr/bin/env bash
# Startet DartLab im Vollbild. Vorher: Update (wenn online) und warten,
# bis Autodarts läuft. Esc oder F11 verlässt das Vollbild.
log="\$HOME/.cache/dartlab-start.log"; mkdir -p "\${log%/*}"
{
  echo "--- \$(date '+%F %T')"
  for i in \$(seq 1 20); do curl -fs --max-time 3 -o /dev/null https://api.github.com && break; sleep 1; done
  timeout 180 "$BIN/dartlab-update" --quiet || echo "Update übersprungen."
  "$BIN/morphlab-wait-autodarts" 90 || echo "Autodarts antwortet nicht auf 3180, starte DartLab trotzdem."
} >>"\$log" 2>&1
# Auf dem Pi 5 scheitert der OpenGL-Kontext unter Wayland ("No available
# configurations for the given pixel format"), über XWayland (X11) läuft
# DartLab. Auf Bens Pi 5 am 2026-12-12 so geprüft.
export GDK_BACKEND=x11
exec "$DARTLAB_DIR/dartlab" --fullscreen
EOF
chmod +x "$BIN/dartlab-start"

if pgrep -x dartlab >/dev/null; then
  warn "DartLab läuft gerade, Update übersprungen (passiert beim nächsten Start)."
else
  "$BIN/dartlab-update"
fi
[[ -x "$DARTLAB_DIR/dartlab" ]] || die "DartLab fehlt in $DARTLAB_DIR."
ok "DartLab in $DARTLAB_DIR ($(cat "$DARTLAB_DIR/.release-tag"))"

# Erste Einrichtung: Dart-Quelle = Autodarts auf diesem Pi. Bestehende
# Einstellungen werden nie überschrieben.
if [[ ! -e "$DARTLAB_DATA/shared_preferences.json" ]]; then
  mkdir -p "$DARTLAB_DATA"
  cat >"$DARTLAB_DATA/shared_preferences.json" <<'EOF'
{"flutter.settings.sourceKind":"autodartsLocal","flutter.settings.autodartsHost":"127.0.0.1","flutter.settings.autodartsPort":3180}
EOF
  ok "Dart-Quelle vorbelegt: Autodarts lokal (127.0.0.1:3180)"
else
  ok "bestehende DartLab-Einstellungen bleiben, wie sie sind"
fi

# ---------------------------------------------------------------- Symbole
say "Startmenü, Desktop-Symbole und Autostart"
cp "$DARTLAB_DIR/data/dartlab.png" "$ICONS/dartlab.png"

# Autodarts Play als eigenes Browserfenster.
browser=$(command -v chromium || command -v chromium-browser || true)
# Einfaches Symbol für Autodarts Play (Zielscheibe), ohne fremde Logos.
cat >"$ICONS/autodarts-play.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">
<circle cx="32" cy="32" r="30" fill="#1b1f24"/><circle cx="32" cy="32" r="22" fill="#2e7d32"/>
<circle cx="32" cy="32" r="14" fill="#f5f5f5"/><circle cx="32" cy="32" r="6" fill="#c62828"/>
<path d="M44 20 54 10M50 10h4v4" stroke="#fff" stroke-width="3" fill="none" stroke-linecap="round"/></svg>
EOF

cat >"$APPS/dartlab.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=DartLab
Comment=Darts-Training mit Autodarts
Exec=env GDK_BACKEND=x11 $DARTLAB_DIR/dartlab
Icon=$ICONS/dartlab.png
Terminal=false
Categories=Game;SportsGame;
StartupWMClass=de.dartlab.dartlab
EOF

cat >"$APPS/autodarts-play.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Autodarts Play
Comment=play.autodarts.io im eigenen Fenster
Exec=${browser:-x-www-browser} --app=$PLAY_URL --start-maximized
Icon=$ICONS/autodarts-play.svg
Terminal=false
Categories=Game;Network;
EOF

ad_entry="$HOME/.local/share/applications/autodarts-desktop.desktop"
desk=$(desktop_dir); mkdir -p "$desk"
for f in "$APPS/dartlab.desktop" "$APPS/autodarts-play.desktop" "$ad_entry"; do
  [[ -e $f ]] || { warn "fehlt: $f"; continue; }
  cp "$f" "$desk/"
  chmod +x "$desk/$(basename "$f")"
  gio set "$desk/$(basename "$f")" metadata::trusted true 2>/dev/null || true
done
ok "Symbole auf dem Desktop: Autodarts Desktop, DartLab, Autodarts Play"

# Autostart: Autodarts Desktop immer (macht die Wurferkennung), DartLab im Kiosk.
if [[ -e $ad_entry ]]; then
  cp "$ad_entry" "$AUTOSTART/autodarts-desktop.desktop"
  ok "Autostart: Autodarts Desktop"
fi
if [[ $KIOSK == 1 ]]; then
  cat >"$AUTOSTART/dartlab.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=DartLab (Vollbild)
Exec=$BIN/dartlab-start
Icon=$ICONS/dartlab.png
Terminal=false
X-GNOME-Autostart-Delay=5
EOF
  ok "Autostart: DartLab im Vollbild, nachdem Autodarts läuft (Esc/F11 = Vollbild aus, dann Desktop)"
else
  rm -f "$AUTOSTART/dartlab.desktop"
  ok "DartLab startet nicht automatisch (--no-kiosk)"
fi

# ---------------------------------------------------------------- Fertig
ip4=$(hostname -I 2>/dev/null | awk '{print $1}')
say "Fertig"
cat <<EOF
    Bitte jetzt neu starten:  sudo reboot

    Nach dem Neustart:
      * Autodarts Desktop öffnet sich: anmelden, Board anlegen/übernehmen,
        Kameras wählen (800x600 reicht), kalibrieren. Das machst du selbst,
        das Skript fasst Board-ID/API-Key nicht an.
      * DartLab startet danach im Vollbild. Esc oder F11 = zurück zum Desktop.
      * Board-Seite vom iPad/PC aus: http://$HOSTNAME_WANTED.local:3180  (oder http://${ip4:-<IP>}:3180)

    Von außen erreichbar ist der Pi nicht: Die Firewall lässt nur dein
    Heimnetz rein. Am Router bitte KEINE Portfreigabe für den Pi einrichten.

    Updates: Autodarts aktualisiert sich selbst, DartLab bei jedem Start,
    das System installiert Sicherheitsupdates automatisch.
    Von Hand: dartlab-update

    Protokoll: $LOG   Startprotokoll DartLab: ~/.cache/dartlab-start.log
EOF
