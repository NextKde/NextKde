import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import {
    chmodSync,
    copyFileSync,
    mkdirSync,
    mkdtempSync,
    readFileSync,
    rmSync,
    symlinkSync,
    writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, join } from "node:path";
import { deflateSync, inflateSync } from "node:zlib";
import { fileURLToPath } from "node:url";

const repository = fileURLToPath(new URL("../../../", import.meta.url));
const builtQmlTests = join(repository, ".build/tests/qml");
const builtQml = join(repository, ".build/qml");
const sessionIndex = process.argv.indexOf("--session");

if (sessionIndex === -1) {
    const result = spawnSync("dbus-run-session", [
        process.execPath,
        fileURLToPath(import.meta.url),
        "--session",
        ...process.argv.slice(2),
    ], {encoding: "utf8", timeout: 20000});
    assert.equal(result.error, undefined, result.error?.message);
    assert.equal(result.status, 0, (result.stdout || "") + (result.stderr || ""));
    if (result.stdout.trim())
        console.log(result.stdout.trim());
    process.exit(0);
}

const background = [32, 32, 32];
const colors = {
    currentA: [220, 44, 44],
    currentB: [44, 84, 220],
    inherited: [40, 180, 72],
    hicolor: [20, 168, 236],
    absoluteSvg: [220, 116, 20],
    absolutePng: [80, 210, 40],
    fileUrl: [180, 64, 204],
    dataUrl: [24, 196, 196],
};

const crcTable = Uint32Array.from({length: 256}, (_, value) => {
    let current = value;
    for (let bit = 0; bit < 8; bit++)
        current = current & 1 ? 0xedb88320 ^ (current >>> 1) : current >>> 1;
    return current >>> 0;
});

function crc32(bytes) {
    let value = 0xffffffff;
    for (const byte of bytes)
        value = crcTable[(value ^ byte) & 0xff] ^ (value >>> 8);
    return (value ^ 0xffffffff) >>> 0;
}

function pngChunk(type, data) {
    const kind = Buffer.from(type, "ascii");
    const length = Buffer.alloc(4);
    length.writeUInt32BE(data.length);
    const checksum = Buffer.alloc(4);
    checksum.writeUInt32BE(crc32(Buffer.concat([kind, data])));
    return Buffer.concat([length, kind, data, checksum]);
}

function encodePng(width, height, rgb) {
    assert.equal(rgb.length, 3);
    const row = Buffer.alloc(1 + width * 3);
    for (let x = 0; x < width; x++) {
        row[1 + x * 3] = rgb[0];
        row[2 + x * 3] = rgb[1];
        row[3 + x * 3] = rgb[2];
    }
    const raw = Buffer.alloc(row.length * height);
    for (let y = 0; y < height; y++)
        row.copy(raw, y * row.length);
    const header = Buffer.alloc(13);
    header.writeUInt32BE(width, 0);
    header.writeUInt32BE(height, 4);
    header[8] = 8;
    header[9] = 2;
    return Buffer.concat([
        Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
        pngChunk("IHDR", header),
        pngChunk("IDAT", deflateSync(raw)),
        pngChunk("IEND", Buffer.alloc(0)),
    ]);
}

function svg(rgb) {
    const hex = `#${rgb.map(value => value.toString(16).padStart(2, "0")).join("")}`;
    return Buffer.from(
        `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">`
        + `<rect width="32" height="32" fill="${hex}"/></svg>`, "utf8");
}

function createTheme(iconRoot, name, inherits, files) {
    const directory = join(iconRoot, name);
    mkdirSync(join(directory, "32x32/apps"), {recursive: true});
    const index = [
        "[Icon Theme]",
        `Name=${name}`,
        ...(inherits.length ? [`Inherits=${inherits.join(",")}`] : []),
        "Directories=32x32/apps",
        "",
        "[32x32/apps]",
        "Size=32",
        "Context=Applications",
        "Type=Fixed",
        "",
    ].join("\n");
    writeFileSync(join(directory, "index.theme"), index);
    for (const [fileName, contents] of Object.entries(files))
        writeFileSync(join(directory, "32x32/apps", fileName), contents);
}

function addImportPaths(existing, additions) {
    return [...new Set([
        ...String(existing || "").split(delimiter).filter(Boolean),
        ...additions,
    ])].join(delimiter);
}

function isolatedEnvironment(
    stage, runtime, config, data, fixtureRoot, initialPath, updatedPath) {
    const env = {};
    for (const [key, value] of Object.entries(process.env)) {
        if (key === "DISPLAY" || key === "WAYLAND_DISPLAY" || key.startsWith("XDG_"))
            continue;
        env[key] = value;
    }
    Object.assign(env, {
        HOME: join(stage, "home"),
        KDEHOME: join(stage, "kdehome"),
        XDG_CONFIG_HOME: config,
        XDG_CONFIG_DIRS: join(stage, "config-dirs"),
        XDG_CACHE_HOME: join(stage, "cache"),
        XDG_STATE_HOME: join(stage, "state"),
        XDG_DATA_HOME: data,
        XDG_DATA_DIRS: join(stage, "data-dirs"),
        XDG_RUNTIME_DIR: runtime,
        XDG_CURRENT_DESKTOP: "KDE",
        QML_IMPORT_PATH: addImportPaths(process.env.QML_IMPORT_PATH,
            [builtQmlTests, builtQml]),
        QML2_IMPORT_PATH: addImportPaths(process.env.QML2_IMPORT_PATH,
            [builtQmlTests, builtQml]),
        QT_QPA_PLATFORM: "offscreen",
        QT_QPA_PLATFORMTHEME: "kde",
        QT_QUICK_BACKEND: "software",
        QT_SCALE_FACTOR: "1",
        KOS_ICON_RUNTIME_ROOT: fixtureRoot,
        KOS_ICON_RUNTIME_INITIAL: initialPath,
        KOS_ICON_RUNTIME_UPDATED: updatedPath,
    });
    return env;
}

function paeth(left, up, upperLeft) {
    const estimate = left + up - upperLeft;
    const leftDistance = Math.abs(estimate - left);
    const upDistance = Math.abs(estimate - up);
    const upperLeftDistance = Math.abs(estimate - upperLeft);
    if (leftDistance <= upDistance && leftDistance <= upperLeftDistance)
        return left;
    return upDistance <= upperLeftDistance ? up : upperLeft;
}

function decodePng(bytes) {
    const signature = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    assert.ok(bytes.length >= signature.length && bytes.subarray(0, 8).equals(signature),
        "capture is not a PNG");

    let offset = 8;
    let header = null;
    let sawHeader = false;
    let sawIdat = false;
    let idatEnded = false;
    let sawEnd = false;
    const idat = [];
    while (offset < bytes.length) {
        assert.ok(offset + 12 <= bytes.length, `truncated PNG chunk at byte ${offset}`);
        const length = bytes.readUInt32BE(offset);
        assert.ok(length <= bytes.length - offset - 12,
            `PNG chunk at byte ${offset} extends beyond the file`);
        const kind = bytes.toString("ascii", offset + 4, offset + 8);
        const dataStart = offset + 8;
        const dataEnd = dataStart + length;
        const storedCrc = bytes.readUInt32BE(dataEnd);
        assert.equal(crc32(bytes.subarray(offset + 4, dataEnd)), storedCrc,
            `CRC mismatch in ${kind}`);

        if (!sawHeader) {
            assert.equal(kind, "IHDR", "first PNG chunk must be IHDR");
            assert.equal(length, 13, "IHDR must contain 13 bytes");
            const width = bytes.readUInt32BE(dataStart);
            const height = bytes.readUInt32BE(dataStart + 4);
            const bitDepth = bytes[dataStart + 8];
            const colorType = bytes[dataStart + 9];
            const compression = bytes[dataStart + 10];
            const filter = bytes[dataStart + 11];
            const interlace = bytes[dataStart + 12];
            assert.ok(width > 0 && height > 0, "PNG dimensions must be positive");
            assert.equal(bitDepth, 8, "only 8-bit PNG captures are accepted");
            assert.ok(colorType === 2 || colorType === 6,
                "only RGB8 and RGBA8 PNG captures are accepted");
            assert.equal(compression, 0, "unsupported PNG compression method");
            assert.equal(filter, 0, "unsupported PNG filter method");
            assert.equal(interlace, 0, "interlaced PNG captures are rejected");
            header = {width, height, colorType, channels: colorType === 6 ? 4 : 3};
            sawHeader = true;
        } else if (kind === "IHDR") {
            assert.fail("duplicate IHDR chunk");
        } else if (kind === "IDAT") {
            assert.ok(!idatEnded, "IDAT chunks must be consecutive");
            sawIdat = true;
            idat.push(bytes.subarray(dataStart, dataEnd));
        } else {
            if (sawIdat)
                idatEnded = true;
            if (kind === "IEND") {
                assert.equal(length, 0, "IEND must be empty");
                sawEnd = true;
                offset = dataEnd + 4;
                break;
            }
            assert.ok(kind[0] === kind[0].toLowerCase(),
                `unknown critical PNG chunk ${kind}`);
        }
        offset = dataEnd + 4;
    }
    assert.ok(header, "PNG has no IHDR");
    assert.ok(sawIdat, "PNG has no IDAT");
    assert.ok(sawEnd, "PNG has no IEND");
    assert.equal(offset, bytes.length, "data follows the IEND chunk");

    const inflated = inflateSync(Buffer.concat(idat));
    const rowBytes = header.width * header.channels;
    const stride = rowBytes + 1;
    assert.equal(inflated.length, stride * header.height,
        "decompressed PNG payload has an unexpected length");

    const pixels = Buffer.alloc(rowBytes * header.height);
    for (let y = 0; y < header.height; y++) {
        const source = y * stride;
        const target = y * rowBytes;
        const filter = inflated[source];
        assert.ok(filter >= 0 && filter <= 4, `unsupported PNG row filter ${filter}`);
        for (let x = 0; x < rowBytes; x++) {
            const encoded = inflated[source + 1 + x];
            const left = x >= header.channels ? pixels[target + x - header.channels] : 0;
            const up = y > 0 ? pixels[target - rowBytes + x] : 0;
            const upperLeft = y > 0 && x >= header.channels
                ? pixels[target - rowBytes + x - header.channels] : 0;
            let predictor = 0;
            if (filter === 1)
                predictor = left;
            else if (filter === 2)
                predictor = up;
            else if (filter === 3)
                predictor = Math.floor((left + up) / 2);
            else if (filter === 4)
                predictor = paeth(left, up, upperLeft);
            pixels[target + x] = (encoded + predictor) & 0xff;
        }
    }

    return {
        width: header.width,
        height: header.height,
        pixel(x, y) {
            const index = (y * header.width + x) * header.channels;
            return [
                pixels[index],
                pixels[index + 1],
                pixels[index + 2],
                header.channels === 4 ? pixels[index + 3] : 255,
            ];
        },
    };
}

function assertCell(image, column, row, expected, label) {
    assert.equal(image.width, 168, `capture width for ${label}`);
    assert.equal(image.height, 168, `capture height for ${label}`);
    const pixel = image.pixel(24 + column * 40, 24 + row * 40);
    assert.deepEqual(pixel, [...expected, 255],
        `${label} at column ${column}, row ${row}`);
}

function verifyCaptures(initialPath, updatedPath) {
    const initial = decodePng(readFileSync(initialPath));
    const updated = decodePng(readFileSync(updatedPath));
    const initialCells = [
        colors.currentA,
        colors.inherited,
        colors.hicolor,
        colors.absoluteSvg,
        colors.absolutePng,
        colors.fileUrl,
        colors.dataUrl,
        background,
        background,
        colors.inherited,
        colors.inherited,
        background,
        colors.currentA,
        colors.inherited,
        background,
        background,
    ];
    const updatedCells = [
        colors.currentB,
        colors.inherited,
        colors.hicolor,
        colors.absoluteSvg,
        colors.absolutePng,
        colors.fileUrl,
        colors.dataUrl,
        background,
        background,
        colors.inherited,
        colors.inherited,
        background,
        colors.currentB,
        colors.inherited,
        background,
        background,
    ];
    for (let index = 0; index < initialCells.length; index++) {
        const column = index % 4;
        const row = Math.floor(index / 4);
        assertCell(initial, column, row, initialCells[index], `initial cell ${index}`);
        assertCell(updated, column, row, updatedCells[index], `updated cell ${index}`);
    }
}

function broadcastIconThemeChanged() {
    const result = spawnSync("gdbus", [
        "emit",
        "--session",
        "--object-path",
        "/KIconLoader",
        "--signal",
        "org.kde.KIconLoader.iconChanged",
        "0",
    ], {encoding: "utf8"});
    assert.equal(result.error, undefined, result.error?.message);
    assert.equal(result.status, 0, result.stderr);
}

async function runQuickshell(quickshell, stage, env, config, initialPath, updatedPath) {
    const child = spawn(quickshell, ["-p", stage], {
        env,
        stdio: ["ignore", "pipe", "pipe"],
    });
    let output = "";
    let updateWritten = false;
    let timedOut = false;

    const result = await new Promise((resolve, reject) => {
        const timeout = setTimeout(() => {
            timedOut = true;
            child.kill("SIGTERM");
        }, 12000);

        function consume(chunk) {
            output += chunk.toString();
            if (!updateWritten && output.includes("ICON_RUNTIME_READY")) {
                updateWritten = true;
                writeFileSync(join(config, "kdeglobals"), "[Icons]\nTheme=fixture-b\n");
                // Match PlatformServerTheme: KIconLoader needs one immediate
                // broadcast to refresh its config cache and a second one after
                // 700 ms to replace the theme cached by QGuiApplication.
                broadcastIconThemeChanged();
                setTimeout(broadcastIconThemeChanged, 700);
            }
        }

        child.stdout.on("data", consume);
        child.stderr.on("data", consume);
        child.on("error", error => {
            clearTimeout(timeout);
            reject(error);
        });
        child.on("exit", (code, signal) => {
            clearTimeout(timeout);
            resolve({code, signal});
        });
    });

    assert.ok(!timedOut, `Quickshell timed out:\n${output}`);
    assert.equal(result.code, 0,
        `Quickshell exited with ${result.code ?? result.signal}:\n${output}`);
    assert.match(output, /ICON_RUNTIME_PASS/);
    verifyCaptures(initialPath, updatedPath);
}

async function main() {
    const quickshell = process.argv[sessionIndex + 1] || "quickshell";
    const stage = mkdtempSync(join(tmpdir(), "nextkde-icon-runtime-"));
    try {
        const config = join(stage, "config");
        const data = join(stage, "data");
        const runtime = join(stage, "runtime");
        const fixtureRoot = join(stage, "fixtures");
        const initialPath = join(stage, "initial.png");
        const updatedPath = join(stage, "updated.png");
        for (const directory of [
            join(stage, "home"),
            join(stage, "kdehome"),
            join(stage, "cache"),
            join(stage, "state"),
            join(stage, "config-dirs"),
            join(stage, "data-dirs"),
            config,
            data,
            runtime,
            fixtureRoot,
        ])
            mkdirSync(directory, {recursive: true});
        chmodSync(runtime, 0o700);

        symlinkSync(join(repository, "shell/desktop"), join(stage, "desktop"), "dir");
        symlinkSync(join(repository, "shell/Kos"), join(stage, "Kos"), "dir");
        symlinkSync(join(repository, "shell/shared"), join(stage, "shared"), "dir");
        copyFileSync(fileURLToPath(new URL("./render.qml", import.meta.url)),
            join(stage, "shell.qml"));

        const iconRoot = join(data, "icons");
        createTheme(iconRoot, "hicolor", [], {
            "helium-browser.svg": svg(colors.hicolor),
        });
        createTheme(iconRoot, "fixture-base", ["hicolor"], {
            "fixture-inherited.png": encodePng(32, 32, colors.inherited),
        });
        createTheme(iconRoot, "fixture-a", ["fixture-base"], {
            "fixture-current.png": encodePng(32, 32, colors.currentA),
        });
        createTheme(iconRoot, "fixture-b", ["fixture-base"], {
            "fixture-current.png": encodePng(32, 32, colors.currentB),
        });

        writeFileSync(join(fixtureRoot, "custom-svg.svg"), svg(colors.absoluteSvg));
        writeFileSync(join(fixtureRoot, "custom-image.png"),
            encodePng(32, 32, colors.absolutePng));
        writeFileSync(join(fixtureRoot, "file-url.svg"), svg(colors.fileUrl));
        writeFileSync(join(config, "kdeglobals"), "[Icons]\nTheme=fixture-a\n");

        const env = isolatedEnvironment(
            stage, runtime, config, data, fixtureRoot, initialPath, updatedPath);
        await runQuickshell(quickshell, stage, env, config, initialPath, updatedPath);
        console.log("Icon resolver, renderer and theme reload runtime test passed.");
    } finally {
        rmSync(stage, {recursive: true, force: true});
    }
}

await main();
