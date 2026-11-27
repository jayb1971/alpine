#!/bin/sh
set -eu

# --- KONFIGURATION ---
USERNAME="jay"
INSTALL_DOOM="no" # Auf "yes" setzen, falls Doom Emacs direkt geklont werden soll
# ---------------------

if ! id "$USERNAME" >/dev/null 2>&1; then
  echo "FEHLER: Benutzer '$USERNAME' existiert nicht!"
  exit 1
fi

echo ">>> Repositories auf Alpine edge (main, community, testing) setzen..."
cat << 'EOF' > /etc/apk/repositories
https://dl-cdn.alpinelinux.org/alpine/edge/main
https://dl-cdn.alpinelinux.org/alpine/edge/community
https://dl-cdn.alpinelinux.org/alpine/edge/testing
EOF

apk update
apk upgrade --available

echo ">>> Wayland-Basis, Intel-Treiber, Firmware & Rechteverwaltung..."
setup-wayland-base
apk add doas mesa-dri-gallium intel-media-driver linux-firmware-intel linux-firmware-iwlwifi

echo "permit persist :wheel" > /etc/doas.d/doas.conf
for grp in wheel input video audio seat cdrom netdev lp; do
  adduser "$USERNAME" "$grp" || true
done

echo ">>> WLAN (NetworkManager + iwd) & Bluetooth (BlueZ)..."
apk add networkmanager networkmanager-wifi iwd bluez bluez-openrc

mkdir -p /etc/NetworkManager/conf.d
cat << 'EOF' > /etc/NetworkManager/conf.d/wifi.conf
[device]
wifi.backend=iwd

[ifupdown]
managed=true
EOF

cat << 'EOF' > /etc/network/interfaces
auto lo
iface lo inet loopback
EOF

rc-update del networking boot || true
rc-update add iwd default
rc-update add networkmanager default
rc-update add bluetooth default

echo ">>> Audio-Umgebung (PipeWire + WirePlumber inkl. Bluetooth-SPA)..."
apk add pipewire wireplumber pipewire-pulse pipewire-alsa pipewire-spa-bluez \
  pipewire-openrc wireplumber-openrc alsa-utils pavucontrol
adduser "$USERNAME" pipewire || true

USER_HOME=$(eval echo "~$USERNAME")
mkdir -p "${USER_HOME}/.config/rc/runlevels/default"
ln -sf /etc/init.d/pipewire "${USER_HOME}/.config/rc/runlevels/default/pipewire"
ln -sf /etc/init.d/pipewire-pulse "${USER_HOME}/.config/rc/runlevels/default/pipewire-pulse"
ln -sf /etc/init.d/wireplumber "${USER_HOME}/.config/rc/runlevels/default/wireplumber"
chown -R "${USERNAME}:${USERNAME}" "${USER_HOME}/.config"

echo ">>> COSMIC Desktop, Greeter & Icons..."
apk add cosmic-session cosmic-greeter cosmic-comp cosmic-panel cosmic-launcher \
  cosmic-settings cosmic-settings-daemon cosmic-applets cosmic-bg cosmic-osd \
  cosmic-term cosmic-files cosmic-edit cosmic-store cosmic-wallpapers \
  cosmic-player cosmic-screenshot cosmic-icons xdg-desktop-portal-cosmic \
  adwaita-icon-theme hicolor-icon-theme desktop-file-utils \
  musl-locales font-noto font-noto-emoji

sed -i 's/^#unicode="YES"$/unicode="YES"/' /etc/rc.conf
rc-update add cosmic-greeter default

echo ">>> Anwendungssoftware (Browser, Office, Audio/CD-Ripping, Archive, Btrfs/Snapper)..."
apk add \
  firefox-esr \
  libreoffice libreoffice-lang-de \
  audacity freac asunder cdparanoia flac lame ffmpeg \
  celluloid file-roller p7zip unar \
  geany krita okular keepassxc \
  whatsie \
  git ripgrep fd emacs-pgtk \
  udisks2 gvfs btrfs-progs snapper htop

echo ">>> Snapper für / und /home konfigurieren..."
# Sicherstellen, dass dbus für snapper-CLI läuft
rc-service dbus start || true

if [ ! -f /etc/snapper/configs/root ]; then
  snapper -c root create-config /
fi
if [ ! -f /etc/snapper/configs/home ]; then
  snapper -c home create-config /home
fi

# Sinnvolle Aufbewahrungsgrenzen & Benutzerzugriff setzen
for cfg in root home; do
  snapper -c "$cfg" set-config \
    "ALLOW_USERS=${USERNAME}" \
    "SYNC_ACL=yes" \
    "TIMELINE_CREATE=yes" \
    "TIMELINE_CLEANUP=yes" \
    "TIMELINE_LIMIT_HOURLY=5" \
    "TIMELINE_LIMIT_DAILY=7" \
    "TIMELINE_LIMIT_WEEKLY=2" \
    "TIMELINE_LIMIT_MONTHLY=0" \
    "TIMELINE_LIMIT_YEARLY=0" \
    "NUMBER_CLEANUP=yes" \
    "NUMBER_LIMIT=10" \
    "NUMBER_LIMIT_IMPORTANT=5"
done

chmod 750 /.snapshots /home/.snapshots

# OpenRC Cron-Jobs für stündliche Snapshots & Bereinigung einrichten
mkdir -p /etc/periodic/hourly /etc/periodic/daily
cat << 'EOF' > /etc/periodic/hourly/snapper-timeline
#!/bin/sh
/usr/bin/snapper --config root create --type timeline --cleanup-algorithm timeline --description "timeline" >/dev/null 2>&1 || true
/usr/bin/snapper --config home create --type timeline --cleanup-algorithm timeline --description "timeline" >/dev/null 2>&1 || true
EOF
chmod +x /etc/periodic/hourly/snapper-timeline

cat << 'EOF' > /etc/periodic/daily/snapper-cleanup
#!/bin/sh
/usr/bin/snapper --config root cleanup timeline >/dev/null 2>&1 || true
/usr/bin/snapper --config root cleanup number >/dev/null 2>&1 || true
/usr/bin/snapper --config home cleanup timeline >/dev/null 2>&1 || true
/usr/bin/snapper --config home cleanup number >/dev/null 2>&1 || true
EOF
chmod +x /etc/periodic/daily/snapper-cleanup

# Monatliches Btrfs-Scrubbing einrichten
mkdir -p /etc/periodic/monthly
cat << 'EOF' > /etc/periodic/monthly/btrfs-scrub
#!/bin/sh
/sbin/btrfs scrub start -B / >/dev/null 2>&1 || true
/sbin/btrfs scrub start -B /home >/dev/null 2>&1 || true
EOF
chmod +x /etc/periodic/monthly/btrfs-scrub

rc-update add crond default

# Ersten manuellen Basis-Snapshot nach erfolgreicher Installation anlegen
snapper -c root create --description "Basisinstallation COSMIC abgeschlossen"

if [ "$INSTALL_DOOM" = "yes" ]; then
  echo ">>> Doom Emacs klonen und installieren..."
  su - "$USERNAME" -c "git clone --depth 1 https://github.com/doomemacs/doomemacs ~/.config/emacs && ~/.config/emacs/bin/doom install --no-env"
fi

echo ">>> Installation abgeschlossen! Neustart in 5 Sekunden..."
sleep 5
reboot
