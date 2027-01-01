#!/usr/bin/env bash
# Pause the workspace VM, preserving its memory and disk state for resume.
set -euo pipefail
# shellcheck source=common.sh
source "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/common.sh"

payload="$(cat)"
domain="$(resolve_lifecycle_domain "$payload")"
[ -n "$domain" ] || die "suspend payload has no resource id or instance id"
domain_exists "$domain" || die "VM domain not found: $domain"

case "$(domain_state "$domain")" in
    paused) ;;
    running) virsh_ suspend "$domain" >/dev/null ;;
    "shut off"|"") log "VM $domain is already shut off; nothing to suspend" ;;
    *) die "cannot suspend VM $domain in state: $(domain_state "$domain")" ;;
esac
