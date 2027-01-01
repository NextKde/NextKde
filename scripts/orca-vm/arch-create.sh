#!/usr/bin/env bash
# Boot one ephemeral Arch VM from the authenticated snapshot and print the
# Orca SSH recipe result. Usage of an existing VM for the same instance id is
# idempotent so a retried create reuses the VM it already started.
set -euo pipefail
# shellcheck source=common.sh
source "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/common.sh"

state_snapshot="$(env_value ORCA_VM_SNAPSHOT_ID snapshotId "")"
[ -n "$state_snapshot" ] || die "snapshotId is missing from state; run arch-base-snapshot.sh and arch-auth-snapshot.sh first"
case "$state_snapshot" in
    */*|.*) die "invalid snapshotId in state: $state_snapshot" ;;
esac
image_dir="$(default_image_dir)"
snapshot_path="$image_dir/$state_snapshot"
[ -f "$snapshot_path" ] || die "authenticated snapshot image not found: $snapshot_path; rebuild the snapshots"
key_file="$(env_value ORCA_VM_KEY_FILE identityFile "$(default_key_file)")"
[ -f "$key_file" ] || die "SSH key not found: $key_file; rebuild the base snapshot"
key_file="$(realpath "$key_file")"
ssh_user="$(env_value ORCA_VM_SSH_USER sshUser orca)"
ssh_port="$(env_value ORCA_VM_SSH_PORT sshPort 22)"
project_root="$(env_value ORCA_VM_PROJECT_ROOT projectRoot /home/orca/NextKde)"
repo_url="${ORCA_REPO_URL:-$(state_get repoUrl https://github.com/NextKde/NextKde.git)}"
repo_ref="${ORCA_REPO_REF:-$(state_get repoRef main)}"
push_url="$(resolve_push_url "$repo_url")"
host_key="$(state_get hostKey "")"
memory_mib="$(env_value ORCA_VM_MEMORY_MIB vmMemoryMiB 4096)"
vcpus="$(env_value ORCA_VM_VCPUS vmVcpus 4)"
instance_id="${ORCA_VM_INSTANCE_ID:-$(date +%s)-$$}"
domain="$(ORCA_VM_INSTANCE_ID="$instance_id" domain_name)"
overlay="$image_dir/instances/$domain.qcow2"

mkdir -p "$image_dir/instances"
chmod 755 "$image_dir" "$image_dir/instances"

created=0
cleanup() {
    status=$?
    trap - EXIT
    if [ "$status" -ne 0 ] && [ "$created" -eq 1 ]; then
        log "create failed; removing VM $domain"
        teardown_domain "$domain" || true
        rm -f "$overlay"
    fi
    exit "$status"
}
trap cleanup EXIT

if ! domain_exists "$domain"; then
    if [ ! -f "$overlay" ]; then
        qemu-img create -f qcow2 -F qcow2 -b "$(realpath "$snapshot_path")" "$overlay" >/dev/null
        chmod 644 "$overlay"
    fi
    xml_tmp="$(mktemp "${TMPDIR:-/tmp}/orca-arch-create.XXXXXX.xml")"
    write_domain_xml "$xml_tmp" "$domain" "$overlay" "$memory_mib" "$vcpus"
    virsh_ define "$xml_tmp" >/dev/null
    rm -f "$xml_tmp"
    created=1
fi

case "$(domain_state "$domain")" in
    running) ;;
    paused) virsh_ resume "$domain" >/dev/null ;;
    "shut off"|"") virsh_ start "$domain" >/dev/null ;;
    *) die "VM $domain is in an unexpected state: $(domain_state "$domain")" ;;
esac

ip="$(wait_for_ip "$domain" 180)" || die "timed out waiting for a DHCP lease for $domain"
ensure_known_host "$ip" "$host_key"
runtime_ssh_opts "$key_file" "$ssh_port"
log "waiting for SSH on $ssh_user@$ip"
wait_for_ssh "$ssh_user" "$ip" 120 2 || die "timed out waiting for SSH on $ssh_user@$ip"

log "syncing $repo_url ($repo_ref) into $project_root"
ssh "${SSH_OPTS[@]}" "$ssh_user@$ip" \
    "bash -s -- $(printf '%q ' "$project_root" "$repo_url" "$repo_ref" "$push_url" "$domain")" >&2 <<'REMOTE'
set -euo pipefail
project_root=$1 repo_url=$2 repo_ref=$3 push_url=$4 hostname=$5
export GIT_TERMINAL_PROMPT=0
if [ ! -d "$project_root/.git" ]; then
    mkdir -p "$(dirname "$project_root")"
    git clone "$repo_url" "$project_root"
fi
cd "$project_root"
git remote set-url origin "$repo_url" 2>/dev/null || git remote add origin "$repo_url"
git remote set-url --push origin "$push_url"
git fetch origin "$repo_ref"
git checkout -B "$repo_ref" FETCH_HEAD
sudo hostnamectl set-hostname "$hostname" 2>/dev/null || true
REMOTE

trap - EXIT
emit_recipe "$domain" "$ip" "$key_file" "$project_root" "$ssh_user" "$ssh_port" "$instance_id"
