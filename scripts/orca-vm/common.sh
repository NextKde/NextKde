#!/usr/bin/env bash
# Shared helpers for the local libvirt Arch VM environment recipe.
# Progress goes to stderr; only a script's final JSON result goes to stdout.

script_dir="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(CDPATH= cd -- "$script_dir/../.." && pwd)"
state_file="${ORCA_VM_STATE_FILE:-$script_dir/state.json}"

log() { printf 'orca-vm: %s\n' "$*" >&2; }
die() { printf 'orca-vm: error: %s\n' "$*" >&2; exit 1; }

default_image_dir() {
    printf '%s' "${ORCA_VM_IMAGE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/orca-vm/arch}"
}

default_key_file() {
    printf '%s' "${ORCA_VM_KEY_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/orca-vm/keys/arch_ed25519}"
}

default_proxy() {
    printf '%s' "${ORCA_VM_PROXY_URL:-http://192.168.122.1:7890}"
}

resolve_push_url() {
    local repo_url=$1 url="${ORCA_VM_PUSH_URL:-}"
    if [ -z "$url" ]; then
        url="$(state_get pushUrl "")"
    fi
    if [ -z "$url" ]; then
        url="$(git -C "$repo_root" remote get-url fork 2>/dev/null || true)"
    fi
    if [ -z "$url" ]; then
        url="$repo_url"
    fi
    printf '%s' "$url"
}

state_get() {
    local key=$1 fallback=${2-}
    [ -f "$state_file" ] || { printf '%s' "$fallback"; return 0; }
    python3 - "$state_file" "$key" "$fallback" <<'PY'
import json, sys
path, key, fallback = sys.argv[1:4]
try:
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
except Exception:
    data = {}
value = data.get(key)
if value is None or value == "":
    print(fallback, end="")
elif isinstance(value, bool):
    print("true" if value else "false", end="")
else:
    print(value, end="")
PY
}

state_update() {
    python3 - "$state_file" "$@" <<'PY'
import json, os, sys
path = sys.argv[1]
pairs = sys.argv[2:]
patch = {pairs[i]: pairs[i + 1] for i in range(0, len(pairs), 2)}
try:
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
except FileNotFoundError:
    data = {}
data.update(patch)
tmp = f"{path}.tmp.{os.getpid()}"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
os.replace(tmp, path)
PY
}

env_value() {
    local env_name=$1 state_key=$2 fallback=${3-}
    local value="${!env_name:-}"
    if [ -z "$value" ]; then
        value="$(state_get "$state_key" "")"
    fi
    [ -n "$value" ] || value=$fallback
    printf '%s' "$value"
}

virsh_() { virsh -c qemu:///system "$@"; }

domain_name() {
    local recipe_id="${ORCA_RECIPE_ID:-local-arch-vm}"
    local instance_id="${ORCA_VM_INSTANCE_ID:-}"
    if [ -z "$instance_id" ]; then
        instance_id="$(date +%s)-$$"
    fi
    local prefix
    prefix="$(printf '%s' "orca-${recipe_id}" | tr -c 'A-Za-z0-9_.-' '-')"
    instance_id="$(printf '%s' "$instance_id" | tr -c 'A-Za-z0-9_.-' '-')"
    local max_prefix=$((63 - ${#instance_id} - 1))
    [ "$max_prefix" -ge 8 ] || die "ORCA_VM_INSTANCE_ID is too long for a libvirt domain name"
    printf '%s-%s' "${prefix:0:$max_prefix}" "$instance_id"
}

domain_exists() {
    virsh_ dominfo "$1" >/dev/null 2>&1
}

domain_state() {
    virsh_ domstate "$1" 2>/dev/null | head -n 1 | sed 's/[[:space:]]*$//'
}

wait_for_ip() {
    local name=$1 timeout=${2:-180} i=0 ip=""
    while [ "$i" -lt "$timeout" ]; do
        ip="$(virsh_ domifaddr "$name" --source lease 2>/dev/null \
            | awk '$3 == "ipv4" { sub(/\/.*/, "", $4); print $4; exit }')"
        if [ -n "$ip" ]; then
            printf '%s' "$ip"
            return 0
        fi
        sleep 1
        i=$((i + 1))
    done
    return 1
}

wait_for_ssh() {
    local user=$1 ip=$2 timeout=${3:-120} interval=${4:-2}
    local i=0
    while [ "$i" -lt "$timeout" ]; do
        if ssh "${SSH_OPTS[@]}" "$user@$ip" true >/dev/null 2>&1; then
            return 0
        fi
        sleep "$interval"
        i=$((i + 1))
    done
    return 1
}

runtime_ssh_opts() {
    SSH_OPTS=(-i "$1" -p "${2:-22}" -o BatchMode=yes -o ConnectTimeout=10 \
        -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes)
}

build_ssh_opts() {
    # $3 is a temporary known_hosts file owned by the build script. The first
    # connection records the key there and later connections refuse changes.
    SSH_OPTS=(-i "$1" -p "${2:-22}" -o BatchMode=yes -o ConnectTimeout=10 \
        -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new \
        -o UserKnownHostsFile="$3")
}

ensure_known_host() {
    local ip=$1 host_key=$2
    [ -n "$host_key" ] || die "hostKey is missing from state; rebuild the base snapshot"
    local ssh_dir="${HOME}/.ssh" kh="${HOME}/.ssh/known_hosts"
    mkdir -p "$ssh_dir"
    chmod 700 "$ssh_dir"
    touch "$kh"
    local existing
    existing="$(ssh-keygen -F "$ip" -f "$kh" 2>/dev/null | grep -v '^#' || true)"
    if [ -z "$existing" ]; then
        printf '%s %s\n' "$ip" "$host_key" >> "$kh"
    elif ! printf '%s\n' "$existing" | grep -qF -- "$host_key"; then
        die "known_hosts has a different key for $ip; refusing to connect"
    fi
}

write_domain_xml() {
    # write_domain_xml OUT NAME DISK MEMORY_MIB VCPUS [SEED_ISO]
    python3 - "$@" <<'PY'
import sys
from xml.sax.saxutils import escape

out, name, disk, memory_mib, vcpus = sys.argv[1:6]
seed = sys.argv[6] if len(sys.argv) > 6 and sys.argv[6] else None
seed_xml = ""
if seed:
    seed_xml = f"""
    <disk type='file' device='cdrom'>
      <driver name='qemu' type='raw'/>
      <source file='{escape(seed)}'/>
      <target dev='sda' bus='sata'/>
      <readonly/>
    </disk>
    <controller type='sata' index='0'/>"""
xml = f"""<domain type='kvm'>
  <name>{escape(name)}</name>
  <memory unit='KiB'>{int(memory_mib) * 1024}</memory>
  <vcpu placement='static'>{int(vcpus)}</vcpu>
  <os>
    <type arch='x86_64' machine='q35'>hvm</type>
    <boot dev='hd'/>
  </os>
  <features>
    <acpi/>
    <apic/>
    <vmport state='off'/>
  </features>
  <cpu mode='host-passthrough' check='none'/>
  <clock offset='utc'>
    <timer name='rtc' tickpolicy='catchup'/>
    <timer name='pit' tickpolicy='delay'/>
    <timer name='hpet' present='no'/>
  </clock>
  <on_poweroff>destroy</on_poweroff>
  <on_reboot>restart</on_reboot>
  <on_crash>destroy</on_crash>
  <devices>
    <emulator>/usr/bin/qemu-system-x86_64</emulator>
    <disk type='file' device='disk'>
      <driver name='qemu' type='qcow2' cache='none'/>
      <source file='{escape(disk)}'/>
      <target dev='vda' bus='virtio'/>
    </disk>{seed_xml}
    <controller type='virtio-serial' index='0'/>
    <interface type='network'>
      <source network='default'/>
      <model type='virtio'/>
    </interface>
    <serial type='pty'>
      <target port='0'/>
    </serial>
    <console type='pty'>
      <target type='serial' port='0'/>
    </console>
    <channel type='unix'>
      <source mode='bind'/>
      <target type='virtio' name='org.qemu.guest_agent.0'/>
    </channel>
    <memballoon model='virtio'/>
    <rng model='virtio'>
      <backend model='random'>/dev/urandom</backend>
    </rng>
  </devices>
</domain>
"""
with open(out, "w", encoding="utf-8") as f:
    f.write(xml)
PY
}

teardown_domain() {
    local name=$1
    domain_exists "$name" || return 0
    local state
    state="$(domain_state "$name")"
    if [ "$state" != "shut off" ] && [ -n "$state" ]; then
        virsh_ destroy "$name" >/dev/null 2>&1 || true
    fi
    virsh_ undefine "$name" >/dev/null 2>&1 || {
        log "failed to undefine domain $name"
        return 1
    }
}

emit_recipe() {
    # emit_recipe NAME IP KEY PROJECT_ROOT USER PORT INSTANCE_ID
    python3 - "$@" <<'PY'
import json, sys
name, ip, key, root, user, port, instance = sys.argv[1:8]
print(json.dumps({
    "schemaVersion": 1,
    "connection": {
        "type": "ssh",
        "projectRoot": root,
        "target": {
            "label": name,
            "host": ip,
            "port": int(port),
            "username": user,
            "identityFile": key,
            "identitiesOnly": True,
        },
    },
    "userData": {
        "provider": "local-libvirt",
        "resourceId": name,
        "instanceId": instance,
    },
}))
PY
}

payload_get() {
    # payload_get DOTTED_PATH JSON
    python3 - "$1" "$2" <<'PY'
import json, sys
path, payload = sys.argv[1], sys.argv[2]
try:
    data = json.loads(payload) if payload.strip() else {}
except Exception:
    data = {}
cur = data
for part in path.split("."):
    if isinstance(cur, dict) and part in cur:
        cur = cur[part]
    else:
        cur = None
        break
if cur is None:
    pass
elif isinstance(cur, bool):
    print("true" if cur else "false", end="")
elif isinstance(cur, (dict, list)):
    print(json.dumps(cur), end="")
else:
    print(cur, end="")
PY
}

guest_agent_wait() {
    local domain=$1 timeout=${2:-120} i=0
    while [ "$i" -lt "$timeout" ]; do
        if virsh_ qemu-agent-command "$domain" '{"execute":"guest-ping"}' >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        i=$((i + 1))
    done
    return 1
}

guest_agent_exec() {
    local domain=$1 command=$2 pid out i=0
    pid="$(virsh_ qemu-agent-command "$domain" \
        "$(python3 -c 'import json,sys; print(json.dumps({"execute":"guest-exec","arguments":{"path":"/bin/sh","arg":["-c",sys.argv[1]],"capture-output":True}}))' "$command")" \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["return"]["pid"])')" || return 1
    while [ "$i" -lt 100 ]; do
        out="$(virsh_ qemu-agent-command "$domain" \
            "{\"execute\":\"guest-exec-status\",\"arguments\":{\"pid\":$pid}}" 2>/dev/null || true)"
        if printf '%s' "$out" | grep -q '"exited":true'; then
            printf '%s' "$out" | python3 -c 'import base64, json, sys
r = json.load(sys.stdin)["return"]
sys.stdout.buffer.write(base64.b64decode(r.get("out-data", "")))
sys.stderr.buffer.write(base64.b64decode(r.get("err-data", "")))
sys.exit(r.get("exitcode", 1))'
            return $?
        fi
        sleep 0.2
        i=$((i + 1))
    done
    return 1
}

resolve_lifecycle_domain() {
    # Prints the domain name from a lifecycle payload, or the deterministic name
    # built from instanceId when the payload has no recipeResult (failed create).
    local payload=$1 domain instance_id recipe_id
    domain="$(payload_get recipeResult.userData.resourceId "$payload")"
    if [ -n "$domain" ]; then
        printf '%s' "$domain"
        return 0
    fi
    instance_id="$(payload_get recipeResult.userData.instanceId "$payload")"
    [ -n "$instance_id" ] || instance_id="$(payload_get instanceId "$payload")"
    [ -n "$instance_id" ] || instance_id="${ORCA_VM_INSTANCE_ID:-}"
    [ -n "$instance_id" ] || return 0
    recipe_id="$(payload_get recipeId "$payload")"
    [ -n "$recipe_id" ] || recipe_id="$(payload_get recipe.id "$payload")"
    [ -n "$recipe_id" ] || recipe_id="${ORCA_RECIPE_ID:-local-arch-vm}"
    ORCA_RECIPE_ID="$recipe_id" ORCA_VM_INSTANCE_ID="$instance_id" domain_name
}
