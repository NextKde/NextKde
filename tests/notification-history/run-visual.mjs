import { stageIcons } from "./stage-icons.mjs";
import assert from "node:assert/strict";
import { copyFileSync, readFileSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

function addImportPath(existing, path) {
    return [...new Set(String(existing || "").split(":").filter(Boolean).concat(path))]
        .join(":");
}

const repository = fileURLToPath(new URL("../..", import.meta.url));
const builtQmlTests = join(repository, ".build/tests/qml");
const directory = mkdtempSync(join(tmpdir(), "nextkde-notification-visual-"));
try {
    stageIcons(directory);
    copyFileSync(new URL("visual.qml", import.meta.url), join(directory, "shell.qml"));
    for (const file of ["NotificationHistoryGroup.qml", "NotificationHistoryEntry.qml"])
        writeFileSync(join(directory, file), readFileSync(new URL(`../../shell/desktop/modules/bar/${file}`, import.meta.url), "utf8")
            .replaceAll('"../../../shared/qml/i18n"', '"./shared/qml/i18n"'));
    for (const file of ["NotificationHistoryService.qml", "NotificationIdentity.mjs"])
        writeFileSync(join(directory, file), readFileSync(new URL(`../../shell/desktop/modules/notifications/${file}`, import.meta.url), "utf8")
            .replaceAll('"../../../shared/qml/i18n"', '"./shared/qml/i18n"'));
    writeFileSync(join(directory, "qmldir"), "singleton NotificationHistoryService 1.0 NotificationHistoryService.qml\nNotificationHistoryGroup 1.0 NotificationHistoryGroup.qml\nNotificationHistoryEntry 1.0 NotificationHistoryEntry.qml\nNotificationSourceIcon 1.0 NotificationSourceIcon.qml\n");
    const result = spawnSync(process.argv[2] || "quickshell", ["-p", directory], {encoding: "utf8", timeout: 8000, env: {...process.env, QML_IMPORT_PATH: addImportPath(process.env.QML_IMPORT_PATH, builtQmlTests), QML2_IMPORT_PATH: addImportPath(process.env.QML2_IMPORT_PATH, builtQmlTests), QT_QPA_PLATFORM: "offscreen", QT_QUICK_BACKEND: "software"}});
    const output = (result.stdout || "") + (result.stderr || "");
    assert.equal(result.status, 0, output);
    assert.match(output, /HISTORY_VISUAL_TEST_PASS/);
    assert.doesNotMatch(output, /TypeError|ReferenceError|Unable to assign|Required property|Error:|Failed to load/);
    console.log("Real history delegates: collapse/expand, single and group exits, new arrivals and clear passed");
} finally {
    if (process.env.KOS_KEEP_TEST_TMP === "1") console.log(`Fixture retained: ${directory}`);
    else rmSync(directory, {recursive: true, force: true});
}
