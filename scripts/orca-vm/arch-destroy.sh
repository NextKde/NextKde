#!/usr/bin/env bash
# Stop and remove the workspace VM and its copy-on-write disk overlay.
set -euo pipefail
# shellcheck source=common.sh
source "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/common.sh"

payload="$(cat)"
image_dir="$(default_image_dir)"
domain="$(resolve_lifecycle_domain "$payload")"
if [ -z "$domain" ]; then
    instance_id="$(payload_get instanceId "$payload")"
    [ -n "$instance_id" ] || instance_id="${ORCA_VM_INSTANCE_ID:-}"
    if [ -n "$instance_id" ]; then
        instance_safe="$(printf '%s' "$instance_id" | tr -c 'A-Za-z0-9_.-' '-')"
        match="$(virsh_ list --all --name 2>/dev/null | grep -F -- "-$instance_safe" | head -n 2 || true)"
        if [ -n "$match" ] && [ "$(printf '%s\n' "$match" | grep -c .)" -eq 1 ]; then
            domain="$match"
        fi
    fi
fi
[ -n "$domain" ] || die "destroy payload has no resource id or matching instance id"

if domain_exists "$domain"; then
    disk="$(virsh_ dumpxml "$domain" 2>/dev/null | python3 -c '
import sys, xml.etree.ElementTree as ET
try:
    root = ET.fromstring(sys.stdin.read())
except Exception:
    raise SystemExit(0)
for disk in root.findall("./devices/disk"):
    if disk.get("device") != "disk":
        continue
    source = disk.find("source")
    if source is not None and source.get("file"):
        print(source.get("file"))
        break
' || true)"
    virsh_ destroy "$domain" >/dev/null 2>&1 || true
    virsh_ undefine "$domain" >/dev/null
    if [ -n "$disk" ]; then
        case "$(realpath -m "$disk")" in
            "$(realpath -m "$image_dir")"/instances/*)
                rm -f "$disk"
                ;;
        esac
    fi
else
    rm -f "$image_dir/instances/$domain.qcow2"
    log "VM $domain is already removed"
fi
