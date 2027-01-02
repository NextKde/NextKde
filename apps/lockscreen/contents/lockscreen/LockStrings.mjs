// Text of the lock screen. The greeter can import neither Kos.Ui nor the
// Shell's catalogs, so the few strings it shows live here. Same rules as
// shared/qml/i18n: English is the source, a missing entry falls back to it.
export const catalogs = {
    "zh-CN": {
        "dddd, MMMM d": "dddd M月d日",
        "Enter password": "输入密码",
        "Incorrect password": "密码错误",
        "Show password": "显示密码",
        "Hide password": "隐藏密码",
        "Caps Lock is on": "已开启大写锁定",
        "Switch User": "切换用户",
        "Sleep": "睡眠",
        "Hibernate": "休眠",
        "Log Out": "注销",
        "Restart": "重启",
        "Shut Down": "关机",
        "Feels like %1": "体感 %1",
        "Humidity %1": "湿度 %1",
        "Loading…": "正在加载…",
        "Playback failed": "播放失败",
        "Playing": "正在播放",
        "Stopped": "已停止",
        "Paused": "已暂停",
    },
    "pt-BR": {
        "dddd, MMMM d": "dddd, d 'de' MMMM",
        "Enter password": "Digite a senha",
        "Incorrect password": "Senha incorreta",
        "Show password": "Mostrar senha",
        "Hide password": "Ocultar senha",
        "Caps Lock is on": "Caps Lock ativado",
        "Switch User": "Trocar de usuário",
        "Sleep": "Suspender",
        "Hibernate": "Hibernar",
        "Log Out": "Encerrar sessão",
        "Restart": "Reiniciar",
        "Shut Down": "Desligar",
        "Feels like %1": "Sensação de %1",
        "Humidity %1": "Umidade %1",
        "Loading…": "Carregando…",
        "Playback failed": "Falha na reprodução",
        "Playing": "Reproduzindo",
        "Stopped": "Parado",
        "Paused": "Pausado",
    },
    "en": {},
};

const localeNames = {"zh-CN": "zh_CN", "pt-BR": "pt_BR", "en": "en_US"};

// `selected` is the language the desktop runs in, published with the weather.
// Until there is one, only the primary system language decides, as in
// shared/qml/i18n/SystemLanguage.mjs.
export function resolveLanguage(selected, uiLanguages) {
    // Not Object.hasOwn: the QML engine does not have it.
    if (Object.prototype.hasOwnProperty.call(catalogs, selected))
        return selected;
    const primary = String((uiLanguages || [])[0] || "").toLowerCase().replace(/_/g, "-");
    if (primary === "zh" || primary.startsWith("zh-"))
        return "zh-CN";
    if (primary === "pt" || primary.startsWith("pt-"))
        return "pt-BR";
    return "en";
}

export function tr(language, source) {
    return (catalogs[language] || {})[source] || source;
}

export function localeName(language) {
    return localeNames[language] || "en_US";
}
