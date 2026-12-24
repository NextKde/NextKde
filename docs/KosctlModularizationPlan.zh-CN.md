# kosctl 模块化开发计划

[English](KosctlModularizationPlan.md) · [需求与验收标准](KosctlModularizationRequirements.zh-CN.md) · [开发指南](Development.zh-CN.md)

**六个阶段的代码均已在工作区实现，待审阅后验证。** 基线为 `261a9f9e` 加工作区的跨发行版改动。
[验证记录](#验证与回退)分别列出此前的实测结果和当前版本的待验收项。

## 命令与模块边界

围绕 [#524](https://github.com/NextKde/NextKde/issues/524) 的后续改动保留六个功能目录。
入口按命令加载固定的模块组合，再执行写入。必需脚本缺失、为空、不可读或有语法错误时，命令会报告路径并停止。
无关模块损坏时，仍可使用不依赖它的诊断、开发和恢复命令。

| 命令 | 模块与输入 |
| --- | --- |
| `doctor` | 报告适配选择，加载诊断和共享 CMake 配置。跳过包管理器适配器、部署和授权模块。 |
| `build` | 使用核心构建和 CMake 模块。仅在启用插件时加载 KWin 构建与 SDK 探测模块。 |
| `install` | 向用户部署模块明确传入源码或 Nix 产物布局。源码安装还传入补齐依赖后通过检查的 Quickshell 路径。 |
| `kwin-rebuild` | 加载原生构建和插件文件发布模块，保留桌面、窗口偏好和用户服务。NixOS 提示使用 flake 重建。 |
| `start`、`run`、`dev` | `start` 检查会话后重启已安装的服务。`run` 和 `dev` 直接使用启动模块，独立于安装流程。 |
| `uninstall`、`uninstall lockscreen` | 恢复操作无需构建和装包模块。独立卸载锁屏只加载公共、Plasma 和锁屏模块。 |
| `nix-status` | 只加载公共与 flake 模块，可在只读 store 中查询本地状态。 |

各模块共享同一 Bash 进程。`run_dependency_command` 持有本次命令的 `deps` 关联数组及插件暂存路径、摘要和权限。
依赖管理器填入用户选择的模式、实际采用的后端、选择原因和系统标识。自动模式临时转为手动准备时，仍保留自动偏好。
构建过程把 ABI 和清理标志保留在函数内。

## 第一阶段　公共设施和依赖适配（R1–R3、R6）

[入口](../tools/kosctl)先分发更新、版本和窗口按钮命令，再加载[公共函数](../tools/lib/common.sh)。
可能写入系统包或插件的操作加载[授权函数](../tools/lib/privilege.sh)。
[依赖管理器](../tools/lib/dependencies/manager.sh)在源码安装或插件重建时至多加载一个适配器，
Debian 和 Ubuntu 共用 [APT](../tools/lib/dependencies/debian.sh)。手动模式及 NixOS 跳过这四个包管理器适配器。
[Nix 打包](../packaging/nix/kosctl.nix)随入口复制模块目录。

四个适配器统一提供 `adapter_core_packages`、`adapter_kwin_packages`、`adapter_fcitx_packages` 和
`adapter_install_command` 数组。Fcitx5 包组可以为空。管理器在装包前核对所选适配器的数组和查询函数。
[测试夹具](../tools/tests/kosctl_fixture.py)通过 Bash 读取相同的数组，保留候选包组合和参数边界。

1. 列出命令分支、提前分发、环境覆盖项和共享变量。记录当前 CLI 行为，特别是记录缺失、记录损坏、显式覆盖和无效选项。
2. 改造[依赖模式测试](../tools/tests/test_kosctl_dependency_modes.py)等只复制或截取单脚本的夹具。复制入口及所需模块并保持目录结构，仅在测试副本替换系统路径。先让原实现通过。
3. 提取公共路径与授权函数，再移动模式读取、适配选择、包表和安装函数。管理器保留 `run_dependency_command` 的模式上下文。APT 共用逻辑，手动模式无需空适配器。
4. 用命令替身覆盖当前适配、未知系统、多个工具并存、缺少工具、手动模式及安装失败重试。比较包查询、授权次数和调用顺序。验证从其他目录调用、缺失模块及更新代理。

**通过条件**　依赖模式、构建依赖、Debian、Fedora、openSUSE 和更新代理回归通过。未匹配系统即使存在 DNF 也不查询 Fedora 软件包。

## 第二阶段　诊断与插件兼容性（R2、R4）

[诊断入口](../tools/lib/diagnostics/doctor.sh)汇总三组独立检查。

- [构建探测](../tools/lib/diagnostics/build.sh)使用临时目录，调用共享的 `configure_projects`。
- [桌面检查](../tools/lib/diagnostics/runtime.sh)报告 Qt、Plasma、Quickshell、会话 D-Bus 和用户服务状态。
- [KWin 探测](../tools/lib/diagnostics/kwin.sh)区分目标与运行中的合成器、SDK 声明、暂存和已安装插件的 ABI、会话加载状态。构建模块写入标记，部署模块在发布插件前调用探测。

[命令行测试](../tools/tests/test_kosctl_dependency_modes.py)覆盖总线不可达、用户服务管理器不可用、Wayland 与 X11 会话，以及 SDK 冲突后继续报告其他检查项。
[KWin 测试](../tools/tests/test_kosctl_kwin_abi.py)直接加载探测模块。对比自动和手动诊断的退出码、标准输出和错误输出，仅忽略临时路径及 CMake 耗时。

## 第三阶段　构建与缓存（R3、R4）

[CMake 模块](../tools/lib/build/cmake.sh)供诊断和构建共用，负责核心与 Glass 的配置、Fcitx5 产物状态和缓存。
重新配置前删除旧输入标记，成功后才写回，确保配置失败后切回原选项也会重试。
[openSUSE 适配器](../tools/lib/dependencies/opensuse.sh)只提供包版本信息，由依赖管理器交给构建模块判断是否刷新。

[核心构建](../tools/lib/build/core.sh)编排完整构建和仅重建插件两条路径。
[KWin 构建](../tools/lib/build/kwin.sh)负责 ABI 变更检测、插件目标和 Glass 编译。
CMake 配置前后分别读取 SDK ABI，处理配置过程选中另一套 SDK 的情况。
ABI 变化时两个构建目录都重新配置并清理，以配置完成后选定的 SDK 决定核心清理、Glass 重新配置与清理及最终 ABI 记录。
插件与 Glass 构建成功后才记录 ABI，无法确定 ABI 时删除旧标记。入口编排构建和部署模块的调用顺序。

## 第四阶段　用户部署与服务（R1、R5）

[用户部署](../tools/lib/deployment/core.sh)先核对必需产物、可选目标、QML 源文件、部署脚本和服务模板，再备份并替换运行目录。
调用方显式传入产物根目录和 `source` 或 `nix` 布局。源码安装还传入补齐依赖后解析并检查的 Quickshell 可执行文件。
[QML 部署](../tools/lib/deployment/qml.sh)负责 Settings、共享资源、Shell 和默认组件，同时保留 `deploy` 的局部更新路径。两个入口共用 Python 3 部署脚本。
[Fcitx5 部署](../tools/lib/deployment/fcitx.sh)沿用 [#518](https://github.com/NextKde/NextKde/pull/518) 的可选面板规则。
启用时缺少面板库会在备份前停止。关闭时只移除 NextKDE 的适配器，不更改其他插件或输入法配置。

[用户服务](../tools/lib/runtime/services.sh)生成或复制三个核心服务单元。`install` 重新加载并启用单元，保留现有进程。
`start` 检查会话后显式重启，停止的服务也会启动。卸载先停用服务，待桌面恢复和系统插件处理结束后再删除用户文件，保留用户状态。

[部署回归测试](../tools/tests/test_kosctl_user_deployment.py)在隔离目录执行 CLI，记录服务命令，覆盖可选组件和 Nix 产物布局。
复制或服务注册失败必须阻断系统插件安装、桌面接管和成功记录。保持 `deploy_artifacts` 为独立命令，避免 Bash 的条件调用抑制错误退出。

## 第五阶段　系统插件与桌面恢复（R4、R5）

[插件文件模块](../tools/lib/deployment/kwin-files.sh)校验暂存目录。完整安装在替换用户文件前检查旧清单和必需工具，
发布时再次核对清单。系统写入前才申请插件授权。授权失败时，用户文件和已启用的服务单元定义可能已经更新，
安装流程会停止桌面接管和成功记录。运行文件备份保留旧版本记录，并移除活动位置的旧记录。
部署失败时，CLI 输出保留原依赖偏好的重试命令。
用户部署前，CLI 在内存中记录路径、权限和摘要。
只有系统工具通过 sudo 运行。它们从标准输入读取内容，在目标目录创建 root 所有的文件，复核摘要后改名。
新清单写入前保留旧文件用于回滚。SELinux 启用时使用 `cp -Z`，若有 `restorecon` 则按最终路径重设标签。

[KWin 配置](../tools/lib/deployment/kwin.sh)保存模糊效果偏好，调用 Settings 处理窗口默认值。
安装和卸载只写下次会话的配置，不通知运行中的 KWin。`kwin-rebuild` 发布文件后即结束。
[Plasma 部署](../tools/lib/deployment/plasma.sh)保存原桌面选择，迁移壁纸，并在删除桌面包前回读确认恢复结果。
[锁屏卸载](../tools/lib/deployment/lockscreen.sh)在核心仍安装时保留桌面包。

[系统部署测试](../tools/tests/test_kosctl_system_deployment.py)覆盖拒绝授权、非法暂存、内容变更、发布失败、恢复和重试。
[窗口配置测试](../apps/settings/tests/windows/config.cpp)覆盖安装和卸载时的动画偏好。

## 第六阶段　NixOS、开发模式与完整回归（R1–R6）

[Flake 模块](../tools/lib/nix/flake.sh)让 `nix build` 和 `nix install` 共用构建命令。
安装时只解析一次构建结果，在用户部署前检查包内文件。系统插件由 NixOS 管理。
只有原生构建准备编译临时目录，`nix-status` 可从只读 store 调用。
[启动模块](../tools/lib/runtime/launch.sh)负责 `run`、`dev`、`dev settings` 及特效设置入口。
各命令的职责见[架构图](ProjectArchitecture.md#state-and-installation)。

[命令行测试](../tools/tests/test_kosctl_runtime.py)覆盖套接字、启动路径、参数传递和 Nix 命令。
[版本选择测试](../tools/tests/test_source_release.py)在单脚本版本和模块化版本间往返切换。
[源码发布任务](../.github/workflows/tests.yml)检查检出目录、导出的源码和更新代理。
[Nix 打包检查](../packaging/nix/check.nix)对照 flake 输入核对模块目录，并检查包装后的入口、安装版本、store 更新保护、Settings 资源和锁屏安装卸载。

## 验证与回退

此前第五阶段在 Arch Linux、KWin 6.8.2 上使用隔离前缀、私有总线和新启动的 `kwin_wayland --virtual` 验证了 12 个文件的发布和移除。
llvmpipe 默认加载了 `glass`、`kos_bridge` 和 `kos_context_menu_input`，KWin 报告两项动画不受支持。
设置 `KWIN_EFFECTS_FORCE_ANIMATIONS=1` 后，Dock 动画也能加载。再在启动前显式启用 `stageanim13`，五个特效和装饰器均已加载。
原桌面会话一直保留。

**审阅后待验收。** 在专用虚拟机或托管 CI 对最终工作树重跑以下检查，核对 [CI 清单](../.github/ci-tests.json)，
再执行源码发布和 Nix 打包任务。

```sh
bash -n tools/kosctl
bash -n tools/maintenance/purge-kos.sh
find tools/lib -type f -name '*.sh' -print0 | xargs -0 -n 1 bash -n
python3 platform/tests/test_contract.py
python3 tools/ci/check-docs.py
./tools/run-tests.sh
./tools/run-tests.sh --layer logic
./tools/run-tests.sh --layer platform
python3 tools/ci/ci_tests.py inventory
python3 -m unittest discover -s tools/tests -p 'test_*release*.py'
python3 tools/tests/test_update_agent.py
python3 tools/tests/test_shell_qml_deploy.py
bash apps/lockscreen/tests/theme-resolution/run.sh
```

在 SELinux 为 Enforcing 的 Fedora 虚拟机核对属主、权限，并用 `matchpathcon -V` 验证最终标签。
在未启用 SELinux 的环境确认不传 `-Z`。在安装候选版本的 Plasma Wayland 虚拟机运行 `./tools/run-tests.sh --all`。
注销重登或重启后再检查插件加载，并验证服务、两种开发模式、桌面接管、卸载与恢复。
NixOS 运行实测和打包检查分别记录。其他发行版只验证通用回退。

若任一阶段改变了命令行为或权限边界，停止后续迁移。将该阶段的入口、模块及测试作为整体恢复到上一通过版本，
复跑失败用例及基线。已部署系统单独按安装记录恢复，源码回退不会自动撤销系统写入。
