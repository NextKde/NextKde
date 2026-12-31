# 可更新的应用目录

[English](SignedCatalog.md)

应用名单与安装后端分开。官方投稿仓库为 [NextKde/appCatalog](https://github.com/NextKde/appCatalog)。
正常模式下，应用包和目录都必须通过 GitHub 的正式稳定 Release 发布；安装包不接受 raw URL、脚本安装命令、其他托管平台或任意下载地址。

## 投稿、运行库与多语言

开发者在自己的 GitHub Release 发布安装包和带 SHA-256 的发行清单，再向 appCatalog 提交条目。维护者审核并发布签名目录后，客户端刷新即可发现；每个新版都要提交目录 PR，固定版本、原始发行清单和可选开发者签名；仅发布上游 Release 不会自动上架。详见[投稿说明](https://github.com/NextKde/appCatalog/blob/main/README.zh-CN.md)、[发行协议](https://github.com/NextKde/appCatalog/blob/main/RELEASE-CONTRACT.zh-CN.md)、[Qt runtime 指南](https://github.com/NextKde/appCatalog/blob/main/docs/QtRuntime.zh-CN.md)与[多语言约定](https://github.com/NextKde/appCatalog/blob/main/docs/Localization.zh-CN.md)。

Qt 应用推荐同分支同架构的 `org.kde.Platform` / `org.kde.Sdk`，现有 kos-apps 使用 6.11。应用包来自 GitHub；共享运行库由独立批准的 Flathub runtime 源提供，不要求应用上架 Flathub，也不使用宿主 Qt 代替。

Settings 和种子目录支持英文、简体中文、巴西葡语，目录缺失翻译时回退英文；后台通知跟随系统语言。应用自身界面翻译需要打进应用，不能由目录翻译替代。

## 代码职责

- `platform/app-catalog`：格式无关的来源配置、目录验签、原子缓存、序号防回退、有效期、应用身份及安装来源记录。
- `IndependentAppRegistry`：Flatpak 适配层，从目录读应用；Settings 展示同一目录。
- `FlatpakRelease`：离线解析目录内嵌的批准版本清单，也可读取本地测试配置指定的 Flatpak 包。
- `FlatpakApps`：Flatpak 安装后端，检查包 SHA-256、元数据、ref/commit、依赖计划、版本和安装归属。未来格式通过目录 `format` 分发到新的编译后端；不从目录执行命令。
- `kos-app-update-agent`：用户会话后台元数据检查、结果持久化、通知去重；不自动下载包或安装。
- `ServicesSettingsPage`：开发模式开关、手动检查全部更新、自动检查/通知开关、更新标记。

首个目录没有发布前，程序使用随核心发行的 bootstrap 目录。它的信任来自核心分发，不能被网络错误替换为任意未签名列表。已有远程目录缓存损坏时不得回退 bootstrap 重置历史。目录有效期失效后保留展示，但不再授权安装/更新。

初始目录和公钥是发布时的种子，不是运行中的应用白名单；之后新增/下架应用只修改并发布 appCatalog。[内置目录](../../platform/app-catalog/bootstrap.json)中指定 `publisher` 的条目必须验证开发者签名。

## 信任边界

目录必须通过已配置完整主指纹的 OpenPGP 签名。普通模式固定使用内置的 NextKde 官方目录。官方 bootstrap 当前沿用核心已有发布公钥；仓库仅包含公钥，不包含私钥。

应用包的 SHA-256 来自签名目录内嵌的原始发行清单，受到目录签名保护。开发者签名可选；目录指定 `publisher` 时，必须验证清单和相应的 Flatpak commit 或原生归档签名，失败不能降级。未配置开发者签名时，上游同时替换包和清单也无法改变已经批准的目录摘要；信任仍依赖目录维护者审核与签名密钥。

安装结果记录实际 commit、架构、来源、origin、包摘要和原目录条目。无开发者签名的已有安装只有匹配本客户端记录才允许更新，不接管未知安装。旧的签名安装仍核对发布者 commit 签名。运行库继续执行独立的固定来源/公钥策略。

计划绑定目录条目摘要；确认及部署前重新核对授权、包摘要、实际元数据与安装快照。事务执行有跨进程锁。目录下架后，保留已有安装和安装记录，供展示与卸载。

卸载成功且重新确认用户安装已不存在后，才清除该应用的安装归属记录；失败或结果不确定时保留。目录防回滚历史始终保留，卸载不能重置来源的序号检查。

## 自动更新行为

用户会话自启动 updater，Settings 启动时也尝试唤起同一个单实例。登录后延迟约 2–4 分钟；正常每 6 小时检查，失败后约 1 小时重试，另加随机偏移。只检查目录中有效、已安装、可管理的应用。手动入口可立即触发一轮。

检查结果在 `XDG_STATE_HOME/kos-settings/app-catalog` 下保存，Settings 只复用与当前目录条目及安装快照匹配的结果。通知按 appId + 版本 + commit 去重，桌面通知服务确认接收后才记为已通知。点击通知打开“应用与服务”。通知不代表已安装更新。

当前自动检查没有计费网络识别；关闭自动检查后仍可手动检查。普通离线/限流错误保留到状态中，不弹周期性错误通知。每个来源刷新一次目录，然后在本地比较已安装版本；正常检查不访问各应用仓库。确认安装时才下载对应 Release 安装包。

## 发布与验收

发布目录需使用与客户端公钥对应的私钥，可在密钥保管机器签名后手工发布，或选择配置 `catalog-release` environment 及签名 secret。发布序号必须递增，默认 30 天有效期到期前需重新签发，操作见[维护者说明](https://github.com/NextKde/appCatalog/blob/main/MAINTAINING.md)。仓库存在或条目已合并不等于客户端已经验收，也不等于应用已发布可安装包。

只在开发虚拟机或 CI 构建和测试，不在本机启动 Shell、图形验证或运行测试。目录用例位于 `apps/settings/tests/store/catalog.cpp`，同目录包含 Flatpak 发行校验测试。发布前应覆盖错误/缺失签名、回退和过期、SHA-256 不匹配、开发者签名失败、本地测试包导入和切换、无签名包安装记录、并发事务，以及关闭 Settings 后的自动检查和通知去重。真实包部署与桌面通知还需虚拟机验收。

## 开发者测试

[本地开发模式](DeveloperTesting.zh-CN.md)可在投稿前试装或试升级指定的 Flatpak 包。官方应用列表同时显示。关闭开发者模式后，保留已安装应用和数据。

## 固定版本与仓库图标

schema 2 增加 `release`（`version`、`tag`、Base64 原始清单与可选开发者签名）及可选 `icon`（`url`、`sha256`、`size`）。`release: null` 明确表示暂无批准的兼容安装包。各架构包名、摘要、大小、commit、元数据和依赖来自内嵌清单。确认安装时再次核对当前目录授权与原始清单字节。

进入应用列表时显示缓存目录，并读取一次本机 Flatpak 安装状态。安装或卸载完成后，设置会立即更新安装状态。手动点击「检查全部更新」或后台自动检查时，才刷新目录并比较已安装版本。设置窗口打开期间会接收后台检查结果。网络失败时保留已验证的缓存和占位图标。

插件页的「检查更新」只刷新官方插件目录，并用本机插件的元数据和安装记录判断是否有更新。后台自动检查也刷新插件目录。

图标以 `icons/<appId>.png` 随条目投稿到目录仓库，保留许可证和来源；发布时生成固定到完整 Git commit 的 raw GitHub 地址。客户端只从该来源仓库获取 PNG，限制 512 KiB/1024 像素、禁止重定向、核对 SHA-256，并限定刷新下载时间。缓存位于 `app-catalog/icons/`。目录更新时，每个应用保留最后一张已验证的本地图标，直到新图下载并校验成功后再逐个替换；慢速或失败的下载不会清空旧图。图标显示历史跨重启保留，按来源配置及应用 ID 隔离，不参与下载地址、批准版本或安装授权。只有新旧图标都不可用时才显示默认图标。官方与第三方应用统一使用目录图标。

详见[版本与图标投稿](https://github.com/NextKde/appCatalog/blob/main/docs/PinnedReleases.zh-CN.md)。新客户端保留 schema 1 防回滚历史，但无批准版本的旧条目不能授权正常安装。旧客户端拒绝 schema 2，在有效期内保留旧的已验证缓存；迁移来源时应升级 Settings。bootstrap 使用同一批准数据，仅作为发行种子。

## 预编译原生应用

设置将 `native-bundle` 标为原生应用。安装、更新和卸载前都要确认。原生程序使用当前 Linux 用户的权限，运行时没有 Flatpak 沙箱。市场版可与系统包、源码版和原有 Flatpak 共存，同一个应用的不同版本可能共用配置。安装器不会接管这些版本、覆盖它们的启动项或删除个人数据。

首个运行环境支持 x86_64 和 aarch64，需要 glibc 2.34 以上、Qt 6.8 以上的 Qt 6 公共接口以及匹配的桌面插件和 QML 模块。在 Debian 13 和 Ubuntu 26.04 的最小系统中，还需要 `qt6-svg-plugins` 提供的 SVG 图像插件。只安装 `libqt6svg6` 无法提供该插件。Ubuntu 24.04 自带的 Qt 6.4.2 低于要求。只有设置客户端本身能正常启动时，才可以在界面显示不兼容原因。用户应用目录挂载为 `noexec` 时无法安装可运行的应用。仅架构一致不足以确认兼容。缺少动态库、符号版本不匹配、桌面插件或模块不可用时会报错，保留原有版本。安装过程不编译、不提权、不安装依赖、不启动应用或宿主助手。后台只读已批准的更新信息和本机安装记录。

客户端要求有效的 schema 2 签名目录和固定的 `native-release.json`。只接受对应 GitHub 仓库 `vX.Y.Z` 正式版中与架构匹配的指定文件，核对规范化清单、大小和 SHA-256。指定发布者时，原始清单与每个归档均须通过该发布者的独立签名校验。受限 USTAR 只允许 `bin/app` 中的位置无关可执行文件、PNG 图标和许可证。目录不能指定命令、路径、安装脚本或自定义加载器。客户端先核对已验证的 ELF，再由系统动态加载器列出依赖。设置自带的工具检查固定 Qt 模块以及桌面、图像插件。用户明确点击打开时再次核验文件和运行环境。

各版本存入 `~/.local/share/nextkde-apps/<appId>/versions/<归档 SHA-256>/`，每个应用单独加锁。暂存内容验证完成后原子切换活动版本。每代记录来源、仓库、源码提交、版本、发布者及清单和文件摘要。更新要求同一来源与签名身份、版本递增。桌面入口单独使用 `$XDG_DATA_HOME/applications/<appId>.NextKdeNative.desktop`，默认数据目录为 `~/.local/share`。路径或归属冲突、文件已被替换时停止操作。卸载前核对该应用所有受管版本。异常断电可能留下未激活的暂存目录，需保留无法确认归属的文件。

普通用户可以直接在设置中操作。命令行使用同一后端。下例以兼容的桌面版本和已单独签名上架的 NkMonitor 为前提。先阅读返回的 JSON 操作计划，确认后再将本次计划 ID 用作 `PLAN_ID`。

```sh
kos-apps status --backend native-bundle --app org.nextkde.NkMonitor
kos-apps install --backend native-bundle --app org.nextkde.NkMonitor
kos-apps install --backend native-bundle --app org.nextkde.NkMonitor --plan-id "$PLAN_ID" --yes
kos-apps open --backend native-bundle --app org.nextkde.NkMonitor
```

用 `check-update` 刷新目录。`update` 和 `uninstall` 分别使用自己的新计划。已确权的市场原生版可以离线卸载。开发模式仍限 Flatpak，源码安装器保持独立。

### 上架验收

运行[隔离集成测试](../../apps/settings/tests/store/native/README.md)。在桌面兼容版本正式可用、旧稳定版和当前基线各经过两次签名目录刷新仍能发现其他 Flatpak 更新、每种架构的同一份归档在目标发行版均实际安装、运行、采样和卸载之前，保留线上目录。GitHub 发布与签名目录选版分开处理。不要替换旧发行附件，也不要把 Flatpak 安装记录转交原生后端。
