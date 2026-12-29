# Data service architecture

`services/data-service` builds one Go executable from one `main` package.
The JSONL envelope, state roots and operations are documented below.

| File | Responsibility |
| --- | --- |
| `main.go` | Instance lock, startup sequence and periodic scheduling |
| `service.go` | Shared `Service` ownership, defaults and initialization |
| `types.go` | Persisted state and snapshot value types with JSON tags |
| `metrics.go` | CPU, memory, disk, frequency and temperature sampling |
| `activity.go` | Activity attribution, daily rollover and journal history |
| `desktop.go` | Desktop directory snapshots, reconciliation and filesystem watching |
| `desktop_placement.go` | Desktop screen assignment and placement persistence |
| `weather.go` | Weather provider, refresh policy and normalized weather state |
| `persistence.go` | Startup recovery, write protection and atomic replacement of each file |
| `subscriptions.go` | Subscriber lifetime, serialized JSONL writes and event publication |
| `protocol.go` | Request/response/error envelopes, operation dispatch and Socket serving |

## State and concurrency contracts

`Service.mu` protects mutable state and snapshot reads. Sampling reads procfs
and sysfs outside that lock, then publishes a coherent update under it. The
main scheduler owns CPU counter history and periodic sampling. Activity
settlement and day rollover remain under the same state ownership as before.

`persistMu` serializes persisted generations, while `desktopMu` serializes
directory refresh and placement changes. Subscriber membership has its own
mutex; each `subscriberConn` serializes response and event writes so concurrent
publishers cannot interleave JSONL bytes. File boundaries do not introduce new
goroutines, locks, callbacks or a second copy of state.

## State recovery

The service acquires its instance lock before loading files under
`$XDG_STATE_HOME/quickshell/shell-data-service/`. A missing `state.json`
starts with defaults. For a nonempty damaged file the service first tries to
save the original bytes to `state.json.damaged` or a unique sibling. A field
type error retains other decoded fields. An unreadable file, malformed JSON,
an empty file or a non-object root triggers a recovery attempt from `snapshot.json`.
The snapshot contains metrics, activity, desktop and weather, but omits the
`desktopPlacements` map used for per-output assignments.

If recovery cannot read an existing file or preserve the damaged state, the
service disables writes to **both files** until restart. Fix the underlying
problem before restarting. Changes held only in memory will be lost. Each
file is replaced separately, so the pair can represent different generations.

## JSON Lines protocol

Connect to `$XDG_RUNTIME_DIR/kos-data.sock` (mode `0600`). Send version `1`
and a nonempty string `requestId`. The service also accepts an omitted version
or `0` for compatibility. Replies always use version `1`. A successful command
can omit `result`. Failures include `error` with `code`, `message` and `retryable`.

```jsonl
{"version":1,"requestId":"42","operation":"activity.session-state","payload":{"locked":true}}
{"version":1,"requestId":"42","ok":true}
```

| Operation | Payload and successful reply |
| --- | --- |
| `metrics.snapshot`, `activity.snapshot`, `desktop.snapshot`, `weather.snapshot` | Send `{}` and read the matching `metrics`, `activity`, `desktop` or `weather` field in `result`. |
| `activity.active-app` | Send `appID`, `name` and optional `icon`. An empty `appID` clears the active app. |
| `activity.session-state` | Send boolean `locked` to pause attribution on lock and resume on unlock. |
| `desktop.refresh` | Returns `refreshed: true` even when the scan finds no change. |
| `desktop.outputs` | Send up to 64 distinct `outputs` and a `defaultOutput` from that list, or `[]` and `""` when disconnected. Returns `desktop`. |
| `desktop.place` | Send 1–4096 absolute `paths` of non-hidden direct desktop entries and a connected `output`. Returns `desktop`. |
| `weather.search` | Send `query`, optional `language` and `limit` (default 8). Returns `locations`. |
| `weather.refresh` | Returns `accepted` indicating whether refresh work started. |
| `weather.set-location`, `weather.remove-location`, `weather.set-units` | Send `location`, `id` or `units` respectively. See [weather semantics](WeatherArchitecture.md). |

Every connection automatically receives change notifications. Events carry
`payload.updatedAt` in Unix milliseconds and have no request ID. On
`desktop.changed` or `weather.changed`, request the matching snapshot.
A notification reports a change in memory and gives no guarantee of a successful disk write.

Example weather requests:

```json
{"version":1,"requestId":"w1","operation":"weather.search","payload":{"query":"Changsha","language":"en","limit":8}}
{"version":1,"requestId":"w2","operation":"weather.set-units","payload":{"units":"metric"}}
```

The weather payload itself follows
[`shared/contracts/weather-v1.schema.json`](../shared/contracts/weather-v1.schema.json).
The service retains at most 48 hourly and seven daily points, refreshes after
one hour, and marks data stale after two hours. Failed refreshes preserve the
last complete forecast and expose the error alongside it.

## Operations

Build/install/restart and verification run only in the VM or CI; see [Development](Development.md).
`kosctl uninstall` preserves the data state directory. Set `GOPROXY` to a reachable proxy or `off`
for a populated offline cache if the default module proxy is unavailable.
