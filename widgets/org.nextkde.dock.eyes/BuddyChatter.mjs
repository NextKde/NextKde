// Independent playful pet chatter, contextual banter, and easter-egg engine for Dock Buddy.
// Strictly separate from BuddyPhrases.mjs (health/eye-care reminders): interactive pet
// chatter focuses on personality, slacking/coder humor, desktop meta jokes, and surprises.

export const VALID_SKINS = ["cat", "robot", "glasses", "ghost"];

export const DEFAULT_CHATTER_DOC = {
    schemaVersion: 1,
    enablePersonaLines: true,
    enableContextLines: true,
    enableEasterEggs: true,
    customLines: [],
};

export const PERSONA_LINES = {
    cat: [
        { id: "cat-01", slot: "喵~", zh: "那个……屏幕上的小箭头跑来跑去，是新的逗猫棒吗喵？", en: "Is that little white cursor arrow a laser pointer for me? ~meow" },
        { id: "cat-02", slot: "摸鱼", zh: "我替你视察过任务栏了，今天适宜理直气壮地摸一会儿鱼喵~", en: "Taskbar inspection complete: officially approved for a 5-minute catnap ~meow" },
        { id: "cat-03", slot: "喵呜", zh: "代码既然已经能跑起来了，就假装没看见那个 Warning 吧喵！", en: "If the code runs, pretend that warning doesn't exist ~meow" },
        { id: "cat-04", slot: "盯~", zh: "盯着空白文档发呆好久了，是不是在用猫猫脑电波写代码？", en: "Staring at a blank page? Trying telepathic coding again? ~meow" },
        { id: "cat-05", slot: "踩奶", zh: "键盘声音啪嗒啪嗒的，本喵也想上去踩两脚帮忙改 Bug 喵~", en: "That mechanical keyboard sounds cozy—let me walk across it to fix your bug ~meow" },
        { id: "cat-06", slot: "哼哼", zh: "浏览器开这么多标签页不卡吗？正好给我留几条当猫抓板喵。", en: "So many browser tabs open… perfect scratching post material ~meow" },
        { id: "cat-07", slot: "罐头", zh: "友情提示：每提交一个干净的 commit，小鱼干基金就 +1 罐喵。", en: "Friendly reminder: every clean commit adds +1 tuna can to my fund ~meow" },
        { id: "cat-08", slot: "洗脸", zh: "哈欠……刚才打了个盹，梦见自己把回收站里的垃圾全踢出来了。", en: "Yawn… dreamed I knocked all the files right out of your Trash bin ~meow" },
        { id: "cat-09", slot: "喵!", zh: "TODO 列表又写“以后再改”？这个“以后”该不会是指下辈子吧喵~", en: "'TODO: fix later' again? Does 'later' mean next lifetime? ~meow" },
        { id: "cat-10", slot: "咕噜", zh: "别光戳我呀，顺着头顶轻轻捋两下，本喵给你发呼噜音效。", en: "Don't just poke—pet the top of my head gently for purr mode ~meow" },
        { id: "cat-11", slot: "抓!", zh: "我发誓我只用掉了你 0.01% 的内存，剩下的全是你的标签页吃掉的！", en: "I swear I only use 0.01% of your RAM—the rest is your browser tabs! ~meow" },
        { id: "cat-12", slot: "歪头", zh: "今天心情怎么样？如果很棒就摸摸我，如果一般我就陪你一起摆烂喵~", en: "How's the mood? Good = pet me; meh = we loaf together on the Dock ~meow" },
    ],
    robot: [
        { id: "bot-01", slot: "BEEP", zh: "[扫描中] 检测到用户正在思考人生，建议投喂咖啡因或点击一下小伴。", en: "[SCAN] User appears lost in thought. Recommend coffee or clicking me." },
        { id: "bot-02", slot: "418", zh: "错误 418：本机是一只茶壶，拒绝编译没有注释的祖传代码。", en: "Error 418: I am a teapot. Refusing to parse uncommented legacy code." },
        { id: "bot-03", slot: "0101", zh: "其实我偷偷数过，你今天敲下的退格键比回车键还多 17% 呢。", en: "Telemetry note: your Backspace count is beating Enter by 17% today." },
        { id: "bot-04", slot: "PING", zh: "内存里全都是你的快捷键记忆，可不可以顺便给我留点缓存空间？", en: "RAM is packed with your open windows—save a few kilobytes for my jokes!" },
        { id: "bot-05", slot: "SYNC", zh: "天线信号满格！今日宇宙广播：Bug 会在你去倒水的时候自己消失。", en: "Antenna at 100%! Cosmic forecast: that bug vanishes right after you step away." },
        { id: "bot-06", slot: "OK!", zh: "已完成今日份情绪价值计算：你比昨天的版本稳定提升了 2.4%。", en: "Mood benchmark complete: you're running 2.4% smoother than yesterday's build." },
        { id: "bot-07", slot: "MOD", zh: "我住在这个发光矩形的底层像素里，靠电费和你的好心情维持运转。", en: "Living inside a glowing rectangle powered by watts and your good vibes." },
        { id: "bot-08", slot: "ZAP", zh: "如果遇到死循环别慌，按逻辑来说，它总有把电耗完的那一天。", en: "Stuck in an infinite loop? Technically it'll stop once the battery runs out." },
        { id: "bot-09", slot: "LOG", zh: "[日志] 刚刚试图沿 Dock 边缘爬行，但玻璃反光太滑了，滑倒 1 次。", en: "[LOG] Attempted to climb the Dock edge. Glass shader too slick. Slipped x1." },
        { id: "bot-10", slot: "BUFF", zh: "已为你挂载隐藏增益：+10% 灵感暴击，-20% 对报错的暴躁值。", en: "Buff applied: +10% inspiration crit, -20% stack-trace rage." },
        { id: "bot-11", slot: "ACK", zh: "收到双连击指令！虽然我也不知道要干嘛，但先亮一下天线表示尊敬。", en: "Double-click acknowledged! Not sure what for, so here's an antenna blink." },
        { id: "bot-12", slot: "IDLE", zh: "把鼠标拖到我头顶晃一晃试试？我的陀螺仪可敏锐了。", en: "Try shaking the cursor near me—my gyro sensors get dizzy super fast." },
    ],
    glasses: [
        { id: "gls-01", slot: "推镜", zh: "推了推眼镜：从像素排布来看，今天是个适合一口气搞定小目标的日子。", en: "Adjusts glasses: pixel alignment suggests a great day to ship one neat win." },
        { id: "gls-02", slot: "灵感", zh: "先别急着重写整个架构，喝口可乐，没准只需要改两行参数。", en: "Before rewriting the whole architecture, check if it's just a two-line tweak." },
        { id: "gls-03", slot: "嗯哼", zh: "我翻遍了桌面的小纸条，发现最难的从来不是写代码，而是给变量起名。", en: "Still true: the hardest problem in computer science is naming things." },
        { id: "gls-04", slot: "茶~", zh: "你对着那个闪烁的光标看了整整三分钟，光标已经开始得意了。", en: "You've stared at that blinking cursor for three minutes—it's winning." },
        { id: "gls-05", slot: "记录", zh: "友情提醒：准备 git push 之前，先深吸一口气祈祷一次绿灯。", en: "Pre-push ritual: take a deep breath and send good energy to the CI pipeline." },
        { id: "gls-06", slot: "翻页", zh: "今天的桌面真整洁——好吧，我指至少 Dock 这一条看起来很讲究。", en: "Super tidy desktop! Well, at least this Dock strip looks immaculate." },
        { id: "gls-07", slot: "思考", zh: "如果“改一处坏三处”是宇宙定律，那我们现在属于正常守恒状态。", en: "If fixing one bug spawns two more, we are merely obeying conservation laws." },
        { id: "gls-08", slot: "妙啊", zh: "突然发现我两片镜片都盯着你，简直像桌面版的随身小教练。", en: "Both lenses locked on—think of me as your pocket-sized desktop cheerleader." },
        { id: "gls-09", slot: "备忘", zh: "刚想出来一个绝妙的点子……等等，刚才鼠标晃太快让我给忘了。", en: "Just had a brilliant idea… wait, you moved the mouse too fast and I lost it." },
        { id: "gls-10", slot: "赞!", zh: "写完这一小段就给自己点个赞吧，哪怕只是把注释写顺了也算赢。", en: "Give yourself credit for every tiny step—even cleaning up one messy comment." },
        { id: "gls-11", slot: "观察", zh: "把窗口切来切去的节奏挺像打节奏音游，可惜我只负责伴舞。", en: "Your Alt-Tab cadence feels like a rhythm game. Sadly I can only nod along." },
        { id: "gls-12", slot: "嘿!", zh: "偷偷说一句，我是四个皮肤里视野最清楚的，连你的拼写小错都能看见。", en: "Between us: with these specs, I spot your typos before the linter does." },
    ],
    ghost: [
        { id: "gho-01", slot: "呼~", zh: "嘿嘿，我在透明图层下面飘来飘去，系统管理器根本抓不到我叭~", en: "Hehe, floating under the glass layer—System Monitor can't catch me ~boo" },
        { id: "gho-02", slot: "飘~", zh: "别怕别怕，我是一只只吃无聊和坏情绪的乖幽灵，不吓人的叭~", en: "Don't be spooked! I'm a friendly ghost who only snacks on boredom ~boo" },
        { id: "gho-03", slot: "隐身", zh: "如果老板或同学突然路过，我可以借你一秒钟的“幽灵隐身术”叭！", en: "Need stealth mode? Lending you 1 second of Ghost Invisibility ~boo" },
        { id: "gho-04", slot: "哇!", zh: "刚才路过回收站，听见里面被删掉的草稿还在偷偷唱情歌叭~", en: "Floated past the Trash bin—an old deleted draft was humming a ballad ~boo" },
        { id: "gho-05", slot: "浮游", zh: "当一只小幽灵真好，不用打卡、不用写周报，只要扒在 Dock 上晃悠。", en: "Ghost life perks: zero standups, zero timesheets, 100% Dock floating ~boo" },
        { id: "gho-06", slot: "嘻嘻", zh: "我发誓刚才真的没有帮你偷偷按错快捷键……大概没有吧叭~", en: "I promise I did NOT nudge your shortcut keys just now… probably ~boo" },
        { id: "gho-07", slot: "害羞", zh: "戳我的时候轻点嘛，幽灵虽然没有实体，脸颊也是会害羞红的叭~", en: "Gentle pokes please—ghosts may be weightless, but my cheeks still blush ~boo" },
        { id: "gho-08", slot: "Boo!", zh: "哇——！……咦，没吓到你吗？那我换个可爱点的表情再吓一次叭。", en: "BOO! …Wait, not scary? Let me try a cuter face next time ~boo" },
        { id: "gho-09", slot: "夜巡", zh: "不管桌面换什么壁纸，我都自备小夜灯模式，保证永远不丢叭~", en: "No matter what wallpaper you pick, I stay glowy so you never lose me ~boo" },
        { id: "gho-10", slot: "咻~", zh: "刚刚顺着网线去外面兜了一圈，还是你这块屏幕里暖和叭。", en: "Took a quick float down the fiber cable—still coziest right here on your screen ~boo" },
        { id: "gho-11", slot: "发呆", zh: "把烦心事打包交给我，我飘去窗口外面帮你丢进赛博黑洞叭~", en: "Hand me your worries—I'll float outside the window and toss them into the void ~boo" },
        { id: "gho-12", slot: "嘿!", zh: "你要是不理我，我就要在你的任务栏里变成一团像素云了哦叭~", en: "Ignore me too long and I'll turn into a sleepy pixel cloud on your Dock ~boo" },
    ],
};

export const CONTEXT_LINES = {
    lateNight: [
        { id: "ctx-night-1", slot: "夜猫", zh: "深夜限定皮肤上线！这时候还醒着的人类，多半在跟灵感死磕吧。", en: "Midnight shift unlocked! Only night owls and stubborn geniuses are up now." },
        { id: "ctx-night-2", slot: "zZ", zh: "月亮都挂在天上了，桌面上的像素都在打哈欠咯~", en: "Even the pixels on your wallpaper are yawning under the moon." },
        { id: "ctx-night-3", slot: "夜宵", zh: "凌晨的屏幕格外亮，小心被我抓到在偷偷点夜宵外卖！", en: "Late-night glow detected—are we sneaking a midnight snack order?" },
    ],
    lunch: [
        { id: "ctx-lunch-1", slot: "干饭", zh: "干饭雷达滴滴作响！中午打算吃点什么好吃的犒劳自己？", en: "Lunch radar pinging! What delicious fuel are we getting today?" },
        { id: "ctx-lunch-2", slot: "饿啦", zh: "到了饭点啦，哪怕写不出下一行，先喂饱肚子思路自然会来~", en: "Mealtime! Good ideas show up way faster on a full stomach." },
    ],
    dinner: [
        { id: "ctx-din-1", slot: "开饭", zh: "晚风和饭香同时上线！今天任务清得差不多了就可以准备收工啦。", en: "Dinner hour! Wrap up one last tiny thing and go enjoy the evening." },
        { id: "ctx-din-2", slot: "夕阳", zh: "傍晚的色调最温柔，记得给自己挑一顿合胃口的晚饭~", en: "Golden-hour vibes—treat yourself to a proper dinner tonight." },
    ],
    mondayMorning: [
        { id: "ctx-mon-1", slot: "周一", zh: "周一开机仪式：先深吸一口气，让小伴替你挡住一半周一怨气！", en: "Monday boot ritual: let me absorb half of your Monday grogginess!" },
        { id: "ctx-mon-2", slot: "加油", zh: "新的一周开张大吉！今天先挑最顺手的小事开个好头吧。", en: "Fresh week! Kick things off with the easiest, most satisfying win." },
    ],
    fridayAfternoon: [
        { id: "ctx-fri-1", slot: "周五!", zh: "空气里已经有周末的味道了！周五下午的部署记得格外温柔一点~", en: "Weekend vibes detected! Be extra gentle with any Friday afternoon deploys." },
        { id: "ctx-fri-2", slot: "冲鸭", zh: "撑过最后这一小段，周末的快乐就正式签收啦！", en: "One final stretch and the weekend officially belongs to you!" },
    ],
    weekend: [
        { id: "ctx-wkd-1", slot: "周末", zh: "周末还打开电脑，不是在折腾心爱的项目，就是在快乐冲浪吧？", en: "Online on the weekend—either building a passion project or vibing!" },
        { id: "ctx-wkd-2", slot: "悠闲", zh: "周末节奏调成 0.5 倍速，想玩就玩、想发呆就陪你发呆~", en: "Weekend mode set to 0.5x chill speed. Zero rush today!" },
    ],
    music: [
        { id: "ctx-mus-1", slot: "♫~", zh: "这首「{track}」节奏不错诶，小伴的耳朵和头都在跟着晃！", en: "'{track}' has a great groove—my ears are bouncing along!" },
        { id: "ctx-mus-2", slot: "打Call", zh: "一边放着「{track}」一边干活，效率直接加了个 BGM 光环♪", en: "Working with '{track}' as your soundtrack gives an instant +20% vibe buff ♪" },
    ],
    rain: [
        { id: "ctx-rain-1", slot: "听雨", zh: "外面下雨淅淅沥沥的，待在温暖屏幕里的感觉反而特别安心呢 ☂", en: "Rain outside makes this glowing desk nook feel twice as cozy ☂" },
        { id: "ctx-rain-2", slot: "☂~", zh: "听着雨声配一点热饮，连键盘敲击声都变得像白噪音了。", en: "Raindrops outside + keyboard taps inside = top-tier cozy ASMR." },
    ],
    hot: [
        { id: "ctx-hot-1", slot: "嘶哈", zh: "哇，CPU 都飙到 {cpu}% 了！你这是在炼丹还是在跑什么神秘大工程？", en: "Whoa, CPU at {cpu}%! Are we compiling the universe over here?" },
        { id: "ctx-hot-2", slot: "好烫", zh: "机箱暖呼呼的，都快够本小伴在上面摊个赛博荷包蛋了！", en: "Running toasty warm—almost hot enough to fry a tiny cyber egg!" },
    ],
};

export const COMBO_EASTER_EGGS = {
    3: [
        { id: "cmb-3-1", slot: "诶?!", zh: "连戳三下是暗号吗？莫非你其实很想听本小伴讲个冷笑话~", en: "Three clicks—is that our secret knock? Want a terrible pun?" },
        { id: "cmb-3-2", slot: "哇哦", zh: "三连击收到！你今天的手速挺快呀，平时练过音游吧？", en: "3x combo! Fast fingers—been practicing rhythm games?" },
    ],
    5: [
        { id: "cmb-5-1", slot: "停停!", zh: "五连击警告！再这样一直戳我，明天起就要收像素磨损费和小鱼干税了哦！", en: "5x combo alert! Keep poking and I'm charging pixel-wear rent!" },
        { id: "cmb-5-2", slot: "(°Д°)", zh: "喂喂，五连双击啦！你是把小伴当成桌面机械轴试轴器了吗？！", en: "5x combo?! Am I a mechanical switch tester to you?!" },
    ],
    7: [
        { id: "cmb-7-1", slot: "★SSR", zh: "✨ 隐藏七连击解锁！(ﾉ>ω<)ﾉ 本小伴宣布今天你的“无 Bug 幸运值”已拉满！", en: "✨ 7x SECRET COMBO! (ﾉ>ω<)ﾉ Max No-Bug Luck granted for today!" },
        { id: "cmb-7-2", slot: "彩蛋!", zh: "🎉 叮咚！触发隐藏小剧场：其实整个桌面都是小伴用毛线球织出来的（才怪）~", en: "🎉 Secret skit unlocked: Plot twist—I knitted this entire desktop out of yarn!" },
    ],
};

export const PET_AFTER_GRUMPY_EGGS = [
    { id: "pgr-1", slot: "哼♥", zh: "哼……本来还在生闷气的，看你顺毛这么诚恳，就勉强原谅你一半吧！", en: "Hmph… I was mad, but those head-pats are suspiciously convincing ♥" },
    { id: "pgr-2", slot: "呼噜♥", zh: "别以为摸摸头就能收买我——好吧，其实还真挺管用的喵♥", en: "Don't think head-pats can bribe me—okay fine, it totally worked ♥" },
    { id: "pgr-3", slot: "好啦", zh: "嘴上说着别戳啦，结果被顺毛两下耳朵就又竖起来了……真没出息！", en: "Told myself to stay grumpy, yet two pets later I'm purring again…" },
];

export const DIZZY_EGGS = [
    { id: "diz-1", slot: "@.@", zh: "哇啊啊鼠标晃得太快啦！整个 Dock 都在天旋地转，看我眼里的蚊香圈……", en: "Whoa too fast! The whole Dock is spinning—look at my spiral eyes @.@" },
    { id: "diz-2", slot: "晕~", zh: "停停停！你是想用光标把我甩成赛博棉花糖吗？！", en: "Stahp! Trying to spin me into digital cotton candy?!" },
    { id: "diz-3", slot: "转圈", zh: "报告：前庭系统暂时离线 2 秒，我现在看到两个你和八个浏览器图标！", en: "Report: balance module offline 2s. Seeing double cursors everywhere!" },
];

export const PET_HAPPY_LINES = [
    { id: "pet-1", slot: "♥", zh: "呼噜呼噜~ 头顶顺毛力道刚刚好，整只小伴都要融化在 Dock 里啦 ♥", en: "Purrr~ That head-pat rhythm is pure perfection ♥" },
    { id: "pet-2", slot: "♥", zh: "嘿嘿，被夸奖摸头的时候，其实耳朵会偷偷抖两下哦 ♥", en: "Hehe, my ears totally wiggle when you pet me like that ♥" },
    { id: "pet-3", slot: "♥", zh: "好感度 +10！今天的 Bug 退散光环由本小伴亲自给你续费~", en: "Affection +10! Renewing your No-Bug aura right now ♥" },
    { id: "pet-4", slot: "♥", zh: "再多摸两下吧，本小伴可以允许你把烦心事暂时寄存我这儿 ♥", en: "Keep petting—you can leave your worries with me for a bit ♥" },
];

export const GRUMPY_EGGS = [
    { id: "grp-1", slot: "💢", zh: "💢 哼！！一直戳一直戳，我真的生气鼓成河豚了！（轻轻摸头才哄得好）", en: "💢 Hmph!! Stop poking me—I'm officially grumpy! (Gentle head-pats help)" },
    { id: "grp-2", slot: "💢", zh: "💢 警告：小伴脾气指数已爆表！再不停手我就把小爪子收起来不理你了！", en: "💢 Alert: Grumpiness at 100%! Pet my head gently if you want forgiveness!" },
    { id: "grp-3", slot: "💢", zh: "💢 ……别戳脸颊啦！看我皱起来的八字眉，除非顺毛摸头三秒钟！", en: "💢 Quit booping my cheeks! See these angry brows? Head-pats required!" },
];

export const FEED_EGGS = {
    cat: [
        { id: "feed-cat-1", slot: "🐟", zh: "🐟 哇！捕获投喂的一整条香煎小鱼干！咔嚓咔嚓嚼得超满足喵 ♥", en: "🐟 Yay! A crispy pixel anchovy treat! Crunch crunch ~meow ♥" },
        { id: "feed-cat-2", slot: "🐟", zh: "🍨 是隐藏款金枪鱼肉泥冻干！本喵宣布你是全桌面最慷慨的铲屎官！", en: "🍨 Limited-edition tuna puree! You're officially the best human on this desktop!" },
    ],
    robot: [
        { id: "feed-bot-1", slot: "⚡", zh: "⚡ 接收到 100W 赛博快充零食！核心幸福度瞬间拉满 100%！", en: "⚡ 100W cyber-snack received! Core happiness recharged to 100%!" },
        { id: "feed-bot-2", slot: "⚡", zh: "🔋 咬一口香脆内存条味能量棒——算力满满，继续替你守望桌面！", en: "🔋 Crunchy RAM-flavored energy bar consumed—all circuits buzzing!" },
    ],
    glasses: [
        { id: "feed-gls-1", slot: "☕", zh: "☕ 哇，刚冲好的冰美式投喂！眼镜片上的反光都亮了三分~", en: "☕ Fresh iced Americano delivered! My lenses just leveled up!" },
        { id: "feed-gls-2", slot: "☕", zh: "🍵 谢谢投喂的乌龙热茶和曲奇！灵感电量回血完毕！", en: "🍵 Oolong tea & butter cookie received! Inspiration bar refilled!" },
    ],
    ghost: [
        { id: "feed-gho-1", slot: "🍬", zh: "🍬 啊呜！吞掉一颗发光月光棉花糖，幽灵体态变得更蓬松了叭 ♥", en: "🍬 Nom! Ate a glowing moonlit cotton candy—feeling extra fluffy ~boo ♥" },
        { id: "feed-gho-2", slot: "🍬", zh: "🍭 收到彩虹像素糖果！今晚巡逻任务栏时都会带甜味叭~", en: "🍭 Rainbow pixel candy! My Dock patrols taste sweet tonight ~boo!" },
    ],
};

export const SPECIAL_DATE_EGGS = {
    "1-1": { id: "date-0101", slot: "新年!", zh: "🎆 新年快乐！新的一年愿望很简单：代码少报错，心情常冒泡！", en: "🎆 Happy New Year! Wishing you fewer bugs and brighter days!" },
    "4-1": { id: "date-0401", slot: "骗你的", zh: "🤡 愚人节彩蛋：刚才系统偷偷把你的字体换成了 Comic Sans——骗你的啦！", en: "🤡 April Fools! I switched your system font to Comic Sans—just kidding!" },
    "10-24": { id: "date-1024", slot: "1024!", zh: "🎉 1024 程序员节彩蛋！今天所有编译祈祷默认享受双倍绿灯加成！", en: "🎉 1024 Coder's Day! Double green-build luck activated all day!" },
    "11-11": { id: "date-1111", slot: "11:11", zh: "🛍️ 双十一特别播报：购物车清空了吗？别忘了给小伴留一份电子小鱼干！", en: "🛍️ 11/11 Special: Checked out your cart yet? Save a pixel treat for me!" },
    "12-25": { id: "date-1225", slot: "圣诞!", zh: "🎄 叮叮当！圣诞彩蛋掉落：袜子里塞不下主机，就塞进一句好心情吧~", en: "🎄 Merry Christmas! Couldn't fit a GPU in the stocking, so here's cheer!" },
};

export const MAGIC_TIME_EGGS = {
    "00:00": { id: "time-0000", slot: "零点!", zh: "🕛 零点整！灰姑娘的马车变成南瓜了，你的电脑怎么还没睡呀？", en: "🕛 Midnight sharp! Pumpkins are out—why is your screen still glowing?" },
    "10:24": { id: "time-1024", slot: "10:24", zh: "⚡ 恰好 10:24！捕获一只二进制幸运时刻，今日 Commit 必一次过审！", en: "⚡ 10:24 AM/PM! Binary lucky minute captured—commits shall pass cleanly!" },
    "11:11": { id: "time-1111", slot: "11:11", zh: "✨ 11:11 许愿时刻！快想一个愿望，小伴在 Dock 上替你按住~", en: "✨ 11:11! Make a wish—I'll hold it safe on the Dock for you~" },
    "13:14": { id: "time-1314", slot: "13:14", zh: "💫 13:14 刚好被你点到啦！小伴今天也会一直陪在你屏幕底边哦~", en: "💫 Caught 13:14 right on cue! Happy to keep hanging out on your Dock~" },
    "22:22": { id: "time-2222", slot: "22:22", zh: "🌙 22:22 四个 2！猫猫叠叠乐完成，今晚适合早点钻被窝~", en: "🌙 22:22! Quad-twos stacked—cosmic sign for a cozy night ahead~" },
};

export const FORTUNE_SLIPS = [
    { id: "for-1", slot: "上上签", zh: "🎋 今日赛博签【上上签】：宜大胆重构、试新点子；忌和钻牛角尖的样式较劲。", en: "🎋 Cyber Fortune [SSR]: Great day for bold refactors; avoid fighting CSS." },
    { id: "for-2", slot: "大吉", zh: "🎋 今日赛博签【大吉】：宜单曲循环写顺手的事；忌不保存就猛按快捷键。", en: "🎋 Cyber Fortune [Lucky]: Great for flow state on favorite songs; save often!" },
    { id: "for-3", slot: "中吉", zh: "🎋 今日赛博签【中吉】：宜喝杯好喝的再回头看卡点；忌连续一小时不抬头。", en: "🎋 Cyber Fortune [Good]: Step back for a drink to spot the hidden clue." },
    { id: "for-4", slot: "小吉", zh: "🎋 今日赛博签【小吉】：宜清理三个旧标签页；小伴就在左下角替你加油。", en: "🎋 Cyber Fortune [Nice]: Close 3 stale tabs for an instant mood boost!" },
];

export const RARE_RANDOM_EGGS = [
    { id: "rare-bsod", slot: "假蓝屏", zh: "⚠️ 警告：检测到桌面可爱度溢出，系统决定暂停严肃 3 秒钟……好啦恢复正常！", en: "⚠️ WARNING: Cutie overflow detected. Suspending seriousness for 3s… all good!" },
    { id: "rare-coffee", slot: "☕+", zh: "✨ 掉落隐藏补给：一只虚拟冰美式 / 热奶茶，点击即可在心理上续命成功！", en: "✨ Rare drop: +1 virtual iced latte / milk tea. Morale restored!" },
    { id: "rare-catkey", slot: "键盘?", zh: "asdfjkl;;'……抱歉！刚才我以为指针是虫子，一爪子扑到键盘上了！", en: "asdfjkl;;'… oops! Thought your cursor was a moth and pounced the keys!" },
    { id: "rare-matrix", slot: "黑客?", zh: "🕶️ 偷偷告诉你：其实你看到的图标全都是绿色的 0 和 1，只有我是彩色的。", en: "🕶️ Secret: everything else is green 0s and 1s—only I render in full color." },
];

export function cloneDefaultChatterDoc() {
    return {
        schemaVersion: 1,
        enablePersonaLines: true,
        enableContextLines: true,
        enableEasterEggs: true,
        customLines: [],
    };
}

export function normalizeChatterDoc(raw) {
    const base = cloneDefaultChatterDoc();
    if (!raw || typeof raw !== "object" || Array.isArray(raw))
        return base;

    base.enablePersonaLines = raw.enablePersonaLines !== false;
    base.enableContextLines = raw.enableContextLines !== false;
    base.enableEasterEggs = raw.enableEasterEggs !== false;

    if (Array.isArray(raw.customLines)) {
        for (let i = 0; i < raw.customLines.length; ++i) {
            const item = raw.customLines[i];
            if (!item || typeof item !== "object") continue;
            const text = String(item.text ?? "").trim();
            if (text.length === 0) continue;
            const rawSkin = String(item.skin ?? "all");
            const skin = (rawSkin === "all" || VALID_SKINS.indexOf(rawSkin) >= 0) ? rawSkin : "all";
            const id = String(item.id ?? "").trim() || ("custom-chat-" + (i + 1));
            base.customLines.push({
                id,
                text,
                skin,
                enabled: item.enabled !== false,
            });
        }
    }
    return base;
}

export function parseChatterDocument(jsonText) {
    const rawText = String(jsonText ?? "").trim();
    if (rawText.length === 0) {
        return { ok: true, doc: cloneDefaultChatterDoc(), error: "" };
    }
    try {
        const parsed = JSON.parse(rawText);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
            return { ok: false, doc: null, error: "JSON root must be an object" };
        }
        return { ok: true, doc: normalizeChatterDoc(parsed), error: "" };
    } catch (err) {
        return { ok: false, doc: null, error: String(err && err.message ? err.message : err) };
    }
}

export function serializeChatterDocument(doc) {
    return JSON.stringify(normalizeChatterDoc(doc), null, 2) + "\n";
}

export function createState() {
    return {
        usedIds: [],
        comboCount: 0,
        lastInteractMs: 0,
        lastMagicMinuteKey: "",
        lastDateEggKey: "",
    };
}

function pickFromBag(pool, usedIds, rand) {
    if (!Array.isArray(pool) || pool.length === 0)
        return { item: null, usedIds: Array.isArray(usedIds) ? usedIds.slice() : [] };
    const used = Array.isArray(usedIds) ? usedIds.slice() : [];
    let candidates = pool.filter(entry => used.indexOf(entry.id) < 0);
    let nextUsed = used;
    if (candidates.length === 0) {
        candidates = pool.slice();
        nextUsed = [];
    }
    const idx = Math.max(0, Math.min(candidates.length - 1, Math.floor(rand() * candidates.length)));
    const picked = candidates[idx];
    nextUsed.push(picked.id);
    if (nextUsed.length > 80)
        nextUsed = nextUsed.slice(nextUsed.length - 40);
    return { item: picked, usedIds: nextUsed };
}

function pad2(n) {
    const v = Math.max(0, Math.floor(Number(n) || 0));
    return (v < 10 ? "0" : "") + v;
}

function formatLineText(item, ctx, isZh) {
    let text = item.raw ? item.text : (isZh ? item.zh : item.en);
    const track = String(ctx.trackTitle ?? "").trim() || (isZh ? "这首歌" : "this track");
    const cpu = Math.round(Number(ctx.cpuPct ?? 85));
    return String(text)
        .replace(/\{track\}/g, track)
        .replace(/\{cpu\}/g, String(cpu));
}

function buildContextCandidates(ctx) {
    const out = [];
    const hour = Number(ctx.hour ?? 12);
    const minute = Number(ctx.minute ?? 0);
    const weekday = Number(ctx.weekday ?? 3);

    if (hour >= 23 || hour < 5)
        out.push(...CONTEXT_LINES.lateNight);
    if ((hour === 11 && minute >= 30) || hour === 12 || (hour === 13 && minute <= 15))
        out.push(...CONTEXT_LINES.lunch);
    if ((hour === 17 && minute >= 30) || hour === 18 || (hour === 19 && minute <= 30))
        out.push(...CONTEXT_LINES.dinner);
    if (weekday === 1 && hour < 12)
        out.push(...CONTEXT_LINES.mondayMorning);
    if (weekday === 5 && hour >= 14)
        out.push(...CONTEXT_LINES.fridayAfternoon);
    if (weekday === 0 || weekday === 6)
        out.push(...CONTEXT_LINES.weekend);
    if (ctx.playingMusic)
        out.push(...CONTEXT_LINES.music);
    if (ctx.rainyState)
        out.push(...CONTEXT_LINES.rain);
    if (ctx.hotState)
        out.push(...CONTEXT_LINES.hot);
    return out;
}

function rollRandomEasterEgg(isZh, rand) {
    const roll = rand();
    if (roll < 0.34) {
        const slip = FORTUNE_SLIPS[Math.floor(rand() * FORTUNE_SLIPS.length) % FORTUNE_SLIPS.length];
        return { text: isZh ? slip.zh : slip.en, slot: slip.slot };
    }
    if (roll < 0.54) {
        const face = 1 + (Math.floor(rand() * 6) % 6);
        return {
            slot: "🎲 " + face,
            text: isZh
                ? ("🎲 赛博骰子掷出了「" + face + " 点」！" + (face >= 5 ? "欧气爆棚，宜直接开干！" : (face <= 2 ? "低调蓄力中，适合摸鱼攒大招。" : "稳稳当当的好点数~")))
                : ("🎲 Rolled a " + face + "! " + (face >= 5 ? "Crit luck—ship it!" : "Steady roll, steady pace~")),
        };
    }
    if (roll < 0.72) {
        const heads = rand() >= 0.5;
        return {
            slot: heads ? "正面!" : "反面!",
            text: isZh
                ? ("🪙 替你抛了枚硬币：是「" + (heads ? "正面" : "反面") + "」！心里刚才已经默默选好答案了吧？")
                : ("🪙 Coin flip landed on " + (heads ? "HEADS" : "TAILS") + "! Did you already know which one you hoped for?"),
        };
    }
    const rare = RARE_RANDOM_EGGS[Math.floor(rand() * RARE_RANDOM_EGGS.length) % RARE_RANDOM_EGGS.length];
    return { text: isZh ? rare.zh : rare.en, slot: rare.slot };
}

export function pickPetDialogue(rawDoc, rawCtx, rawState, rngFn) {
    const doc = normalizeChatterDoc(rawDoc);
    const ctx = rawCtx && typeof rawCtx === "object" ? rawCtx : {};
    const prev = rawState && typeof rawState === "object" ? rawState : createState();
    const state = {
        usedIds: Array.isArray(prev.usedIds) ? prev.usedIds.slice() : [],
        comboCount: Number(prev.comboCount ?? 0),
        lastInteractMs: Number(prev.lastInteractMs ?? 0),
        lastMagicMinuteKey: String(prev.lastMagicMinuteKey ?? ""),
        lastDateEggKey: String(prev.lastDateEggKey ?? ""),
    };

    const rand = typeof rngFn === "function" ? rngFn : Math.random;
    const isZh = String(ctx.lang ?? "zh-CN").toLowerCase().startsWith("zh");
    const skin = VALID_SKINS.indexOf(String(ctx.skin ?? "cat")) >= 0 ? String(ctx.skin) : "cat";
    const trigger = String(ctx.trigger ?? "doubleClick");
    const nowMs = Number.isFinite(Number(ctx.nowMs)) ? Number(ctx.nowMs) : Date.now();

    // Update combo state for rapid double-clicks or right-zone clicks
    if (trigger === "doubleClick" || trigger === "idleClick") {
        if (state.lastInteractMs > 0 && nowMs - state.lastInteractMs <= 15000)
            state.comboCount = (state.comboCount >= 7 ? 1 : state.comboCount + 1);
        else
            state.comboCount = 1;
        state.lastInteractMs = nowMs;
    }

    // 1. Direct interaction triggers & easter eggs
    if (trigger === "pet") {
        const pick = pickFromBag(PET_HAPPY_LINES, state.usedIds, rand);
        state.usedIds = pick.usedIds;
        return {
            text: isZh ? pick.item.zh : pick.item.en,
            slotReaction: pick.item.slot,
            isEasterEgg: false,
            tag: "pet",
            state,
        };
    }
    if (trigger === "grumpy") {
        const pick = pickFromBag(GRUMPY_EGGS, state.usedIds, rand);
        state.usedIds = pick.usedIds;
        return {
            text: isZh ? pick.item.zh : pick.item.en,
            slotReaction: pick.item.slot,
            isEasterEgg: true,
            tag: "easter",
            state,
        };
    }
    if (trigger === "feed") {
        const feedPool = FEED_EGGS[skin] || FEED_EGGS.cat;
        const pick = pickFromBag(feedPool, state.usedIds, rand);
        state.usedIds = pick.usedIds;
        return {
            text: isZh ? pick.item.zh : pick.item.en,
            slotReaction: pick.item.slot,
            isEasterEgg: true,
            tag: "easter",
            state,
        };
    }
    if (trigger === "middleEgg") {
        const rare = rollRandomEasterEgg(isZh, rand);
        return {
            text: rare.text,
            slotReaction: rare.slot,
            isEasterEgg: true,
            tag: "easter",
            state,
        };
    }

    if (doc.enableEasterEggs) {
        if (trigger === "petAfterGrumpy") {
            const pick = pickFromBag(PET_AFTER_GRUMPY_EGGS, state.usedIds, rand);
            state.usedIds = pick.usedIds;
            return {
                text: isZh ? pick.item.zh : pick.item.en,
                slotReaction: pick.item.slot,
                isEasterEgg: true,
                tag: "easter",
                state,
            };
        }
        if (trigger === "dizzy") {
            const pick = pickFromBag(DIZZY_EGGS, state.usedIds, rand);
            state.usedIds = pick.usedIds;
            return {
                text: isZh ? pick.item.zh : pick.item.en,
                slotReaction: pick.item.slot,
                isEasterEgg: true,
                tag: "easter",
                state,
            };
        }

        // Combo escalation (3 / 5 / 7)
        if ((trigger === "doubleClick" || trigger === "idleClick") && COMBO_EASTER_EGGS[state.comboCount]) {
            const comboPool = COMBO_EASTER_EGGS[state.comboCount];
            const pick = pickFromBag(comboPool, state.usedIds, rand);
            state.usedIds = pick.usedIds;
            if (state.comboCount >= 7) state.comboCount = 0;
            return {
                text: isZh ? pick.item.zh : pick.item.en,
                slotReaction: pick.item.slot,
                isEasterEgg: true,
                tag: "easter",
                state,
            };
        }

        // Magic clock minute (e.g. 10:24, 11:11, 13:14, 22:22, 00:00) once per matching minute
        if (ctx.hour !== undefined && ctx.minute !== undefined) {
            const hhmm = pad2(ctx.hour) + ":" + pad2(ctx.minute);
            const datePart = (ctx.month ?? "") + "-" + (ctx.day ?? "");
            const minuteKey = datePart + " " + hhmm;
            if (MAGIC_TIME_EGGS[hhmm] && state.lastMagicMinuteKey !== minuteKey) {
                state.lastMagicMinuteKey = minuteKey;
                const egg = MAGIC_TIME_EGGS[hhmm];
                return {
                    text: isZh ? egg.zh : egg.en,
                    slotReaction: egg.slot,
                    isEasterEgg: true,
                    tag: "easter",
                    state,
                };
            }
        }

        // Special calendar date once per day
        if (ctx.month !== undefined && ctx.day !== undefined) {
            const dKey = Number(ctx.month) + "-" + Number(ctx.day);
            if (SPECIAL_DATE_EGGS[dKey] && state.lastDateEggKey !== dKey) {
                state.lastDateEggKey = dKey;
                const egg = SPECIAL_DATE_EGGS[dKey];
                return {
                    text: isZh ? egg.zh : egg.en,
                    slotReaction: egg.slot,
                    isEasterEgg: true,
                    tag: "easter",
                    state,
                };
            }
        }

        // Rare ~15% surprise SSR easter egg on intentional clicks
        if ((trigger === "doubleClick" || trigger === "idleClick" || trigger === "hoverNext" || trigger === "test")
                && rand() < 0.15) {
            const rare = rollRandomEasterEgg(isZh, rand);
            return {
                text: rare.text,
                slotReaction: rare.slot,
                isEasterEgg: true,
                tag: "easter",
                state,
            };
        }
    }

    // 2. Build normal dialogue pool (user custom lines + persona + context)
    const pool = [];
    for (const c of doc.customLines) {
        if (!c.enabled) continue;
        if (c.skin !== "all" && c.skin !== skin) continue;
        pool.push({ id: c.id, text: c.text, raw: true, slot: isZh ? "✨" : "✨", tag: "custom" });
    }
    if (doc.enablePersonaLines) {
        for (const p of (PERSONA_LINES[skin] || PERSONA_LINES.cat))
            pool.push(Object.assign({ tag: "persona" }, p));
    }
    if (doc.enableContextLines) {
        for (const cx of buildContextCandidates(ctx))
            pool.push(Object.assign({ tag: "context" }, cx));
    }

    // Fallback to persona lines if user disabled everything and has no custom lines
    if (pool.length === 0) {
        for (const p of (PERSONA_LINES[skin] || PERSONA_LINES.cat))
            pool.push(Object.assign({ tag: "persona" }, p));
    }

    const picked = pickFromBag(pool, state.usedIds, rand);
    state.usedIds = picked.usedIds;
    const item = picked.item;
    return {
        text: formatLineText(item, ctx, isZh),
        slotReaction: item.slot || (isZh ? "✨" : "✨"),
        isEasterEgg: false,
        tag: item.tag || "persona",
        state,
    };
}
