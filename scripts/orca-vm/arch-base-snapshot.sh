#!/usr/bin/env bash
# Build the unauthenticated Arch Linux base image for the local libvirt recipe.
# Run once by hand on the desktop; later phases boot from the snapshot it records.
set -euo pipefail
# shellcheck source=common.sh
source "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/common.sh"

base_name="$(env_value ORCA_VM_BASE_NAME baseName orca-arch-base)"
image_dir="$(default_image_dir)"
key_file="$(env_value ORCA_VM_KEY_FILE identityFile "$(default_key_file)")"
proxy_url="$(default_proxy)"
repo_url="$(env_value ORCA_VM_REPO_URL repoUrl https://github.com/NextKde/NextKde.git)"
repo_ref="$(env_value ORCA_VM_REPO_REF repoRef main)"
push_url="$(resolve_push_url "$repo_url")"
project_root="$(env_value ORCA_VM_PROJECT_ROOT projectRoot /home/orca/NextKde)"
ssh_user="$(env_value ORCA_VM_SSH_USER sshUser orca)"
ssh_port="$(env_value ORCA_VM_SSH_PORT sshPort 22)"
memory_mib="$(env_value ORCA_VM_MEMORY_MIB vmMemoryMiB 4096)"
vcpus="$(env_value ORCA_VM_VCPUS vmVcpus 4)"
disk_size="$(env_value ORCA_VM_DISK_SIZE vmDiskSize 40G)"
cloud_image_url="${ORCA_VM_CLOUD_IMAGE_URL:-https://geo.mirror.pkgbuild.com/images/latest/Arch-Linux-x86_64-cloudimg.qcow2}"

mkdir -p "$image_dir" "$image_dir/instances" "$(dirname "$key_file")"
chmod 755 "$image_dir" "$image_dir/instances"
chmod 700 "$(dirname "$key_file")"

if [ ! -f "$key_file" ]; then
    ssh-keygen -q -t ed25519 -N '' -C "orca-vm" -f "$key_file"
    chmod 600 "$key_file"
    log "created SSH key $key_file"
fi
[ -f "$key_file.pub" ] || die "missing public key $key_file.pub"
pubkey="$(cat "$key_file.pub")"

cloudimg_cache="$image_dir/arch-cloudimg.qcow2"
if [ ! -f "$cloudimg_cache" ]; then
    log "downloading $cloud_image_url"
    curl -fL --retry 3 --retry-delay 5 -o "$cloudimg_cache.tmp" "$cloud_image_url"
    mv "$cloudimg_cache.tmp" "$cloudimg_cache"
fi

work_dir="$(mktemp -d "$image_dir/.build.XXXXXX")"
chmod 755 "$work_dir"
build_disk="$work_dir/disk.qcow2"
seed_iso="$work_dir/seed.iso"
user_data="$work_dir/user-data"
meta_data="$work_dir/meta-data"
known_hosts_file="$work_dir/known_hosts"
: > "$known_hosts_file"
chmod 600 "$known_hosts_file"
domain="$(ORCA_RECIPE_ID="arch-base-build" ORCA_VM_INSTANCE_ID="$(date +%s)-$$" domain_name)"

cleanup() {
    status=$?
    trap - EXIT
    if [ "$status" -ne 0 ]; then
        log "base build failed; removing temporary VM $domain"
        teardown_domain "$domain" || true
    fi
    rm -rf "$work_dir"
    exit "$status"
}
trap cleanup EXIT

log "preparing disk image ($disk_size) from $cloudimg_cache"
qemu-img convert -O qcow2 "$cloudimg_cache" "$build_disk"
qemu-img resize "$build_disk" "$disk_size" >/dev/null
chmod 644 "$build_disk"

cat > "$user_data" <<EOF
#cloud-config
hostname: orca-arch
manage_etc_hosts: true
users:
  - name: ${ssh_user}
    gecos: Orca per-workspace environment
    groups: [wheel]
    sudo: "ALL=(ALL:ALL) NOPASSWD:ALL"
    shell: /bin/bash
    lock_passwd: true
    ssh_authorized_keys:
      - ${pubkey}
disable_root: true
ssh_pwauth: false
package_update: false
package_upgrade: false
write_files:
  - path: /etc/systemd/network/80-dhcp.network
    permissions: '0644'
    content: |
      [Match]
      Name=en*
      Name=eth*

      [Link]
      RequiredForOnline=routable

      [Network]
      DHCP=yes
  - path: /etc/systemd/system/systemd-time-wait-sync.service.d/override.conf
    permissions: '0644'
    content: |
      [Unit]
      ConditionPathExists=/run/orca-skip-time-wait-sync
runcmd:
  - [systemctl, restart, systemd-networkd]
EOF
cat > "$meta_data" <<EOF
instance-id: ${base_name}-$(date +%s)
local-hostname: orca-arch
EOF
cloud-localds "$seed_iso" "$user_data" "$meta_data" >/dev/null

log "booting build VM $domain"
write_domain_xml "$work_dir/domain.xml" "$domain" "$build_disk" "$memory_mib" "$vcpus" "$seed_iso"
virsh_ define "$work_dir/domain.xml" >/dev/null
virsh_ start "$domain" >/dev/null

# The Arch cloud image waits for NTP synchronization before multi-user.target,
# and the guest has no direct NTP route. Mask the wait unit before sshd starts.
if guest_agent_wait "$domain" 120; then
    guest_agent_exec "$domain" 'systemctl mask --now systemd-time-wait-sync.service' >/dev/null 2>&1 || true
else
    log "warning: guest agent did not respond; boot may wait on time-sync.target"
fi

ip="$(wait_for_ip "$domain" 180)" || die "timed out waiting for a DHCP lease for $domain"
build_ssh_opts "$key_file" "$ssh_port" "$known_hosts_file"
log "waiting for SSH on $ssh_user@$ip"
wait_for_ssh "$ssh_user" "$ip" 180 2 || die "timed out waiting for SSH on $ssh_user@$ip"

packages=(
    git python cmake ninja gcc make curl wget rsync openssh sudo
    go nodejs npm
    quickshell qt6-base qt6-declarative qt6-tools qt6-translations qt6-quick3d
    qt6-svg qt6-imageformats qt6-5compat qt6-wayland extra-cmake-modules
    wayland wayland-protocols gtk3 gtk4 pkgconf flatpak ostree gnupg libarchive
    kwindowsystem kiconthemes kglobalaccel kguiaddons kio kcmutils patchelf
    fcitx5 libxcb
    kwin kconfig ki18n kcoreaddons kdecoration gettext vulkan-headers
    dbus kservice plasma-workspace xorg-server-xvfb xorg-xauth
    wl-clipboard cliphist glib2 xdg-utils
    opencode github-cli qemu-guest-agent
)

log "provisioning packages, SSH settings and Git in $domain"
remote_args=("$proxy_url" "$project_root" "$repo_url" "$repo_ref" "$push_url" "${packages[@]}")
ssh "${SSH_OPTS[@]}" "$ssh_user@$ip" \
    "bash -s -- $(printf '%q ' "${remote_args[@]}")" >&2 <<'REMOTE'
set -euo pipefail
proxy=$1
project_root=$2
repo_url=$3
repo_ref=$4
push_url=$5
shift 5
packages=("$@")

export http_proxy="$proxy" https_proxy="$proxy" no_proxy="localhost,127.0.0.1,::1"
export GIT_TERMINAL_PROMPT=0

if command -v cloud-init >/dev/null 2>&1; then
    cloud-init status --wait || true
fi

sudo systemctl start pacman-init.service 2>/dev/null || true
sudo pacman-key --init >/dev/null 2>&1 || true
sudo pacman-key --populate archlinux >/dev/null 2>&1 || true

attempt=1
while true; do
    if sudo env http_proxy="$proxy" https_proxy="$proxy" \
        pacman -Syu --noconfirm --needed "${packages[@]}"; then
        break
    fi
    [ "$attempt" -lt 3 ] || { echo "pacman failed after 3 attempts" >&2; exit 1; }
    sleep $((attempt * 5))
    attempt=$((attempt + 1))
done

sudo git config --system http.proxy "$proxy"
sudo git config --system https.proxy "$proxy"

printf 'export http_proxy=%q\nexport https_proxy=%q\nexport no_proxy=%q\n' \
    "$proxy" "$proxy" "localhost,127.0.0.1,::1" | sudo tee /etc/profile.d/orca-proxy.sh >/dev/null
sudo chmod 644 /etc/profile.d/orca-proxy.sh
if ! grep -q '^http_proxy=' /etc/environment 2>/dev/null; then
    printf 'http_proxy=%s\nhttps_proxy=%s\nno_proxy=localhost,127.0.0.1,::1\n' \
        "$proxy" "$proxy" | sudo tee -a /etc/environment >/dev/null
fi
printf 'Defaults env_keep += "http_proxy https_proxy no_proxy"\n' \
    | sudo tee /etc/sudoers.d/10-orca-proxy >/dev/null
sudo chmod 440 /etc/sudoers.d/10-orca-proxy

sudo mkdir -p /etc/ssh/sshd_config.d
printf '%s\n' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'PermitRootLogin no' \
    | sudo tee /etc/ssh/sshd_config.d/10-orca.conf >/dev/null
sudo systemctl reload sshd 2>/dev/null || true

mkdir -p "$(dirname "$project_root")"
if [ ! -d "$project_root/.git" ]; then
    git clone "$repo_url" "$project_root"
fi
cd "$project_root"
git remote set-url origin "$repo_url" 2>/dev/null || git remote add origin "$repo_url"
git remote set-url --push origin "$push_url"
git fetch origin "$repo_ref"
git checkout -B "$repo_ref" FETCH_HEAD
if [ -f services/data-service/go.mod ]; then
    (cd services/data-service && go mod download) || \
        echo "warning: go mod download failed; workspace setup will retry" >&2
fi

sudo cloud-init clean --logs --seed >/dev/null 2>&1 || true
sudo mkdir -p /etc/cloud
sudo touch /etc/cloud/cloud-init.disabled
sudo truncate -s 0 /etc/machine-id
rm -f "$HOME/.bash_history" "$HOME/.zsh_history"
sudo pacman -Scc --noconfirm >/dev/null 2>&1 || true
sudo journalctl --vacuum-size=50M >/dev/null 2>&1 || true
REMOTE

host_key_line="$(ssh "${SSH_OPTS[@]}" "$ssh_user@$ip" 'cat /etc/ssh/ssh_host_ed25519_key.pub')"
host_key="$(printf '%s\n' "$host_key_line" | awk '{print $1 " " $2}')"
case "$host_key" in
    ssh-ed25519\ *) ;;
    *) die "could not read the VM host key: $host_key_line" ;;
esac

log "stopping build VM $domain"
ssh "${SSH_OPTS[@]}" "$ssh_user@$ip" 'sudo poweroff' >/dev/null 2>&1 || true
for _ in $(seq 1 60); do
    [ "$(domain_state "$domain")" = "shut off" ] && break
    sleep 1
done
if [ "$(domain_state "$domain")" != "shut off" ]; then
    virsh_ destroy "$domain" >/dev/null 2>&1 || true
fi
virsh_ undefine "$domain" >/dev/null

timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
base_snapshot_id="${base_name}-${timestamp}.qcow2"
base_snapshot_path="$image_dir/$base_snapshot_id"
log "writing base snapshot $base_snapshot_path"
qemu-img convert -O qcow2 "$build_disk" "$base_snapshot_path"
chmod 644 "$base_snapshot_path"

state_update \
    baseName "$base_name" \
    snapshotId "$base_snapshot_id" \
    authSourceSnapshotId "" \
    repoUrl "$repo_url" \
    pushUrl "$push_url" \
    repoRef "$repo_ref" \
    projectRoot "$project_root" \
    sshUser "$ssh_user" \
    sshPort "$ssh_port" \
    identityFile "$(realpath "$key_file")" \
    hostKey "$host_key"

trap - EXIT
rm -rf "$work_dir"
log "base snapshot ready: $base_snapshot_id"
cat "$state_file"
