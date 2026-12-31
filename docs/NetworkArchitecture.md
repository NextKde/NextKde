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

`connectWifi(ssid, password, savedProfileUuid)` connects normal WPA/open
networks and can reactivate a known profile without asking for its password
again. Enterprise networks use `connectEnterpriseWifi(ssid, identity,
password, eapMethod, anonymousIdentity)`;
currently the explicit supported choices are PEAP/MSCHAPv2 and TTLS/PAP. The
service exposes `wifiConnectInProgress`, `wifiConnectError`, and
`wifiConnectionFinished` for all UI surfaces. Connection credentials are sent
to NetworkManager in typed D-Bus settings, rather than command-line arguments.
QML does not persist them; NetworkManager owns saved profile credentials. The enterprise method
creates only a shell-owned `quickshell-8021x-…` NetworkManager profile, so it
does not overwrite an unrelated profile with the same SSID.

Enhanced Open (OWE) networks are encrypted but have no password. They appear as
open networks; `connectWifi` passes the scanned `keyManagement` on by itself.

TLS and CA-certificate policy remain a follow-up because they need a certificate
picker and must not be guessed. `setWifiEnabled(enabled)` is the radio write
method used by the Wi-Fi panel. `disconnectActiveWifi(row)` checks the scan generation and
SSID. The daemon verifies the wireless device and deactivates the selected
NetworkManager activation by path, preserving the profile. Legacy daemons
only support disconnecting the primary Wi-Fi interface. `forgetWifiProfile(ssid, profileUuid)` deletes only the UUID resolved
from the selected scan row, after the panel's explicit confirmation.

`refreshWifiNetworks()` prefers the associated access point per SSID and
uses signal strength to break ties. Radio and link changes invalidate stale
scans. A pending rescan runs after the in-flight scan finishes. When NetworkManager's saved profile
name matches the SSID (its default), the candidate also carries that profile's
UUID for reconnect/forget actions. Saved-profile metadata is best-effort and
must never prevent the nearby-network list from loading.
