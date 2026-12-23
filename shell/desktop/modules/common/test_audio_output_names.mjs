import assert from "node:assert/strict";
import { resolveAudioApplicationName, resolveAudioOutputName } from "./AudioOutputNames.mjs";

const sink = (name, description, nickname = undefined) => ({
    isSink: true, name, description, nickname,
});
const output = (name, description) => ({ name, description, isDefault: false });
const label = "Output devices";

// The reported case: the platform snapshot carries "(null)" for a UTF-8 name
// while PipeWire still has the original text.
assert.equal(
    resolveAudioOutputName(
        [sink("alsa_output.dp-2", "副屏幕（MG248）")],
        output("alsa_output.dp-2", "(null)"),
        label,
    ),
    "副屏幕（MG248）",
    "PipeWire description wins over a (null) platform description",
);

// Same, but the node only carries a nickname.
assert.equal(
    resolveAudioOutputName(
        [sink("alsa_output.dp-2", "", "主屏幕（XG27UCS）")],
        output("alsa_output.dp-2", "(null)"),
        label,
    ),
    "主屏幕（XG27UCS）",
    "nickname is used when description is empty",
);

// Normal ASCII name that the platform reports correctly.
assert.equal(
    resolveAudioOutputName([], output("alsa_output.usb", "USB Audio Analog Stereo"), label),
    "USB Audio Analog Stereo",
    "platform description is used when no PipeWire node matches",
);

// "(null)" must never reach the UI; the device name is the last identifier.
assert.equal(
    resolveAudioOutputName(
        [sink("alsa_output.other", "Other device")],
        output("alsa_output.dp-2", "(null)"),
        label,
    ),
    "alsa_output.dp-2",
    "an unmatched (null) falls back to the device name",
);

assert.equal(
    resolveAudioOutputName([], output("", "null"), label),
    label,
    "an unusable entry falls back to the translated label",
);

// Nodes for other sinks must not be borrowed.
assert.equal(
    resolveAudioOutputName(
        [sink("alsa_output.a", "A"), sink("alsa_output.b", "B")],
        output("alsa_output.b", "(null)"),
        label,
    ),
    "B",
    "the node is matched by name",
);

const stream = (serial, properties, name = "", id = 40) => ({
    isStream: true, isSink: true, id, name,
    properties: { "object.serial": String(serial), ...properties },
});
const application = (id, name) => ({ id, name, percent: 60, muted: false, icon: "" });
const applicationLabel = "Audio application";

// A name the platform read correctly is kept, whatever the node says.
assert.equal(
    resolveAudioApplicationName(
        [stream(73, { "application.name": "Other" })],
        application(73, "Firefox"),
        applicationLabel,
    ),
    "Firefox",
    "a usable platform name wins",
);

// pactl 17.0 prints "(null)" for a non-ASCII application name.
assert.equal(
    resolveAudioApplicationName(
        [stream(75, { "application.name": "音乐播放器", "media.name": "七里香" }, "pw-play")],
        application(75, "(null)"),
        applicationLabel,
    ),
    "音乐播放器",
    "the application name wins over the media and node names",
);
assert.equal(
    resolveAudioApplicationName(
        [stream(75, { "media.name": "七里香" }, "pw-play")],
        application(75, "(null)"),
        applicationLabel,
    ),
    "七里香",
    "a stream without an application name uses its media name, like the platform",
);
assert.equal(
    resolveAudioApplicationName([stream(75, {}, "pw-play")], application(75, ""), applicationLabel),
    "pw-play",
    "the node name is the last identifier",
);

// The sink input index is the node's serial. Global ids are reused, so a node
// whose id happens to equal the index is a different stream.
assert.equal(
    resolveAudioApplicationName(
        [stream(58, { "application.name": "甲" }, "", 73), stream(73, { "application.name": "乙" }, "", 58)],
        application(73, "(null)"),
        applicationLabel,
    ),
    "乙",
    "the node is matched by object.serial",
);

// Nodes that are not bound yet have no properties; "(null)" still stays hidden.
assert.equal(
    resolveAudioApplicationName(
        [{ isStream: true, id: 73, name: "网易云音乐", properties: {} }],
        application(73, "(null)"),
        applicationLabel,
    ),
    applicationLabel,
    "an unmatched application falls back to the translated label",
);
assert.equal(
    resolveAudioApplicationName(undefined, application(undefined, ""), applicationLabel),
    applicationLabel,
    "an unnamed application without nodes falls back to the translated label",
);

console.log("audio output and application names: all resolution cases passed");
