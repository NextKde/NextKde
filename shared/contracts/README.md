# Shared contracts

This directory is the source of truth for data exchanged across runtime
boundaries. Contracts are versioned so the Quickshell process, Go data service,
platform daemon, and standalone settings application can be upgraded and
validated independently.

- [`platform.v1.md`](platform.v1.md) defines the Unix-socket JSON Lines
  request/response/event envelope, operation names, and stable error model.
- [`weather-v1.schema.json`](weather-v1.schema.json) defines the persisted and
  socket-delivered shared weather object.
- [`pim-v1.schema.json`](pim-v1.schema.json) describes the full local PIM v1 snapshot.
  Calendar owns its private D-Bus service. Core reads a [widget summary](../../docs/app-store/WidgetIntegration.md)
  with `widgetContractVersion: 2` and a bounded subset of v1 event and task fields.
  The full snapshot schema does not validate that envelope.
- [Data service IPC](../../docs/DataServiceArchitecture.md) covers `kos-data.sock`,
  including activity, desktop placement and weather change notifications.
- Global shortcut IDs, default key bindings, and Shell IPC targets live in
  the Shell's ShortcutsService (shell/desktop/modules/shortcuts/), which is
  the single source of truth: it composes the Exec lines for the live Shell
  instance and applies the set through the `shortcuts.apply` platform
  operation. The contract test in `platform/tests/test_contract.py` keeps
  the service's default table in check.

When adding a field, keep existing fields backward-compatible within the same
major contract version. A breaking change requires a new version and updates
to every client listed in the contract's implementation notes.
