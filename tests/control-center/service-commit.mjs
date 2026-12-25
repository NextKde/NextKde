// Changes take a moment, like pactl and DDC/CI do. The second display refuses
// all of them, and 99% is refused everywhere.
const audio = { available: true, percent: 30, muted: true };
const displays = [{ id: "one", label: "one", percent: 50 }, { id: "two", label: "two", percent: 50 }];
const result = (value) => ({ ok: true, result: value });
const later = (value) => new Promise((resolve) => setTimeout(() => resolve(value), 200));

export function reply(operation, payload) {
    switch (operation) {
    case "audio.get": return result({ ...audio });
    case "audio.set-mute": audio.muted = payload.muted; return later(result({}));
    case "audio.set-volume":
        if (payload.percent === 99) return later({ ok: false, error: { message: "refused" } });
        audio.percent = payload.percent;
        return later(result({}));
    case "display.brightness.get": return result({ available: true, displayId: "one",
        percent: displays[0].percent, displays: displays.map((display) => ({ ...display })) });
    case "display.brightness.set":
        if (payload.displayId === "two" || payload.percent === 99) return later({ ok: false, error: { message: "refused" } });
        displays[0].percent = payload.percent;
        return later(result({}));
    }
}
