import { copyFileSync, mkdirSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
export function stageIcons(directory) {
    const common = join(directory, "desktop/modules/common");
    mkdirSync(common, {recursive: true});
    symlinkSync(new URL("../../shell/shared", import.meta.url), join(directory, "shared"), "dir");
    copyFileSync(new URL("../../shell/desktop/modules/common/ShellIconMap.mjs", import.meta.url), join(common, "ShellIconMap.mjs"));
    copyFileSync(new URL("../../shared/qml/foundation/MotionTokens.qml", import.meta.url), join(common, "MotionTokens.qml"));
    const declarations = ["singleton AppearanceTokens 1.0 AppearanceTokens.qml", "MotionTokens 1.0 MotionTokens.qml"];
    writeFileSync(join(common, "AppearanceTokens.qml"), `pragma Singleton
import QtQuick
QtObject {
    readonly property bool isDarkTheme: true
    readonly property QtObject typography: QtObject {
        readonly property real textScale: 1
        function px(base) { return base }
        function extra(base) { return 0 }
    }
    readonly property MotionTokens motion: MotionTokens {}
}
`);
    for (const name of ["AppIcon", "LayeredAppIcon", "BundledIcon", "ShellText", "GlassText", "BundledIcons", "AppPresentationService", "LayeredIconThemeService", "SystemIconResolver", "IconThemeReloadService"]) {
        copyFileSync(new URL(`../../shell/desktop/modules/common/${name}.qml`, import.meta.url), join(common, `${name}.qml`));
        declarations.push(`${["AppIcon", "LayeredAppIcon", "BundledIcon", "ShellText", "GlassText"].includes(name) ? "" : "singleton "}${name} 1.0 ${name}.qml`);
    }
    writeFileSync(join(common, "qmldir"), `module qs.desktop.modules.common\n${declarations.join("\n")}\n`);
    const notifications = join(directory, "desktop/modules/notifications");
    mkdirSync(notifications, {recursive: true});
    copyFileSync(new URL("../../shell/desktop/modules/notifications/NotificationIcon.qml", import.meta.url), join(notifications, "NotificationIcon.qml"));
    writeFileSync(join(notifications, "qmldir"), "module qs.desktop.modules.notifications\nNotificationIcon 1.0 NotificationIcon.qml\n");
    copyFileSync(new URL("../../shell/desktop/modules/bar/NotificationSourceIcon.qml", import.meta.url), join(directory, "NotificationSourceIcon.qml"));
}
