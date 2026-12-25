// The headphones are switched off, everything else connects after a moment.
const devices = [
    { address: "00:00:00:00:00:01", name: "Headphones", connected: false },
    { address: "00:00:00:00:00:02", name: "Mouse", connected: false },
];
const later = (value) => new Promise((resolve) => setTimeout(() => resolve(value), 300));

export function reply(operation, payload) {
    const device = devices.find((candidate) => candidate.address === payload.address);
    switch (operation) {
    case "bluetooth.list": return { ok: true, result: { available: true, powered: true,
        devices: devices.map((candidate) => ({ ...candidate })) } };
    case "bluetooth.connect":
        if (device === devices[0])
            return later({ ok: false, error: { message: "command failed" } });
        device.connected = true;
        return later({ ok: true, result: {} });
    }
}
