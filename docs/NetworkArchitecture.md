# Network status architecture

`shell/desktop/modules/bar/NetworkService.qml` is the presentation adapter between
shell UI and the `network.*` operations exposed by `kos-platform`. The C++
platform module reads NetworkManager state and connects profiles through its
native D-Bus API, and uses `nmcli` for scanning, radio changes, legacy device disconnection
and profile removal. It returns a normalized JSON object. No QML component invokes `nmcli` or parses its output.

## Public state contract

Consumers use these properties:

- `available`: whether NetworkManager could be queried.
- `networkingEnabled`, `wifiEnabled`: global radio state.
- `connectionType`: `wifi`, `ethernet`, or `none`.
- `deviceState`: `connected`, `connecting`, `disconnected`, `disconnecting`, or
  `unknown`.
- `connectivity`: `full`, `portal`, `limited`, `none`, or `unknown`.
- `deviceName`, `connectionName`, `ssid`, `signalStrength`, `ipv4`.
- `deviceName` prefers an activated Ethernet or Wi-Fi interface matching
  `PrimaryConnection`. For other primary types, prefer an active physical
  link, then a connecting or idle one. Equal ranks keep enumeration order.
- `wired` describes one activated or carrier-present managed Ethernet port,
  preferring the primary link. The Bar shows it above the picker.
- `wifiDeviceName` independently selects the primary, active, connecting or
  idle radio, retaining a disabled adapter for power controls. `wifiConnected`,
  `wifiSsid` (with a profile-name fallback), `wifiSignalStrength` and
  `wifiActiveConnection` belong to that radio even on Ethernet.

`deviceState` means a link/profile state. `connectivity` is the independent
NetworkManager Internet reachability check; UI must preserve that distinction.
For example, a connected Wi-Fi device with `limited` connectivity receives an
orange warning badge instead of an offline icon.

## UI ownership

- `NetworkStatus.qml` renders the passive Bar indicator and hover details.
- `NetworkService.qml` requests the active interface's RX/TX counters through
  `network.traffic` and derives shared transfer rates once per second while
  connected. `NetworkTraffic.qml` only formats that snapshot; tooltips and
  panels reuse the same samples.
- `NetworkPanel.qml` owns the Bar picker, the radio-off action and the shared
  credentials dialog. Selecting a row releases the picker before opening the
  modal. The control centre has its own list in `WifiPage.qml` and delegates
  credential entry to the same dialog.
- `BarWindow.qml` only places the component.
- Control-centre and picker UI consume `NetworkService` rather than
  duplicating state logic.

## Write API

The picker and Control Center pass the selected scan row to `connectWifi`
or `connectEnterpriseWifi`. The service checks its device and scan generation
before sending the request. It never recovers the authentication mode by
looking up a possibly newer row with the same name. Open and Enhanced Open
networks need no password. OWE and OWE-TM retain their security labels and
use OWE key management. Personal networks require a password on first join
or explicit change. Changing a password keeps the original UUID.

The service serializes UI connection attempts with `wifiConnectInProgress`.
Only the initiating callback receives the untranslated error source. Leaving
the page, changing adapters or starting another operation discards its feedback.
A failed saved connection can reopen the shared credentials dialog for that
specific profile. Ordinary scan refreshes preserve a save failure message.

NetworkManager owns all persistent credentials. A saved UUID without new
credentials goes straight to `ActivateConnection`. New credentials use
`AddAndActivateConnection2` with volatile persistence. After activation, a new
profile is saved, or a validated change is applied to the original profile
with `Update2` and its previous `VersionId` (NetworkManager 1.44+). The trial
clone disappears on disconnect. An indeterminate activation is left to
NetworkManager and is not persisted by a late callback. A connection that
finishes after the wait budget may therefore need credentials again next time.
Only shell-named enterprise profiles are eligible for credential changes.
The supported methods remain PEAP/MSCHAPv2 and TTLS/PAP.

TLS and CA-certificate policy remain a follow-up because they need a certificate
picker and must not be guessed. `setWifiEnabled(enabled)` is the radio write
method used by the Wi-Fi panel. `disconnectActiveWifi(row)` checks the scan generation and
SSID. The daemon verifies the wireless device and deactivates the selected
NetworkManager activation by path, preserving the profile. Legacy daemons
only support disconnecting the primary Wi-Fi interface. `forgetWifiProfile(ssid, profileUuid)` deletes only the UUID resolved
from the selected scan row, after the panel's explicit confirmation.

`refreshWifiNetworks()` prefers the associated access point per SSID and
uses signal strength to break ties. Radio and link changes invalidate stale
scans. A pending rescan runs after the in-flight scan finishes. The daemon matches the
actual wireless SSID, device binding and security mode from `GetSettings`
on the worker pool. A compatible profile supplies its UUID even if renamed.
If there are several, the one that connected last does (`connection.timestamp`).
An absent timestamp counts as zero. Equal timestamps use the lexicographically
smallest UUID so rescanning cannot switch the selection just because the list
order changed. Volatile profiles are excluded. The worker rechecks the match
before activation or modification.
