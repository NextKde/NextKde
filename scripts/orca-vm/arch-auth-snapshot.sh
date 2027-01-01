#!/usr/bin/env bash
# Boot the base image, run the interactive OpenCode and GitHub sign-ins, verify
# them, and record a new authenticated snapshot image. Run from a real terminal.
set -euo pipefail
# shellcheck source=common.sh
source "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/common.sh"

[ -t 0 ] && [ -t 1 ] || die "run this script interactively from a terminal so the sign-in prompts work"

source_snapshot="$(state_get snapshotId "")"
[ -n "$source_snapshot" ] || die "no snapshotId in state; run arch-base-snapshot.sh first"
image_dir="$(default_image_dir)"
source_image="$image_dir/$source_snapshot"
[ -f "$source_image" ] || die "base snapshot image not found: $source_image"
base_name="$(state_get baseName orca-arch-base)"
key_file="$(env_value ORCA_VM_KEY_FILE identityFile "$(default_key_file)")"
[ -f "$key_file" ] || die "SSH key not found: $key_file"
key_file="$(realpath "$key_file")"
ssh_user="$(env_value ORCA_VM_SSH_USER sshUser orca)"
ssh_port="$(env_value ORCA_VM_SSH_PORT sshPort 22)"
project_root="$(env_value ORCA_VM_PROJECT_ROOT projectRoot /home/orca/NextKde)"
repo_url="${ORCA_REPO_URL:-$(state_get repoUrl https://github.com/NextKde/NextKde.git)}"
push_url="$(resolve_push_url "$repo_url")"
memory_mib="$(env_value ORCA_VM_MEMORY_MIB vmMemoryMiB 4096)"
vcpus="$(env_value ORCA_VM_VCPUS vmVcpus 4)"

work_dir="$(mktemp -d "$image_dir/.auth.XXXXXX")"
chmod 755 "$work_dir"
auth_disk="$work_dir/disk.qcow2"
known_hosts_file="$work_dir/known_hosts"
: > "$known_hosts_file"
chmod 600 "$known_hosts_file"
domain="$(ORCA_RECIPE_ID="arch-auth-build" ORCA_VM_INSTANCE_ID="$(date +%s)-$$" domain_name)"

cleanup() {
    status=$?
    trap - EXIT
    if [ "$status" -ne 0 ]; then
        log "auth snapshot failed; removing temporary VM $domain"
        teardown_domain "$domain" || true
    fi
    rm -rf "$work_dir"
    exit "$status"
}
trap cleanup EXIT

log "creating authentication disk from $source_snapshot"
qemu-img create -f qcow2 -F qcow2 -b "$(realpath "$source_image")" "$auth_disk" >/dev/null
chmod 644 "$auth_disk"

log "booting authentication VM $domain"
write_domain_xml "$work_dir/domain.xml" "$domain" "$auth_disk" "$memory_mib" "$vcpus"
virsh_ define "$work_dir/domain.xml" >/dev/null
virsh_ start "$domain" >/dev/null

ip="$(wait_for_ip "$domain" 180)" || die "timed out waiting for a DHCP lease for $domain"
build_ssh_opts "$key_file" "$ssh_port" "$known_hosts_file"
log "waiting for SSH on $ssh_user@$ip"
wait_for_ssh "$ssh_user" "$ip" 180 2 || die "timed out waiting for SSH on $ssh_user@$ip"

log "sign in inside the VM now: OpenCode first, then GitHub CLI (device code)"
ssh -t "${SSH_OPTS[@]}" "$ssh_user@$ip" \
    'bash -lc '\''set -e
opencode auth login
gh auth login --hostname github.com --git-protocol https --web
gh auth setup-git'\''' >&2

opencode_auth="$(ssh "${SSH_OPTS[@]}" "$ssh_user@$ip" 'opencode auth list --format json 2>/dev/null')" \
    || die "could not query OpenCode auth state; not snapshotting"
python3 - "$opencode_auth" <<'PY' || die "OpenCode is not signed in; not snapshotting"
import json, sys
try:
    entries = json.loads(sys.argv[1])
except Exception:
    raise SystemExit(1)
if not isinstance(entries, list) or len(entries) == 0:
    raise SystemExit(1)
PY

ssh "${SSH_OPTS[@]}" "$ssh_user@$ip" 'gh auth status' >/dev/null 2>&1 \
    || die "GitHub CLI is not signed in; not snapshotting"

if ! ssh "${SSH_OPTS[@]}" "$ssh_user@$ip" \
    "bash -s -- $(printf '%q ' "$project_root" "$repo_url" "$push_url")" >&2 <<'REMOTE'
set -euo pipefail
project_root=$1 repo_url=$2 push_url=$3
cd "$project_root"
git remote set-url origin "$repo_url"
git remote set-url --push origin "$push_url"
GIT_TERMINAL_PROMPT=0 git ls-remote origin HEAD >/dev/null
GIT_TERMINAL_PROMPT=0 git push --dry-run --no-verify origin HEAD:refs/heads/orca-env-doctor-push-probe >/dev/null
REMOTE
then
    die "Git fetch/push is not authorized in the VM; not snapshotting"
fi

host_key_line="$(ssh "${SSH_OPTS[@]}" "$ssh_user@$ip" 'cat /etc/ssh/ssh_host_ed25519_key.pub')"
host_key="$(printf '%s\n' "$host_key_line" | awk '{print $1 " " $2}')"
case "$host_key" in
    ssh-ed25519\ *) ;;
    *) die "could not read the VM host key: $host_key_line" ;;
esac

ssh "${SSH_OPTS[@]}" "$ssh_user@$ip" \
    'rm -f "$HOME/.bash_history" "$HOME/.zsh_history"; sudo truncate -s 0 /etc/machine-id' >/dev/null

log "stopping authentication VM $domain"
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
auth_snapshot_id="${base_name}-auth-${timestamp}.qcow2"
auth_snapshot_path="$image_dir/$auth_snapshot_id"
log "writing authenticated snapshot $auth_snapshot_path"
qemu-img convert -O qcow2 "$auth_disk" "$auth_snapshot_path"
chmod 644 "$auth_snapshot_path"

state_update \
    snapshotId "$auth_snapshot_id" \
    authSourceSnapshotId "$source_snapshot" \
    pushUrl "$push_url" \
    hostKey "$host_key"

trap - EXIT
rm -rf "$work_dir"
log "authenticated snapshot ready: $auth_snapshot_id"
cat "$state_file"
