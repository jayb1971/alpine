#!/bin/sh
set -eu

# --- KONFIGURATION ---
HOSTNAME="erebos"
USERNAME="jay"
REPO_RAW_URL="https://raw.githubusercontent.com/jayb1971/alpine/main"
# ---------------------

echo ">>> Tastatur und Netzwerk im Live-System aktivieren..."
setup-keymap de de-nodeadkeys
setup-interfaces -a
rc-service networking start

echo ">>> Warte auf Netzwerkverbindung..."
for i in 1 2 3 4 5; do
  if ping -c 1 -W 2 dl-cdn.alpinelinux.org >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

echo ">>> Partitionierungs- und Bootloader-Tools laden..."
apk add parted btrfs-progs dosfstools lsblk efibootmgr grub-efi

echo ""
echo "=== Verfügbare Laufwerke ==="
lsblk -d -o NAME,SIZE,TRAN,MODEL | grep -v "^loop"
echo "============================"
echo ""

SUGGESTED_DISK=$(lsblk -d -b -n -o NAME,SIZE,TRAN | awk '$2 > 500000000000 && $3 != "usb" {print "/dev/"$1; exit}')

printf "Ziel-Laufwerk eingeben [%s]: " "${SUGGESTED_DISK:-/dev/nvme0n1}"
read -r INPUT_DISK
DISK="${INPUT_DISK:-${SUGGESTED_DISK:-/dev/nvme0n1}}"

case "$DISK" in
  /dev/*) ;;
  *)      DISK="/dev/${DISK}" ;;
esac

if [ ! -b "$DISK" ]; then
  echo "FEHLER: Blockgerät '$DISK' existiert nicht!"
  exit 1
fi

echo ""
echo "ACHTUNG: Alle Daten auf $DISK ($(lsblk -d -n -o SIZE,MODEL "$DISK")) werden unwiderruflich gelöscht!"
printf "Zum Fortfahren exakt 'JA' eingeben: "
read -r CONFIRM
if [ "$CONFIRM" != "JA" ]; then
  echo "Abbruch durch Benutzer."
  exit 1
fi

# Sicherheitshalber alte Mounts lösen
umount -R /mnt 2>/dev/null || true

case "$DISK" in
  *nvme*) PART_PREFIX="${DISK}p" ;;
  *)      PART_PREFIX="${DISK}" ;;
esac

echo ">>> GPT-Partitionen erstellen (1G EFI, 130G /, Rest /home)..."
parted -s "$DISK" mklabel gpt
parted -s "$DISK" mkpart primary fat32 1MiB 1025MiB
parted -s "$DISK" set 1 esp on
parted -s "$DISK" mkpart primary btrfs 1025MiB 134145MiB
parted -s "$DISK" mkpart primary btrfs 134145MiB 100%

# Kernel über neue Partitionstabelle informieren
partprobe "$DISK" 2>/dev/null || sleep 2

mkfs.fat -F32 -n EFI "${PART_PREFIX}1"
mkfs.btrfs -f -L alpine-root "${PART_PREFIX}2"
mkfs.btrfs -f -L alpine-home "${PART_PREFIX}3"

mount -o compress=zstd,noatime "${PART_PREFIX}2" /mnt
mkdir -p /mnt/boot /mnt/home
mount "${PART_PREFIX}1" /mnt/boot
mount -o compress=zstd,noatime "${PART_PREFIX}3" /mnt/home

echo ">>> Answerfile erstellen und setup-alpine starten..."
cat << EOF > /tmp/answerfile
KEYMAPOPTS="de de-nodeadkeys"
HOSTNAMEOPTS="-n ${HOSTNAME}"
INTERFACESOPTS="auto lo
iface lo inet loopback

auto eth0
iface eth0 inet dhcp
"
TIMEZONEOPTS="-z Europe/Berlin"
PROXYOPTS="none"
APKREPOSOPTS="https://dl-cdn.alpinelinux.org/alpine/edge/main
https://dl-cdn.alpinelinux.org/alpine/edge/community
https://dl-cdn.alpinelinux.org/alpine/edge/testing"
USEROPTS="-a -u -g audio,video,netdev ${USERNAME}"
SSHDOPTS="-c openssh"
NTPOPTS="-c chrony"
DISKOPTS="none"
EOF

setup-alpine -f /tmp/answerfile

echo ">>> Basissystem mit GRUB-UEFI nach /mnt schreiben..."
BOOTLOADER=grub setup-disk -m sys /mnt

# Btrfs-Mountoptionen in /mnt/etc/fstab sicherstellen
sed -i 's/\(btrfs[[:space:]]*\)defaults/\1compress=zstd,noatime/g' /mnt/etc/fstab

# Post-Install-Skript laden und auf Nicht-Leere prüfen
echo ">>> Lade 02-post-install.sh herunter..."
wget -O /mnt/root/02-post-install.sh "${REPO_RAW_URL}/02-post-install.sh"
if [ ! -s /mnt/root/02-post-install.sh ]; then
  echo "FEHLER: 02-post-install.sh konnte nicht geladen werden!"
  exit 1
fi
chmod +x /mnt/root/02-post-install.sh

echo ">>> Dateisysteme aushängen..."
umount -R /mnt

echo ">>> Installation abgeschlossen! Bitte USB-Stick entfernen und 'reboot' ausführen."
