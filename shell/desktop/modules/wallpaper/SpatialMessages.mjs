// The platform and its AI worker describe their work in Chinese only. In
// another language, say it in the words of the interface: the steps, and the
// failures a user can do something about.
const chinese = /[\u4e00-\u9fff]/;

function native(i18n, text) {
    return !chinese.test(text) || i18n.language === "zh-CN";
}

export function stageText(i18n, stage) {
    const text = String(stage || "");
    if (!text) return i18n.tr("Preparing…");
    if (native(i18n, text)) return text;
    if (text.startsWith("正在校验")) return i18n.tr("Checking the models…");
    switch (text) {
    case "正在生成深度图": return i18n.tr("Working out the depth of the picture…");
    case "正在分离前景与补齐背景": return i18n.tr("Separating foreground and background…");
    default: return i18n.tr("Preparing…");
    }
}

export function errorText(i18n, message) {
    const text = String(message || "");
    if (!text || native(i18n, text)) return text;
    switch (text) {
    case "图片不存在":
    case "图片路径无效":
    case "图片路径无效或文件不存在":
        return i18n.tr("The picture was not found");
    case "图片格式不支持或文件已损坏":
        return i18n.tr("The picture is damaged or its format is not supported");
    case "图片像素数超过上限":
        return i18n.tr("The picture is too large");
    case "图片长宽比超出模型推理范围":
        return i18n.tr("The picture is too narrow");
    case "已取消":
        return i18n.tr("Operation cancelled");
    case "端侧 AI 引擎未安装":
    case "未安装空间壁纸模型，请在「设置 → 应用与服务 → 服务」中安装":
        return i18n.tr("Install the On-device AI engine and Spatial wallpaper service in Settings → Apps & Services → Services first.");
    default:
        return i18n.tr("The spatial wallpaper service could not complete the operation. Please try again.") + "\n" + text;
    }
}
