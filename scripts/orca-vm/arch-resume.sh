#!/usr/bin/env bash
# Wake the workspace VM and print a fresh SSH recipe result, because its DHCP
# address may change across sleep and wake.
set -euo pipefail
# shellcheck source=common.sh
source "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/common.sh"

payload="$(cat)"
domain="$(resolve_lifecycle_domain "$payload")"
[ -n "$domain" ] || die "resume payload has no resource id or instance id"
domain_exists "$domain" || die "VM domain not found: $domain"

key_file="$(env_value ORCA_VM_KEY_FILE identityFile "$(default_key_file)")"
[ -f "$key_file" ] || die "SSH key not found: $key_file"
key_file="$(realpath "$key_file")"
ssh_user="$(env_value ORCA_VM_SSH_USER sshUser orca)"
ssh_port="$(env_value ORCA_VM_SSH_PORT sshPort 22)"
project_root="$(env_value ORCA_VM_PROJECT_ROOT projectRoot /home/orca/NextKde)"
host_key="$(state_get hostKey "")"
instance_id="$(payload_get recipeResult.userData.instanceId "$payload")"
[ -n "$instance_id" ] || instance_id="$(payload_get instanceId "$payload")"
[ -n "$instance_id" ] || instance_id="${ORCA_VM_INSTANCE_ID:-}"

case "$(domain_state "$domain")" in
    paused) virsh_ resume "$domain" >/dev/null ;;
    running) ;;
    "shut off"|"") virsh_ start "$domain" >/dev/null ;;
    *) die "cannot resume VM $domain in state: $(domain_state "$domain")" ;;
esac

ip="$(wait_for_ip "$domain" 180)" || die "timed out waiting for a DHCP lease for $domain"
ensure_known_host "$ip" "$host_key"
runtime_ssh_opts "$key_file" "$ssh_port"
wait_for_ssh "$ssh_user" "$ip" 120 2 || die "timed out waiting for SSH on $ssh_user@$ip"
emit_recipe "$domain" "$ip" "$key_file" "$project_root" "$ssh_user" "$ssh_port" "${instance_id:-$domain}"
