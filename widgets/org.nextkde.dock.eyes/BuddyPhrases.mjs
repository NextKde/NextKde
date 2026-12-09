// Built-in bilingual wellness/eyecare/exercise/casual phrases,
// user JSON library parser/serializer, shuffle-bag selector, and skin tone flavor.

export const PHRASE_CATEGORIES = ["eyecare", "health", "exercise", "casual"];

export const DEFAULT_PHRASE_DOC = {
    schemaVersion: 1,
    includeBuiltins: {
        eyecare: true,
        health: true,
        exercise: true,
        casual: true,
    },
    disabledBuiltinIds: [],
    customPhrases: [],
};

export const BUILTIN_PHRASES = [
    // ── eyecare ──
    { id: "eye-01", category: "eyecare", scenes: ["shortBreak", "idle"], zh: "向 6 米外远眺 20 秒，让睫状肌彻底松口气。", en: "Look 20 ft away for 20 seconds to relax your eye focus." },
    { id: "eye-02", category: "eyecare", scenes: ["shortBreak", "idle"], zh: "有意识地慢眨眼 10 次，给干涩眼球补点泪膜。", en: "Blink slowly 10 times to refresh your tear film." },
    { id: "eye-03", category: "eyecare", scenes: ["shortBreak", "longBreak"], zh: "先看窗外最远的楼宇或树梢，再闭眼静息 5 秒。", en: "Focus on the farthest object outside, then rest closed eyes for 5s." },
    { id: "eye-04", category: "eyecare", scenes: ["shortBreak", "idle"], zh: "眼球顺时针、逆时针各轻转 3 圈，缓解盯屏酸胀。", en: "Gently roll your eyes 3 times each direction to ease strain." },
    { id: "eye-05", category: "eyecare", scenes: ["idle"], zh: "检查一下屏幕亮度和环境光是否匹配，别让瞳孔加班。", en: "Check if screen brightness matches room lighting." },
    { id: "eye-06", category: "eyecare", scenes: ["idle"], zh: "保持眼睛与屏幕一臂距离，稍微俯视屏幕更护眼。", en: "Keep the screen about an arm's length away and slightly below eye level." },
    { id: "eye-07", category: "eyecare", scenes: ["shortBreak", "longBreak"], zh: "搓热掌心轻轻虚捂双眼，感受温热黑暗的放松。", en: "Warm your palms and gently cup them over closed eyes for a few seconds." },
    { id: "eye-08", category: "eyecare", scenes: ["shortBreak"], zh: "20 分钟到啦！把视线从像素里抽出来，看看绿色或远方。", en: "20 minutes up! Pull your gaze away from pixels to something distant." },
    { id: "eye-09", category: "eyecare", scenes: ["idle"], zh: "反光会加重视觉疲劳，顺手看看屏幕有没有炫光。", en: "Glare tires eyes fast—check for harsh reflections on your display." },
    { id: "eye-10", category: "eyecare", scenes: ["shortBreak", "longBreak"], zh: "远近交替对焦 5 次：拇指近看 2 秒，远景看 3 秒。", en: "Alternate focus 5 times: thumb near for 2s, far background for 3s." },
    { id: "eye-11", category: "eyecare", scenes: ["idle"], zh: "专注时眨眼频率会减半，记得主动多眨眨眼。", en: "Blink rate drops in half during focus—remember to blink often." },
    { id: "eye-12", category: "eyecare", scenes: ["shortBreak"], zh: "给眼睛放个 20 秒迷你假期，效率反而会更高。", en: "Give your eyes a 20-second mini break—focus rebounds stronger." },

    // ── health ──
    { id: "hlt-01", category: "health", scenes: ["shortBreak", "longBreak", "idle"], zh: "喝两口温水润润喉，大脑缺水可是会变慢的。", en: "Take a sip of water—mild hydration dips hurt focus fast." },
    { id: "hlt-02", category: "health", scenes: ["shortBreak", "longBreak", "idle"], zh: "把双肩从耳边放下来，松开咬紧的牙关。", en: "Drop your shoulders away from your ears and unclench your jaw." },
    { id: "hlt-03", category: "health", scenes: ["longBreak", "idle"], zh: "检查坐姿：双脚平放地面，腰背靠稳别“乌龟伸脖”。", en: "Posture check: feet flat, back supported, chin tucked gently." },
    { id: "hlt-04", category: "health", scenes: ["shortBreak", "longBreak"], zh: "做一次 4-4-6 深呼吸：吸气 4 秒、屏息 4 秒、慢呼 6 秒。", en: "Try a 4-4-6 breath: inhale 4s, hold 4s, exhale slowly for 6s." },
    { id: "hlt-05", category: "health", scenes: ["longBreak", "idle"], zh: "顺便去接杯水吧，顺路走几步也算活动筋骨。", en: "Refill your water bottle—the walk there counts too." },
    { id: "hlt-06", category: "health", scenes: ["idle"], zh: "键盘手腕保持自然平直，别长期压在硬桌沿上。", en: "Keep your wrists neutral instead of resting hard on the desk edge." },
    { id: "hlt-07", category: "health", scenes: ["longBreak"], zh: "大休息时间到！离开屏幕喘口气，喝杯茶或开窗透透气。", en: "Long break time! Step away from the screen and get some fresh air." },
    { id: "hlt-08", category: "health", scenes: ["idle"], zh: "别憋尿也别饿着扛工单，身体信号比任务更急。", en: "Don't ignore bio breaks—your body outranks any backlog item." },
    { id: "hlt-09", category: "health", scenes: ["shortBreak", "idle"], zh: "轻轻皱眉再完全舒展额头，释放面部紧绷感。", en: "Scrunch your forehead briefly, then release all facial tension." },
    { id: "hlt-10", category: "health", scenes: ["longBreak"], zh: "坐太久血液循环变慢啦，去洗把脸或喝口热饮吧。", en: "Sitting slows circulation—splash some cool water or grab a warm drink." },
    { id: "hlt-11", category: "health", scenes: ["idle"], zh: "室内空气闷吗？开条窗缝换换新鲜氧气。", en: "Stuffy room? Crack a window for fresh oxygen." },
    { id: "hlt-12", category: "health", scenes: ["shortBreak", "longBreak"], zh: "把注意力从屏幕收回到呼吸上，静静待满这几秒。", en: "Anchor attention to a slow exhale for a calm mental reset." },

    // ── exercise ──
    { id: "exe-01", category: "exercise", scenes: ["longBreak", "idle"], zh: "站起来伸个大懒腰，双手举过头顶向上够一够。", en: "Stand up for a tall stretch—reach both hands toward the ceiling." },
    { id: "exe-02", category: "exercise", scenes: ["longBreak", "shortBreak"], zh: "双手背后十指交扣向后拉，做 10 秒扩胸开肩。", en: "Clasp hands behind your back and open your chest for 10 seconds." },
    { id: "exe-03", category: "exercise", scenes: ["longBreak", "idle"], zh: "在房间里来回走动 2 分钟，唤醒久坐僵硬的下肢。", en: "Walk around the room for 2 minutes to wake up your legs." },
    { id: "exe-04", category: "exercise", scenes: ["shortBreak", "longBreak"], zh: "双手握拳绕腕画圈，正反各 10 次预防“鼠标手”。", en: "Circle your wrists 10 times each way to relieve typing strain." },
    { id: "exe-05", category: "exercise", scenes: ["longBreak"], zh: "站立提踵（踮脚尖）15 次，帮小腿泵血回流。", en: "Do 15 standing calf raises to boost lower-body circulation." },
    { id: "exe-06", category: "exercise", scenes: ["shortBreak", "longBreak"], zh: "头向左右两侧轻柔倾斜各 10 秒，别猛甩脖子哦。", en: "Gently tilt your ear toward each shoulder for 10s—no sudden jerks." },
    { id: "exe-07", category: "exercise", scenes: ["longBreak"], zh: "靠墙站立 1 分钟：后脑勺、肩胛、脚跟轻贴墙面。", en: "Wall posture reset for 1 minute: heels, shoulders, and head aligned." },
    { id: "exe-08", category: "exercise", scenes: ["longBreak", "idle"], zh: "做 5 个慢速空气深蹲或椅边微蹲，让肩背热起来。", en: "Do 5 slow bodyweight squats to get your blood moving." },
    { id: "exe-09", category: "exercise", scenes: ["shortBreak", "longBreak"], zh: "双肩向前、向后大绕环各 8 圈，听听关节松开的节奏。", en: "Roll your shoulders forward and backward 8 big circles each." },
    { id: "exe-10", category: "exercise", scenes: ["longBreak"], zh: "坐姿或站姿轻轻扭转上半身，左右各停留 8 秒。", en: "Gentle torso twist left and right, holding 8 seconds per side." },
    { id: "exe-11", category: "exercise", scenes: ["shortBreak", "idle"], zh: "五指用力张开撑 3 秒再握拳，重复 5 次放松手指。", en: "Splay all fingers wide for 3s then make a loose fist, 5 reps." },
    { id: "exe-12", category: "exercise", scenes: ["longBreak"], zh: "原地高抬腿或轻踏步 30 秒，瞬间赶走午后困意。", en: "March in place for 30 seconds to shake off sluggishness." },

    // ── casual ──
    { id: "cas-01", category: "casual", scenes: ["idle"], zh: "稳步推进中，记得给自己留一点喘息的节奏感。", en: "Steady progress—keep a sustainable pace for the long run." },
    { id: "cas-02", category: "casual", scenes: ["idle"], zh: "小伴一直在 Dock 边替你放哨，累了随时戳我一下。", en: "I'm keeping watch on your Dock—poke or pet me anytime." },
    { id: "cas-03", category: "casual", scenes: ["idle"], zh: "先解决眼前这一小步，剩下的交给下一轮专注。", en: "Tackle this small step now; the rest can wait for next round." },
    { id: "cas-04", category: "casual", scenes: ["idle"], zh: "工作不是百米冲刺，学会休息才是真正的高手。", en: "Deep work is a marathon—smart breaks are your superpower." },
    { id: "cas-05", category: "casual", scenes: ["idle"], zh: "整理下桌面的杂物和未读标签页，心情也会清爽很多。", en: "Clearing a couple stale tabs feels strangely refreshing." },
    { id: "cas-06", category: "casual", scenes: ["idle"], zh: "今天已经很努力啦，记得偶尔抬头看看窗外风景。", en: "You're doing great today—glance out the window once in a while." },
    { id: "cas-07", category: "casual", scenes: ["idle"], zh: "代码跑得再顺，也别忘了给大脑留点留白时间。", en: "Even when things flow smoothly, leave quiet space for your mind." },
    { id: "cas-08", category: "casual", scenes: ["idle"], zh: "如果卡住了，去倒杯水走两步，灵感经常在路上出现。", en: "Stuck on a bug? Walk to the kitchen—ideas love short walks." },
    { id: "cas-09", category: "casual", scenes: ["idle"], zh: "嘴角微微笑一下，给紧绷的神经发个安全信号。", en: "Relax your face and smile slightly—it signals calm to your brain." },
    { id: "cas-10", category: "casual", scenes: ["idle"], zh: "每完成一轮专注，都是送给今天自己的小勋章。", en: "Every finished focus round is a small win in the bank." },
];

export function cloneDefaultPhraseDoc() {
    return {
        schemaVersion: 1,
        includeBuiltins: {
            eyecare: true,
            health: true,
            exercise: true,
            casual: true,
        },
        disabledBuiltinIds: [],
        customPhrases: [],
    };
}

export function normalizePhraseDoc(raw) {
    const base = cloneDefaultPhraseDoc();
    if (!raw || typeof raw !== "object" || Array.isArray(raw))
        return base;

    if (raw.includeBuiltins && typeof raw.includeBuiltins === "object") {
        for (const cat of PHRASE_CATEGORIES) {
            if (cat in raw.includeBuiltins)
                base.includeBuiltins[cat] = raw.includeBuiltins[cat] !== false;
        }
    }

    if (Array.isArray(raw.disabledBuiltinIds)) {
        const seen = {};
        for (const id of raw.disabledBuiltinIds) {
            const s = String(id ?? "").trim();
            if (s.length > 0 && !seen[s]) {
                seen[s] = true;
                base.disabledBuiltinIds.push(s);
            }
        }
    }

    if (Array.isArray(raw.customPhrases)) {
        const validScenes = ["shortBreak", "longBreak", "idle"];
        for (let i = 0; i < raw.customPhrases.length; ++i) {
            const item = raw.customPhrases[i];
            if (!item || typeof item !== "object") continue;
            const text = String(item.text ?? "").trim();
            if (text.length === 0) continue;
            const cat = PHRASE_CATEGORIES.indexOf(String(item.category ?? "")) >= 0
                ? String(item.category) : "health";
            const id = String(item.id ?? "").trim() || ("custom-" + (i + 1));
            const scenes = [];
            if (Array.isArray(item.scene)) {
                for (const sc of item.scene) {
                    if (validScenes.indexOf(String(sc)) >= 0 && scenes.indexOf(String(sc)) < 0)
                        scenes.push(String(sc));
                }
            } else if (Array.isArray(item.scenes)) {
                for (const sc of item.scenes) {
                    if (validScenes.indexOf(String(sc)) >= 0 && scenes.indexOf(String(sc)) < 0)
                        scenes.push(String(sc));
                }
            }
            if (scenes.length === 0)
                scenes.push("shortBreak", "longBreak", "idle");
            base.customPhrases.push({
                id,
                category: cat,
                text,
                scene: scenes,
                enabled: item.enabled !== false,
            });
        }
    }

    return base;
}

export function parsePhraseDocument(jsonText) {
    const rawText = String(jsonText ?? "").trim();
    if (rawText.length === 0) {
        return { ok: true, doc: cloneDefaultPhraseDoc(), error: "" };
    }
    try {
        const parsed = JSON.parse(rawText);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
            return {
                ok: false,
                doc: null,
                error: "JSON root must be an object",
            };
        }
        return {
            ok: true,
            doc: normalizePhraseDoc(parsed),
            error: "",
        };
    } catch (err) {
        return {
            ok: false,
            doc: null,
            error: String(err && err.message ? err.message : err),
        };
    }
}

export function serializePhraseDocument(doc) {
    return JSON.stringify(normalizePhraseDoc(doc), null, 2) + "\n";
}

export function buildActivePool(doc, lang, scene, categoryFilter) {
    const normalized = normalizePhraseDoc(doc);
    const isZh = String(lang ?? "").toLowerCase().startsWith("zh");
    const disabledSet = {};
    for (const id of normalized.disabledBuiltinIds)
        disabledSet[id] = true;

    const allEnabled = [];
    for (const item of BUILTIN_PHRASES) {
        if (!normalized.includeBuiltins[item.category]) continue;
        if (disabledSet[item.id]) continue;
        if (categoryFilter && item.category !== categoryFilter) continue;
        allEnabled.push({
            id: item.id,
            category: item.category,
            scenes: item.scenes,
            text: isZh ? item.zh : item.en,
            isCustom: false,
        });
    }

    for (const item of normalized.customPhrases) {
        if (!item.enabled) continue;
        if (categoryFilter && item.category !== categoryFilter) continue;
        allEnabled.push({
            id: item.id,
            category: item.category,
            scenes: item.scene,
            text: item.text,
            isCustom: true,
        });
    }

    if (!scene || allEnabled.length === 0)
        return allEnabled;

    const matched = allEnabled.filter(entry => entry.scenes.indexOf(scene) >= 0);
    return matched.length > 0 ? matched : allEnabled;
}

export function pickNextPhrase(pool, usedIds, rngFn) {
    if (!Array.isArray(pool) || pool.length === 0)
        return { phrase: null, usedIds: [] };
    const rand = typeof rngFn === "function" ? rngFn : Math.random;
    const used = Array.isArray(usedIds) ? usedIds.slice() : [];
    let candidates = pool.filter(item => used.indexOf(item.id) < 0);
    let nextUsed = used;
    if (candidates.length === 0) {
        candidates = pool.slice();
        nextUsed = [];
    }
    const idx = Math.max(0, Math.min(candidates.length - 1, Math.floor(rand() * candidates.length)));
    const picked = candidates[idx];
    nextUsed.push(picked.id);
    return { phrase: picked, usedIds: nextUsed };
}

export function decorateWithPersonality(text, skin, category, lang, enabled) {
    const raw = String(text ?? "").trim();
    if (!enabled || raw.length === 0)
        return raw;
    const isZh = String(lang ?? "").toLowerCase().startsWith("zh");
    if (skin === "cat") {
        if (isZh)
            return /[喵~]$/.test(raw) ? raw : raw.replace(/[。！!？?]$/, "") + " 喵~";
        return /meow/i.test(raw) ? raw : (raw + " ~meow");
    }
    if (skin === "robot") {
        const tag = category === "eyecare"
            ? (isZh ? "[护眼协议] " : "[EYE-CARE] ")
            : (isZh ? "[小伴播报] " : "[BOT] ");
        return raw.startsWith("[") ? raw : (tag + raw);
    }
    if (skin === "glasses") {
        if (isZh)
            return raw.startsWith("小提示") ? raw : ("小提示：" + raw);
        return raw.startsWith("Tip:") ? raw : ("Tip: " + raw);
    }
    if (skin === "ghost") {
        if (isZh)
            return /[叭~]$/.test(raw) ? raw : raw.replace(/[。！!？?]$/, "") + " 叭~";
        return /boo/i.test(raw) ? raw : (raw + " ~boo");
    }
    return raw;
}
