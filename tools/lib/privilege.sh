# shellcheck shell=bash

# Non-TTY callers (the update agent) set KOS_SUDO_ASKPASS=1 so sudo can ask
# through $SUDO_ASKPASS instead of /dev/tty. LC_ALL=C keeps ksshaskpass able
# to parse the prompt. Defaults stay plain sudo.
kos_sudo() {
    if [[ ${KOS_SUDO_ASKPASS:-0} == 1 ]]; then
        LC_ALL=C sudo -A "$@"
    else
        sudo "$@"
    fi
}
