#!/bin/sh
set -eu

# --- KONFIGURATION ---
USERNAME="jay"
INSTALL_DOOM="no" # Auf "yes" setzen, falls Doom Emacs direkt geklont werden soll
# ---------------------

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

echo ">>> Audio-Umgebung (PipeWire + WirePlumber inkl. Bluetooth-Audio)..."
apk add pipewire wireplumber pipewire-pulse pipewire-alsa pipewire-openrc wireplumber-openrc alsa-utils pavucontrol
adduser "$USERNAME" pipewire || true

su - "$USERNAME" -c "rc-update -U add pipewire default"
su - "$USERNAME" -c "rc-update -U add pipewire-pulse default"
su - "$USERNAME" -c "rc-update -U add wireplumber default"

echo ">>> COSMIC Desktop, Greeter & Icons..."
apk add cosmic-session cosmic-greeter cosmic-comp cosmic-panel cosmic-launcher \
  cosmic-settings cosmic-settings-daemon cosmic-applets cosmic-bg cosmic-osd \
  cosmic-term cosmic-files cosmic-edit cosmic-store cosmic-wallpapers \
  cosmic-player cosmic-screenshot cosmic-icons xdg-desktop-portal-cosmic \
  adwaita-icon-theme hicolor-icon-theme desktop-file-utils \
  musl-locales font-noto font-noto-emoji

sed -i 's/^#unicode="YES"$/unicode="YES"/' /etc/rc.conf
rc-update add cosmic-greeter default

echo ">>> Anwendungssoftware..."
apk add \
  libreoffice libreoffice-lang-de \
  audacity freac asunder cdparanoia flac lame ffmpeg \
  geany krita okular \
  whatsie \
  git ripgrep fd emacs-pgtk \
  udisks2 gvfs btrfs-progs

if [ "$INSTALL_DOOM" = "yes" ]; then
  echo ">>> Doom Emacs klonen und installieren..."
  su - "$USERNAME" -c "git clone --depth 1 https://github.com/doomemacs/doomemacs ~/.config/emacs && ~/.config/emacs/bin/doom install --no-env"
fi

echo ">>> Installation abgeschlossen! Neustart in 5 Sekunden..."
sleep 5
reboot
