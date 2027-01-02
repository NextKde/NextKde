#!/bin/sh
# SUDO_ASKPASS helper for the Settings update agent. sudo passes its prompt as
# the first argument; name the operation instead of showing sudo's prompt.
exec kdialog --title "KOS Update" --password "Administrator password required to run kosctl install"
