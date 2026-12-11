#!/bin/bash
# =====================================================================
#  VoidStation fuer Void Linux – Kacheloberflaeche fuer den Fernseher
#  Aufruf (per SSH als paul):   sudo bash install.sh
#  Optional anderer Benutzer:   sudo VSUSER=name bash install.sh
#  Optional EFISTUB (direkt booten, GRUB bleibt als Rueckfall):
#                               sudo EFISTUB=1 bash install.sh
#  Vom VoidStation-Installer (Live-Stick) und beim ISO-Bau gesetzt:
#    VOIDSTATION_OFFLINE=1   nichts herunterladen (alle Pakete sind schon da)
#    VOIDSTATION_LIVE=1      Live-System bauen: keine Auslagerungsdatei, keine Freigabe
#    VOIDSTATION_NOSSH=1     SSH-Dienst nicht einschalten (spaeter: Einstellungen → System)
# =====================================================================
set -euo pipefail

VSUSER="${VSUSER:-${SUDO_USER:-paul}}"
HOMEDIR="$(getent passwd "$VSUSER" | cut -d: -f6)"
TV="$HOMEDIR/.local/share/voidstation"
# Dienste-Ordner: im laufenden System /var/service, bei Installation vom Stick (chroot) der Standard-Runlevel
SVDIR="${SVDIR:-/var/service}"
CHROOT="${VOIDSTATION_CHROOT:-0}"
OFFLINE="${VOIDSTATION_OFFLINE:-0}"
LIVE="${VOIDSTATION_LIVE:-0}"

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[!] %s\033[0m\n' "$*"; }

[ "$(id -u)" -eq 0 ] || { echo "Bitte mit sudo starten: sudo bash install.sh"; exit 1; }
[ -n "$HOMEDIR" ] && [ -d "$HOMEDIR" ] || { echo "Benutzer '$VSUSER' nicht gefunden."; exit 1; }

say "Benutzer: $VSUSER ($HOMEDIR)"

# ---------------------------------------------------------------------
if [ "$OFFLINE" = 1 ]; then
  say "1/8  System-Update: uebersprungen (offline, spaeter ueber Einstellungen)"
else
  say "1/8  Nonfree-Repo und System-Update"
  xbps-query void-repo-nonfree >/dev/null 2>&1 || xbps-install -Sy void-repo-nonfree
  xbps-install -Syu xbps || true
  xbps-install -Syu || true
fi

# ---------------------------------------------------------------------
say "2/8  Pakete installieren"
# Grafiktreiber passend zur verbauten GPU
GPU_PKGS="mesa-dri"
for d in /sys/bus/pci/devices/*; do
  case "$(cat "$d/class" 2>/dev/null)" in 0x03*) ;; *) continue ;; esac
  case "$(cat "$d/vendor" 2>/dev/null)" in
    0x8086) echo "GPU: Intel";  GPU_PKGS="$GPU_PKGS mesa-intel-dri intel-video-accel mesa-vulkan-intel" ;;
    0x1002) echo "GPU: AMD";    GPU_PKGS="$GPU_PKGS mesa-ati-dri mesa-vaapi mesa-vulkan-radeon" ;;
    0x10de) echo "GPU: NVIDIA (nouveau)"; GPU_PKGS="$GPU_PKGS mesa-nouveau-dri" ;;
  esac
done
# 32-Bit-Rechner (experimentell): eigener 2D-Treiber fuer die alte Grafik. Aktuelles Mesa hat fuer Radeon 7500/9000
# und Intel bis i915 keinen 3D-Treiber mehr; X liefe dann mit modesetting, das Xv (Video-Skalierung durch die
# Grafikkarte) nur ueber OpenGL kann. Der Player gibt auf 32 Bit ueber Xv aus.
if [ "$(xbps-uhelper arch 2>/dev/null)" = i686 ]; then
  for d in /sys/bus/pci/devices/*; do
    case "$(cat "$d/class" 2>/dev/null)" in 0x03*) ;; *) continue ;; esac
    case "$(cat "$d/vendor" 2>/dev/null)" in
      0x1002) GPU_PKGS="$GPU_PKGS xlibre-xf86-video-ati" ;;
      0x8086) GPU_PKGS="$GPU_PKGS xlibre-xf86-video-intel" ;;
      0x10de) GPU_PKGS="$GPU_PKGS xlibre-xf86-video-nouveau" ;;
      0x1106) GPU_PKGS="$GPU_PKGS xlibre-xf86-video-openchrome" ;;
    esac
  done
fi
PKGS="xinit xauth xset xrandr xprop setxkbmap $GPU_PKGS \
  openbox dbus elogind xrdb pulseaudio-utils curl python3 python3-evdev wmctrl xdotool unclutter-xfixes \
  firefox mpv python3-mpv ffmpegthumbnailer ffmpeg yt-dlp nodejs lsdvd samba flatpak xdg-desktop-portal xdg-desktop-portal-gtk fuse3 dconf adwaita-qt adwaita-qt6 gnome-themes-extra xsetroot python3-gobject pcmanfm gvfs udisks2 polkit ntfs-3g xterm \
  python3-pyside6-declarative qt6-svg qt6-imageformats qt6-plugin-tls-openssl \
  pipewire wireplumber alsa-utils bluez libspa-bluetooth \
  noto-fonts-ttf noto-fonts-emoji noto-fonts-cjk dejavu-fonts-ttf \
  NetworkManager wireless-regdb chrony htop nano fastfetch mousepad bash-completion earlyoom"
# Startbild beim Hochfahren (VoidStation-Logo statt Textmeldungen, s. voidstation-splash) – nur 64 Bit,
# die 32-Bit-Variante laesst es weg (Startzeit und RAM auf alten Rechnern)
[ "$(xbps-uhelper arch 2>/dev/null)" = x86_64 ] && PKGS="$PKGS plymouth"
MISSING=""
for p in $PKGS; do
  xbps-query "$p" >/dev/null 2>&1 && continue
  if [ "$OFFLINE" = 1 ]; then MISSING="$MISSING $p"; continue; fi
  if xbps-query -R "$p" >/dev/null 2>&1; then MISSING="$MISSING $p"
  else warn "Paket nicht im Repo, uebersprungen: $p"; fi
done
if [ -z "$MISSING" ]; then echo "alles schon installiert"
elif [ "$OFFLINE" = 1 ]; then warn "offline, spaeter nachzuinstallieren:$MISSING"
else xbps-install -Sy $MISSING; fi

# Intel-CPU: aktueller Microcode beim Start (behebt u. a. Haenger aelterer Skylake-CPUs mit altem BIOS)
if grep -q GenuineIntel /proc/cpuinfo 2>/dev/null && ! xbps-query intel-ucode >/dev/null 2>&1 && [ "${VOIDSTATION_OFFLINE:-0}" != 1 ]; then
  xbps-query void-repo-nonfree >/dev/null 2>&1 || xbps-install -Sy void-repo-nonfree || true
  if xbps-install -Sy intel-ucode; then
    UKV="$(ls /usr/lib/modules 2>/dev/null | sort -V | tail -1)"
    [ -n "$UKV" ] && xbps-reconfigure -f "linux$(echo "$UKV" | cut -d. -f1-2)" >/dev/null 2>&1 \
      && echo "Intel-Microcode eingerichtet (wirkt nach dem Neustart)" || warn "Initramfs mit Microcode nicht neu erzeugt"
  else
    warn "intel-ucode konnte nicht installiert werden"
  fi
fi

# Sprachen der Oberflaeche: Locales aller Sprachen erzeugen (Dateimanager & Co. folgen der UI-Sprache).
# Die Live-ISO entsteht mit diesem Skript – so kennt der Stick jede Sprache aus dem Startmenue
# (locale.LANG) und der Installer kann jede davon fuer das neue System einstellen (LANG_TABLE in launcher.py).
if [ -f /etc/default/libc-locales ]; then
  LCH=0
  for l in de_DE en_US cs_CZ da_DK et_EE es_ES fr_FR is_IS it_IT lv_LV hu_HU nl_NL nb_NO pl_PL pt_BR sk_SK fi_FI sv_SE ro_RO tr_TR el_GR ru_RU uk_UA ja_JP ko_KR zh_CN zh_TW id_ID ms_MY vi_VN th_TH hi_IN ta_IN ml_IN; do
    if ! grep -q "^$l.UTF-8 UTF-8" /etc/default/libc-locales && grep -q "^#[[:space:]]*$l.UTF-8 UTF-8" /etc/default/libc-locales; then
      sed -i "s/^#[[:space:]]*\($l.UTF-8 UTF-8\)/\1/" /etc/default/libc-locales; LCH=1
    fi
  done
  if [ "$LCH" = 1 ]; then xbps-reconfigure -f glibc-locales >/dev/null 2>&1 && echo "Locales fuer alle Sprachen erzeugt" || warn "Locales konnten nicht erzeugt werden"; fi
fi

# ---------------------------------------------------------------------
say "3/8  Dateien entpacken nach $TV"
mkdir -p "$TV" "$TV/sounds" "$TV/accounts"
chmod 700 "$TV/accounts"
[ -f "$TV/tiles.json" ] && cp "$TV/tiles.json" /tmp/tiles.json.keep
sed -n '/^__PAYLOAD_BELOW__$/,$p' "$0" | tail -n +2 | base64 -d | tar -xz -C "$TV"
chmod +x "$TV/launcher.py" "$TV/launcher-start.py" "$TV/home.sh" "$TV/vsctl" "$TV/vsshot" "$TV/xstart" "$TV/qt/voidstation-home.py" "$TV/qt/voidstation-player.py" "$TV/sysfix.sh"
# Python-Bytecode mit Pruefsumme statt Dateizeit: build.sh setzt feste Dateizeiten, ein gleich grosser neuer Stand
# saehe fuer Python sonst unveraendert aus. Scheitert es, uebersetzt Python beim naechsten Start selbst.
rm -rf "$TV/__pycache__" "$TV/qt/__pycache__" "$TV/vsaccount/__pycache__"
python3 -m compileall -q --invalidation-mode checked-hash "$TV/launcher.py" "$TV/tvindex.py" "$TV/discid.py" "$TV/gameprofiles.py" "$TV/vsx11.py" "$TV/vsreport.py" "$TV/vssound.py" "$TV/vsaccount" "$TV/qt" || warn "Bytecode nicht vorbereitet"
echo "__VS_VERSION__" > "$TV/VERSION"
echo '__VS_VERSION_B64__' | base64 -d > "$TV/version.json" 2>/dev/null || true

# Eigene, schon angepasste tiles.json behalten
if [ -f /tmp/tiles.json.keep ]; then
  mv -f /tmp/tiles.json.keep "$TV/tiles.json"; echo "eigene tiles.json behalten"
else
  # Neue Installation: Anzeigename oben rechts (VSNAME, sonst voller Name, sonst Benutzername)
  NAME="${VSNAME:-$(getent passwd "$VSUSER" | cut -d: -f5 | cut -d, -f1)}"
  [ -n "$NAME" ] || NAME="${VSUSER^}"
  python3 - "$TV/tiles.json" "$NAME" "$(xbps-uhelper arch 2>/dev/null)" <<'PYEOF'
import json, sys
p, n, arch = sys.argv[1], sys.argv[2], sys.argv[3]
d = json.load(open(p, encoding="utf-8")); d["user"] = n
if arch == "i686":
    # 32 Bit (experimentell): YouTube Light statt YouTube im Firefox-Kiosk (YouTube-Seite + VP9/AV1 in Software
    # waeren auf alten Rechnern zu schwer); YouTube im Browser bleibt im AppCenter nicht verfuegbar
    yt = {"id": "ytlight", "label": "YouTube Light", "sub": "Videos & Abos", "size": "wide", "color": "#6e2b2b",
          "icon": "play", "cmd": ["~/.local/share/voidstation/qt/voidstation-player.py", "--yt"], "app": True}
    for g in d.get("groups", []):
        g["tiles"] = [yt if t.get("id") == "youtube" else t for t in g.get("tiles", [])]
json.dump(d, open(p, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
PYEOF
  echo "Anzeigename: $NAME"
  if [ "$(xbps-uhelper arch 2>/dev/null)" = i686 ]; then echo "32 Bit: Kachel YouTube Light statt YouTube (Firefox)"; fi
fi

# ---------------------------------------------------------------------
say "4/8  Openbox, Autologin und X-Start"
install -d -o "$VSUSER" -g "$VSUSER" "$HOMEDIR/.config/openbox"
cp "$TV/openbox/"{rc.xml,menu.xml,autostart} "$HOMEDIR/.config/openbox/"

cat > "$HOMEDIR/.xinitrc" <<'EOF'
exec dbus-run-session openbox-session
EOF

touch "$HOMEDIR/.bash_profile"
sed -i 's/tvstart-runtime/voidstation-runtime/g; s/# TVSTART:/# VOIDSTATION:/' "$HOMEDIR/.bash_profile"
sed -i 's|^  exec startx -- -nolisten tcp vt1 >"$HOME/.xsession-errors" 2>&1$|  exec "$HOME/.local/share/voidstation/xstart"|' "$HOMEDIR/.bash_profile" 2>/dev/null || true
if ! grep -q 'VOIDSTATION' "$HOMEDIR/.bash_profile"; then
cat >> "$HOMEDIR/.bash_profile" <<'EOF'

# VOIDSTATION: grafische Oberflaeche automatisch auf tty1 starten
if [ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ]; then
  # Eigener Laufzeitordner fuer die TV-Sitzung (unabhaengig von elogind)
  export XDG_RUNTIME_DIR="/tmp/voidstation-runtime-$(id -u)"
  rm -rf "$XDG_RUNTIME_DIR"; mkdir -m 0700 "$XDG_RUNTIME_DIR"
  exec "$HOME/.local/share/voidstation/xstart"
fi
EOF
fi

# agetty-tty2 bis -tty6 nutzen per Symlink dieselbe conf: Autologin nur fuer tty1, sonst meldet sich jede Konsole
# ohne Passwort an. Der Live-Stick (kein Passwort, void-mklive) behaelt die einfache Fassung.
if [ "${VOIDSTATION_LIVE:-0}" = 1 ]; then
cat > /etc/sv/agetty-tty1/conf <<EOF
GETTY_ARGS="--autologin $VSUSER --noclear"
BAUD_RATE=38400
TERM_NAME=linux
EOF
else
cat > /etc/sv/agetty-tty1/conf <<EOF
# VoidStation: gilt per Symlink auch fuer tty2 bis tty6; Autologin nur auf tty1
if [ "\$tty" = tty1 ]; then
  GETTY_ARGS="--autologin $VSUSER --noclear"
fi
BAUD_RATE=38400
TERM_NAME=linux
EOF
fi

# Terminal: die Void-Vorgabe PS1='[\u@\h \W]\$ ' aus ~/.bashrc nehmen – sie ueberdeckt sonst die
# Eingabeaufforderung von VoidStation (/etc/bash/bashrc.d/voidstation.sh, s. sysfix.sh). Nur die unveraenderte Zeile;
# ein eigenes PS1 bleibt und geht vor.
python3 - "$HOMEDIR/.bashrc" <<'PYEOF'
import sys
p = sys.argv[1]
try:
    lines = open(p, encoding="utf-8").read().split("\n")
except OSError:
    sys.exit(0)
old = r"PS1='[\u@\h \W]\$ '"
if old in lines:
    lines[lines.index(old)] = "# PS1: kommt von VoidStation (/etc/bash/bashrc.d/voidstation.sh) – ein eigenes PS1 hier geht vor"
    open(p, "w", encoding="utf-8").write("\n".join(lines))
    print("Eingabeaufforderung: VoidStation-Vorgabe")
PYEOF

# Gruppen: Gamepad/Eingabe, Ton, Grafik, DVD-Laufwerk (optical bzw. cdrom, je nach udev-Regeln)
for g in input audio video render bluetooth optical cdrom; do
  getent group "$g" >/dev/null && usermod -aG "$g" "$VSUSER" || true
done

# Bluetooth & Controller (BlueZ-Einstellungen, udev-Regeln, uinput): sysfix.sh

# ---------------------------------------------------------------------
say "5/8  Firefox-Profil (YouTube)"
install -d "$TV/profiles/youtube"
cp "$TV/firefox/user-common.js" "$TV/profiles/youtube/user.js"
cat "$TV/firefox/user-youtube.js" >> "$TV/profiles/youtube/user.js"
install -d /etc/firefox/policies /usr/local/share/voidstation
cp "$TV/firefox/policies.json" /etc/firefox/policies/policies.json
# Bildschirmtastatur in Firefox: eigene Erweiterung "VoidStation-Tastatur" (firefox/keyboard/) meldet angewaehlte
# Eingabefelder an die Startseite, die dann ihre Tastatur ueber Firefox oeffnet. Im Programmordner (App-Bereich) darf
# sie unsigniert sein: Void baut Firefox mit --with-unsigned-addon-scopes=app,system. FX OSK sperrt die Richtlinie.
# LibreWolf bekommt dieselbe Datei vor jedem Start ins Profil (librewolf_keyboard in launcher.py), Chromium, Brave und
# Brave Origin eine signierte .crx per Richtlinie, dazu uBlock Origin (Lite) – crxpack.py.
VSX=/usr/local/share/voidstation/keyboard.xpi
FXEXT=/usr/lib/firefox/browser/extensions
install -d /usr/local/share/voidstation
rm -f "$VSX.tmp"
if [ -f "$TV/firefox/keyboard/manifest.json" ] && \
   (cd "$TV/firefox/keyboard" && python3 -m zipfile -c "$VSX.tmp" manifest.json background.js focus.js); then
  chmod 644 "$VSX.tmp" && mv -f "$VSX.tmp" "$VSX"
  if [ -d /usr/lib/firefox ]; then
    install -d "$FXEXT" && install -m 644 "$VSX" "$FXEXT/keyboard@voidstation.de.xpi"
  fi
else
  rm -f "$VSX.tmp"; warn "Firefox-Erweiterung VoidStation-Tastatur nicht eingerichtet"
fi
python3 "$TV/crxpack.py" "$TV/firefox/keyboard" /usr/local/share/voidstation/chromium \
  || warn "VoidStation-Tastatur fuer Chromium/Brave nicht eingerichtet"
rm -f /usr/local/share/voidstation/fx_osk.xpi

# ---------------------------------------------------------------------
say "6/8  Ton (PipeWire) einrichten"
install -d /etc/pipewire/pipewire.conf.d /etc/alsa/conf.d
for f in /usr/share/examples/wireplumber/10-wireplumber.conf \
         /usr/share/examples/pipewire/20-pipewire-pulse.conf; do
  [ -e "$f" ] && ln -sf "$f" /etc/pipewire/pipewire.conf.d/ || warn "nicht gefunden: $f (Fallback im Autostart greift)"
done
for f in /usr/share/alsa/alsa.conf.d/50-pipewire.conf \
         /usr/share/alsa/alsa.conf.d/99-pipewire-default.conf; do
  [ -e "$f" ] && ln -sf "$f" /etc/alsa/conf.d/ || true
done

# ---------------------------------------------------------------------
say "7/8  Systemkorrekturen (elogind, WLAN, GRUB), Ausschalten ohne Passwort, GRUB ohne Wartezeit"
VOIDSTATION_CHROOT="$CHROOT" sh "$TV/sysfix.sh" || warn "Systemkorrekturen unvollstaendig"
cat > /etc/sudoers.d/zz-voidstation <<EOF
$VSUSER ALL=(root) NOPASSWD: /usr/bin/poweroff, /usr/bin/reboot, /usr/bin/nmcli, /usr/local/sbin/voidstation-pkg
EOF
chmod 440 /etc/sudoers.d/zz-voidstation
visudo -cf /etc/sudoers.d/zz-voidstation >/dev/null || { warn "sudoers-Regel fehlerhaft, entferne sie"; rm -f /etc/sudoers.d/zz-voidstation; }

if [ -f /etc/default/grub ]; then
  sed -i 's/^#\?GRUB_TIMEOUT=.*/GRUB_TIMEOUT=0/' /etc/default/grub
  grep -q '^GRUB_TIMEOUT_STYLE' /etc/default/grub \
    && sed -i 's/^GRUB_TIMEOUT_STYLE=.*/GRUB_TIMEOUT_STYLE=hidden/' /etc/default/grub \
    || echo 'GRUB_TIMEOUT_STYLE=hidden' >> /etc/default/grub
  # vom Live-Stick aus richtet der Installer GRUB erst danach ein (dort gibt es /boot/grub noch nicht)
  if [ "$LIVE" != 1 ] && [ -d /boot/grub ]; then
    update-grub >/dev/null 2>&1 || grub-mkconfig -o /boot/grub/grub.cfg || warn "GRUB-Menue konnte nicht erneuert werden"
  fi
fi

# ---------------------------------------------------------------------
if [ "${EFISTUB:-0}" = 1 ]; then
  say "Extra: EFISTUB (Kernel bootet direkt, GRUB bleibt als Rueckfall)"
  if [ ! -d /sys/firmware/efi ]; then
    warn "System laeuft nicht im UEFI-Modus – EFISTUB uebersprungen"
  else
    xbps-query efibootmgr >/dev/null 2>&1 || xbps-install -Sy efibootmgr
    ESP="$(findmnt -no TARGET -t vfat /boot/efi 2>/dev/null || true)"
    [ -n "$ESP" ] || ESP="$(findmnt -no TARGET -t vfat /boot 2>/dev/null || true)"
    if [ -z "$ESP" ]; then
      warn "Keine EFI-Partition unter /boot/efi oder /boot gefunden – uebersprungen"
    else
      ESPDEV="$(findmnt -no SOURCE "$ESP")"
      DISKDEV="/dev/$(lsblk -no PKNAME "$ESPDEV" | head -1)"
      PARTNO="$(cat "/sys/class/block/$(basename "$ESPDEV")/partition")"
      ROOTUUID="${ROOTUUID:-$(findmnt -no UUID / 2>/dev/null || true)}"
      [ -n "$ROOTUUID" ] || ROOTUUID="$(blkid -s UUID -o value "$(findmnt -no SOURCE /)")"
      # neuesten installierten Kernel nehmen (vom Stick aus laeuft ein anderer Kernel als der installierte)
      KVER="$(ls /boot/vmlinuz-* 2>/dev/null | sed 's|.*/vmlinuz-||' | sort -V | tail -1 || true)"
      KPKG="linux$(echo "${KVER:-$(uname -r)}" | cut -d. -f1-2)"
      FREE_MB=$(( $(df --output=avail -k "$ESP" | tail -1) / 1024 ))
      echo "EFI-Partition: $ESPDEV ($ESP) auf $DISKDEV, Partition $PARTNO, frei: ${FREE_MB} MB"
      if [ "$ESP" = "/boot" ]; then
        warn "EFI-Partition haengt unter /boot – EFISTUB braucht sie unter /boot/efi, uebersprungen"
      elif [ "$FREE_MB" -lt 150 ]; then
        warn "Zu wenig Platz auf der EFI-Partition (<150 MB) – uebersprungen"
      else
        # Kernel unter festen Namen auf die EFI-Partition, ein fester Starteintrag (voidstation-efistub)
        install -o root -g root -m 755 "$TV/voidstation-efistub" /usr/local/sbin/voidstation-efistub
        printf '%s\n' '# VoidStation: Kernel direkt starten (EFISTUB). Nach Aenderungen:  sudo voidstation-efistub' \
          "ESP=\"$ESP\"" "DISK=\"$DISKDEV\"" "PART=$PARTNO" \
          "OPTIONS=\"root=UUID=$ROOTUUID ro quiet loglevel=3 rd.udev.log_level=3\"" > /etc/default/voidstation-efistub
        /usr/local/sbin/voidstation-efistub --setup >/dev/null
        if xbps-reconfigure -f "$KPKG"; then
          echo
          efibootmgr 2>/dev/null | sed -n '1,4p;/VoidStation/p' || true
          echo "EFISTUB eingerichtet. GRUB bleibt als zweiter Eintrag erhalten."
        else
          warn "Kernel-Hook fehlgeschlagen – es bleibt beim Booten ueber GRUB"
        fi
      fi
    fi
  fi
fi

SHARE="$HOMEDIR/share"
say "Erscheinungsbild: dunkles Adwaita und Bibata-Mauszeiger"
for v in Ice Classic; do
  d="/usr/share/icons/Bibata-Modern-$v"
  if [ ! -d "$d/cursors" ]; then
    tmp="$(mktemp -d)"
    if curl -fsSL -m 90 -o "$tmp/c.tar.xz" "https://github.com/ful1e5/Bibata_Cursor/releases/download/v2.0.7/Bibata-Modern-$v.tar.xz" \
       && python3 -c "import sys,tarfile; tarfile.open(sys.argv[1]).extractall('/usr/share/icons')" "$tmp/c.tar.xz"; then
      echo "Mauszeiger Bibata-Modern-$v installiert"
    else
      warn "Mauszeiger Bibata-Modern-$v konnte nicht geladen werden (es bleibt Adwaita)"
    fi
    rm -rf "$tmp"
  fi
done
mkdir -p /usr/share/icons/default
printf '[Icon Theme]\nInherits=Bibata-Modern-Ice\n' > /usr/share/icons/default/index.theme
mkdir -p "$HOMEDIR/.config/gtk-3.0" "$HOMEDIR/.config/gtk-4.0"
cat > "$HOMEDIR/.config/gtk-3.0/settings.ini" <<'GTK'
[Settings]
gtk-theme-name=Adwaita-dark
gtk-application-prefer-dark-theme=true
gtk-icon-theme-name=Adwaita
gtk-cursor-theme-name=Bibata-Modern-Ice
gtk-cursor-theme-size=48
gtk-font-name=Noto Sans 11
GTK
cat > "$HOMEDIR/.config/gtk-4.0/settings.ini" <<'GTK'
[Settings]
gtk-application-prefer-dark-theme=true
gtk-icon-theme-name=Adwaita
gtk-cursor-theme-name=Bibata-Modern-Ice
gtk-cursor-theme-size=48
GTK
cat > "$HOMEDIR/.gtkrc-2.0" <<'GTK'
gtk-theme-name="Adwaita-dark"
gtk-icon-theme-name="Adwaita"
gtk-cursor-theme-name="Bibata-Modern-Ice"
gtk-cursor-theme-size=48
GTK
# bestehende Firefox-Profile ebenfalls dunkel schalten
for uj in "$TV"/profiles/*/user.js; do
  [ -f "$uj" ] || continue
  grep -q 'prefers-color-scheme.content-override' "$uj" || cat >> "$uj" <<'JS'
user_pref("layout.css.prefers-color-scheme.content-override", 0);
user_pref("browser.theme.toolbar-theme", 0);
user_pref("browser.theme.content-theme", 0);
JS
done
chown -R "$VSUSER:$VSUSER" "$HOMEDIR/.config" "$HOMEDIR/.gtkrc-2.0"
echo "dunkles Theme eingerichtet (Mauszeiger-Stil und -Größe unter Einstellungen)"

say "Extra: AppCenter-Helfer (installiert nur freigegebene Pakete)"
install -o root -g root -m 755 "$TV/voidstation-pkg" /usr/local/sbin/voidstation-pkg
ln -sfn "$TV/vsctl" /usr/local/bin/vsctl          # "vsctl update" im Terminal = Einstellungen → Updates
ln -sfn "$TV/vsshot" /usr/local/bin/vsshot        # Bildschirmfoto nach share/Screenshots (wie F12, Start + Select)
install -d -o root -g root -m 755 /usr/local/share/voidstation
# Kernel-Start: EFISTUB-Helfer und Initramfs-Vorgabe (nutzt der Installer des Live-Sticks)
install -o root -g root -m 755 "$TV/voidstation-efistub" /usr/local/sbin/voidstation-efistub
install -o root -g root -m 644 "$TV/dracut-voidstation.conf" /usr/local/share/voidstation/dracut-voidstation.conf
install -o root -g root -m 755 "$TV/voidstation-splash" /usr/local/sbin/voidstation-splash
install -o root -g root -m 755 "$TV/voidstation-zram" /usr/local/sbin/voidstation-zram
install -o root -g root -m 755 "$TV/voidstation-mullvad" /usr/local/sbin/voidstation-mullvad
install -d -o root -g root -m 755 /usr/local/share/voidstation
python3 - "$TV/catalog.json" "$(xbps-uhelper arch 2>/dev/null)" > /usr/local/share/voidstation/allowed-packages <<'PYEOF'
import json, sys
c = json.load(open(sys.argv[1], encoding="utf-8"))
arch = sys.argv[2] if len(sys.argv) > 2 else ""
pk = {"flatpak"}
# Eingabemethode fuer Japanisch, Koreanisch, Chinesisch (IME_PKGS/IME_ENGINES in launcher.py)
pk.update(["fcitx5", "fcitx5-gtk+3", "fcitx5-gtk4", "fcitx5-qt6", "fcitx5-hangul", "fcitx5-chinese-addons",
           "fcitx5-chewing", "fcitx5-mozc", "fcitx5-anthy"])
pk.add("vkBasalt")                                # Bild in Spielen (launcher.py GAME_FX), kommt erst beim Einschalten
for a in c["apps"]:
    s = a["source"]
    if arch and isinstance(a.get("arch"), list) and arch not in a["arch"]:
        continue                                  # z. B. Steam (multilib) nicht auf 32 Bit
    if s["type"] == "xbps":
        pk.add(s["pkg"])
    for k in ("repos", "deps", "optional", "host_pkgs"):
        pk.update(s.get(k, []))
    for v in s.get("gpu_deps", {}).values():
        pk.update(v)
    for v in s.get("driver_deps", {}).values():  # nur wenn der Treiber installiert ist (voidstation-pkg gpu32)
        pk.update(v)
pk = sorted(pk)
print("\n".join(pk))
PYEOF
chmod 644 /usr/local/share/voidstation/allowed-packages
echo "$(wc -l < /usr/local/share/voidstation/allowed-packages) Pakete freigegeben"
printf '%s\n' "__VS_UPDATE_URL__" > /usr/local/share/voidstation/update-url
chmod 644 /usr/local/share/voidstation/update-url
# Update-Kanal (stable = fuer alle, main = Test); bestehende Wahl bleibt
[ -s /usr/local/share/voidstation/channel ] || echo stable > /usr/local/share/voidstation/channel
chmod 644 /usr/local/share/voidstation/channel
# Signaturschluessel: danach werden nur noch signierte Updates installiert
SIGNERS="$(echo '__VS_SIGNERS_B64__' | base64 -d 2>/dev/null || true)"
if [ -n "$SIGNERS" ]; then
  printf '%s\n' "$SIGNERS" > /usr/local/share/voidstation/allowed_signers
  chmod 644 /usr/local/share/voidstation/allowed_signers
  echo "Signaturpruefung fuer Updates aktiv"
fi

# ---------------------------------------------------------------------
# Startbild (Plymouth): Theme, Kernel-Befehlszeile ("splash"), Initramfs. Im chroot des Installers baut der
# Installer das Initramfs danach selbst (Rueckgabe 2), beim ISO-Bau richtet build-iso.sh das Live-Startbild ein.
if [ "$LIVE" != 1 ]; then
  say "Extra: Startbild beim Hochfahren"
  SPL=0
  VOIDSTATION_CHROOT="$CHROOT" /usr/local/sbin/voidstation-splash setup --theme "$TV/plymouth" || SPL=$?
  case "$SPL" in
    0) ;;
    2) echo "Startbild eingerichtet, Initramfs folgt" ;;
    *) warn "Startbild nicht vollstaendig eingerichtet (sudo voidstation-splash status)" ;;
  esac
fi

# ---------------------------------------------------------------------
say "Grafik-Server: XLibre"
if ! sh /usr/local/sbin/voidstation-pkg xserver ensure; then
  warn "XLibre konnte nicht installiert werden – ohne Grafik-Server startet die Oberflaeche nicht."
  warn "Internetverbindung pruefen und nochmal starten:  sudo /usr/local/sbin/voidstation-pkg xserver ensure"
fi
# chdman (bin/cue -> CHD in der Spieleliste): Paket vs-chdman aus derselben Quelle, nur x86_64 (auf dem Stick schon dabei)
if [ "$(xbps-uhelper arch 2>/dev/null)" = x86_64 ] && ! xbps-query vs-chdman >/dev/null 2>&1; then
  xbps-install -y vs-chdman >/dev/null 2>&1 || xbps-install -Sy vs-chdman >/dev/null 2>&1 \
    || warn "vs-chdman nicht installiert – In CHD umwandeln fehlt bis zum naechsten Update"
fi

say "Extra: Freigabe-Ordner $SHARE"
for d in ROMs/gba ROMs/gbc ROMs/nes ROMs/snes ROMs/psx ROMs/psp ROMs/nds ROMs/gamecube ROMs/wii ROMs/dreamcast \
         ROMs/dos ROMs/c64 ROMs/atari2600 ROMs/scummvm ROMs/ps2 ROMs/n64 ROMs/xbox ROMs/3ds ROMs/wiiu ROMs/mame \
         ROMs/megadrive ROMs/mastersystem ROMs/gamegear ROMs/saturn ROMs/pcengine \
         Musik Videos Bilder Screenshots; do
  mkdir -p "$SHARE/$d"
done
[ -f "$SHARE/LIESMICH.txt" ] || cat > "$SHARE/LIESMICH.txt" <<'EOF'
VoidStation Freigabe
=================
ROMs/<system>   Spiele fuer die Emulatoren (gba, gbc, nes, snes, psx, psp, nds …)
ROMs/<system>/bios  BIOS-Dateien aus der eigenen Konsole – was hineingehoert, steht im Hinweis im Ordner
Musik, Videos   eigene Medien (Kachel "Videos & Musik")
Bilder          fuer den Bildbetrachter
Screenshots     Bildschirmfotos (F12, Start + Select am Controller oder Befehl vsshot)
vs-reports      Fehlerberichte (Einstellungen → System → Fehlerbericht oder Befehl vsctl report)
EOF
chown -R "$VSUSER:$VSUSER" "$SHARE"

say "Extra: Samba (Zugriff vom Windows-PC)"
HOST="$(cat /etc/hostname 2>/dev/null || hostname)"
# Vom Installer: Passwort aus einer Datei (0600), damit es nicht in der Prozessliste steht
if [ -n "${SMBPASS_FILE:-}" ] && [ -r "$SMBPASS_FILE" ]; then SMBPASS="$(cat "$SMBPASS_FILE")"; fi
if [ -f /etc/samba/smb.conf ] && ! grep -q 'VoidStation' /etc/samba/smb.conf; then
  cp /etc/samba/smb.conf /etc/samba/smb.conf.vor-voidstation
fi
mkdir -p /etc/samba /var/log/samba
# smbpasswd braucht diese Ordner; im chroot des Installers (und im frischen System vor dem
# ersten Start von smbd) fehlen sie – dann schlug das Setzen des Freigabe-Passworts still fehl
mkdir -p /run/lock/samba /var/lib/samba/private /var/cache/samba
cat > /etc/samba/smb.conf <<EOF
# VoidStation: Freigabe fuer den Windows-PC
[global]
   workgroup = WORKGROUP
   server string = VoidStation
   netbios name = ${HOST}
   server role = standalone server
   map to guest = never
   server min protocol = SMB2_10
   load printers = no
   printing = bsd
   printcap name = /dev/null
   disable spoolss = yes
   log file = /var/log/samba/%m.log
   max log size = 1000

[share]
   comment = VoidStation
   path = ${SHARE}
   valid users = ${VSUSER}
   force user = ${VSUSER}
   read only = no
   browseable = yes
   create mask = 0664
   directory mask = 0775
EOF
if [ "$LIVE" = 1 ]; then
  echo "Live-System: Freigabe bleibt aus."
elif pdbedit -L 2>/dev/null | grep -q "^${VSUSER}:" && [ -z "${SMBPASS:-}" ]; then
  echo "Freigabe-Benutzer $VSUSER existiert schon (Passwort bleibt)."
elif [ -n "${VOIDSTATION_NONINTERACTIVE:-}" ] && [ -z "${SMBPASS:-}" ]; then
  warn "Freigabe-Passwort fehlt – einmal per SSH setzen:  sudo smbpasswd -a $VSUSER"
else
  PW="${SMBPASS:-}"
  while [ -z "$PW" ]; do
    read -r -s -p "Passwort fuer die Freigabe (Benutzer $VSUSER): " PW1 </dev/tty; echo
    read -r -s -p "Nochmal: " PW2 </dev/tty; echo
    [ -n "$PW1" ] && [ "$PW1" = "$PW2" ] && PW="$PW1" || warn "Leer oder nicht gleich – bitte nochmal."
  done
  if printf '%s\n%s\n' "$PW" "$PW" | smbpasswd -s -a "$VSUSER" >/dev/null; then echo "Freigabe-Passwort gesetzt."
  else warn "Freigabe-Passwort konnte nicht gesetzt werden – spaeter:  sudo smbpasswd -a $VSUSER"; fi
fi
for s in smbd nmbd; do
  [ "$LIVE" = 1 ] && break
  [ -d "/etc/sv/$s" ] && { [ -e "$SVDIR/$s" ] || ln -s "/etc/sv/$s" "$SVDIR/"; }
done
[ "$CHROOT" = 1 ] || sv restart smbd >/dev/null 2>&1 || true

chown -R "$VSUSER:$VSUSER" "$HOMEDIR/.config" "$HOMEDIR/.local" "$HOMEDIR/.xinitrc" "$HOMEDIR/.bash_profile"

# ---------------------------------------------------------------------
# ---------------------------------------------------------------------
# Auslagerungsdatei bei wenig RAM: ohne Swap friert ein 4-GB-System bei
# Speicherdruck komplett ein, statt ein Programm zu beenden
MEM_MB=$(( $(awk '/MemTotal/{print $2}' /proc/meminfo) / 1024 ))
FREE_ROOT_MB=$(( $(df --output=avail -k / | tail -1) / 1024 ))
if [ "$LIVE" != 1 ] && [ "$MEM_MB" -lt 7800 ] && [ -z "$(swapon --noheadings --show 2>/dev/null)" ] && [ ! -e /swapfile ] \
   && [ "$FREE_ROOT_MB" -gt 6000 ]; then
  say "Auslagerungsdatei: 2 GB (RAM: ${MEM_MB} MB)"
  if dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none && chmod 600 /swapfile && mkswap -q /swapfile; then
    grep -q '^/swapfile' /etc/fstab || echo "/swapfile  none  swap  defaults  0 0" >> /etc/fstab
    if [ "${VOIDSTATION_CHROOT:-0}" != 1 ]; then swapon /swapfile && echo "aktiv"; fi
  else
    rm -f /swapfile; warn "Auslagerungsdatei konnte nicht angelegt werden"
  fi
fi

say "8/8  Dienste"
# elogind: ueber voidstation-elogind (sysfix.sh, wird beim Start eingeschaltet)
for s in dbus sshd chronyd; do
  [ -d "/etc/sv/$s" ] || continue
  [ "$s" = sshd ] && [ "${VOIDSTATION_NOSSH:-0}" = 1 ] && continue
  [ -e "$SVDIR/$s" ] || ln -s "/etc/sv/$s" "$SVDIR/"
done

NEED_NM=0
[ -e "$SVDIR/NetworkManager" ] || NEED_NM=1

# Alles auf die Platte schreiben, bevor "Fertig" erscheint: ext4 haelt frisch geschriebene Dateien sonst noch
# Sekunden im Speicher – geht der Rechner dann hart aus (Netzschalter, VM-Fenster zu), bleiben sie leer
# (gesehen am 22.10.2026: xstart, Autostart, Web-Oberflaeche mit 0 Byte, Startseite kam nicht mehr).
sync

cat <<EOF

---------------------------------------------------------------------
 Fertig.  Kacheln anpassen:  nano $TV/tiles.json
---------------------------------------------------------------------
EOF

if [ "$NEED_NM" = 1 ]; then
  if [ "$CHROOT" != 1 ]; then
    warn "Jetzt wird auf NetworkManager umgestellt (fuer WLAN)."
    warn "Die SSH-Verbindung kann dabei ~10 Sekunden haengen oder abbrechen – einfach neu verbinden."
    sleep 3
  fi
  rm -f "$SVDIR"/dhcpcd "$SVDIR"/dhcpcd-* "$SVDIR"/wpa_supplicant 2>/dev/null || true
  ln -s /etc/sv/NetworkManager "$SVDIR/"
fi

[ "$CHROOT" = 1 ] && exit 0
echo
echo "Zum Starten:  sudo reboot"
exit 0
__PAYLOAD_BELOW__
