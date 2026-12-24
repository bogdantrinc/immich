#!/usr/bin/env bash
set -e

# SSD Mount Setup
partition_choices() {
  lsblk --json --paths --output NAME,SIZE,FSTYPE,MOUNTPOINTS,TYPE |
    python3 -c '
import json
import sys

def walk(devices):
    for device in devices:
        if device.get("type") == "part":
            mountpoints = [mount for mount in (device.get("mountpoints") or []) if mount]
            filesystem = device.get("fstype")
            is_system_partition = any(
                mount == "/" or mount == "/boot" or mount.startswith("/boot/")
                for mount in mountpoints
            )
            if filesystem and not is_system_partition:
                print("\t".join((
                    device["name"],
                    device["size"],
                    filesystem,
                    ", ".join(mountpoints) or "-",
                )))
        walk(device.get("children") or [])

walk(json.load(sys.stdin)["blockdevices"])
'
}

select_partition() {
  echo "Select storage partition:"
  mapfile -t choices < <(partition_choices)

  if [ ${#choices[@]} -eq 0 ]; then
    echo "No formatted storage partitions found." >&2
    exit 1
  fi

  for i in "${!choices[@]}"; do
    num=$((i + 1))
    IFS=$'\t' read -r device size filesystem mountpoint <<<"${choices[i]}"
    echo "${num}) ${device} | size: ${size} | filesystem: ${filesystem} | mount point: ${mountpoint}"
  done

  while true; do
    read -r -p "Partition number: " sel
    if [[ "${sel}" =~ ^[0-9]+$ ]] && [ "${sel}" -ge 1 ] && [ "${sel}" -le ${#choices[@]} ]; then
      IFS=$'\t' read -r PART _ PARTITION_FSTYPE _ <<<"${choices[sel-1]}"
      break
    fi
    echo "Please enter a valid number between 1 and ${#choices[@]}."
  done
}

mount_ssd() {
  select_partition

  UUID=$(sudo blkid -s UUID -o value "${PART}")
  MOUNT_POINT="/mnt/Immich"
  sudo mkdir -p "${MOUNT_POINT}"

  if ! grep -q "UUID=${UUID}" /etc/fstab; then
    echo "UUID=${UUID}  ${MOUNT_POINT}  ${PARTITION_FSTYPE}  defaults,noatime  0  2" | sudo tee -a /etc/fstab >/dev/null
  fi

  sudo systemctl daemon-reload
  sudo mount -a
  if mountpoint -q "${MOUNT_POINT}"; then
    echo "Mounted ${PART} at ${MOUNT_POINT}"
  else
    echo "Failed to mount ${PART} at ${MOUNT_POINT}" >&2
    exit 1
  fi
}

mount_ssd

# Install dependencies
sudo apt update
sudo apt install -y ufw borgbackup

# Firewall Setup
sudo ufw default deny incoming
sudo ufw default allow outgoing

sudo ufw allow OpenSSH
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp

sudo ufw --force enable

# Immich App Setup
sudo mkdir -p /opt/immich-app

sudo curl -fsSL https://raw.githubusercontent.com/bogdantrinc/immich/main/Caddyfile -o /opt/immich-app/Caddyfile
sudo curl -fsSL https://raw.githubusercontent.com/bogdantrinc/immich/main/compose.yml -o /opt/immich-app/compose.yml
sudo curl -fsSL https://raw.githubusercontent.com/bogdantrinc/immich/main/.env.example -o /opt/immich-app/.env

sudo sed -i "s/^CADDY_DOMAIN=.*/CADDY_DOMAIN=${CADDY_DOMAIN:?}/" /opt/immich-app/.env

echo "Successfully set up Immich"
