# Pink Retro for NextKDE

适用于这台 Fedora 45 KDE ARM64 虚拟机，基于 NextKde/NextKde 的 9b6b3b539ca276ec8a6b5124c7ce5cac01225bf9。源码位于 ~/NextKde，开发分支为 feature/pink-retro。

## 使用

右键单击 Dock 上沿的空白处，选择 Windows XP、Windows 98、Mac OS X · Aqua 或 NextKDE。最后一个选项恢复原版外观。图标保留原有右键功能。主题通过 DockConfigService 的 retroFinish 字段保存。

Windows XP 和 98 横向任务栏直接使用 GUIdebook 的 [Windows XP Professional](https://guidebookgallery.org/screenshots/winxppro/) 和 [Windows 98](https://guidebookgallery.org/screenshots/win98/) 空桌面截图的底部 30 行和 28 行。开始按钮、空白栏和托盘使用独立取样区域。图标、菜单和时钟保持实时交互。竖向 Dock 使用旋转的背景及 NextKDE 原启动器。两张 PNG 切片属于原截图素材，公开分发前请确认使用许可。

从应用菜单或 Dock 打开 Dolphin。已在运行的旧窗口和旧进程新开的标签页可能仍用默认样式。可用下列命令单独新开窗口。

```sh
~/.local/share/pink-retro/launch --new-window "$HOME"
```

Qt 样式插件以 Breeze 为基础，仅为 Dolphin 主窗口绘制分区底色。tools/pink-retro/style.cpp 中左侧面板、工具栏和内容区的 alpha 值分别为 130、160 和 175，范围为 0–255。窗口标题栏仍由 KWin 装饰管理。Qt 或 Dolphin 更新后如界面变化，需重编译或调整控件匹配。直接启动 /usr/bin/dolphin 会使用系统样式。

Genie 使用 NextKDE 的 NativeGenie 接口和 KWin Magic Lamp。只想恢复缩放时，在 NextKDE 设置中更改最小化动画即可。

## 回退

在 Fedora 桌面终端执行以下命令。脚本会核对覆盖文件，恢复安装前 Dock 文件与动画设置，移走用户级 Dolphin 插件，重启 Shell。不会删除 Git 工作区改动。新开 Dolphin 窗口查看效果。

```sh
cd ~/NextKde
bash tools/pink-retro/install.sh undo
```

如果后来升级了 NextKDE 或手动修改过安装文件，脚本可能停止。原件保存在 ~/.local/share/pink-retro/original/。先比较差异，不要直接覆盖。

## 在相同版本重装

当前虚拟机已经装好。以下操作仅供在另一份相同基线、已安装 NextKDE 的 Fedora 用户会话中复用。先在干净的仓库根目录应用包里的补丁，再安装。需具备 CMake、Ninja、C++20 编译器、Qt 6 Widgets/DBus、KF6 Config/WindowSystem 开发包、desktop-file-validate 和 Plasma 工具。不要使用 sudo。

```sh
git apply --check /path/to/PinkRetro.patch
git apply /path/to/PinkRetro.patch
bash tools/pink-retro/install.sh
```

安装脚本面向 ~/.config/quickshell/kos 下的标准安装。独立的用户启动项和 systemd 服务覆盖只影响当前用户。NextKDE 更新或切换源码前请保留补丁并先回退。

## 验证

在虚拟机内运行。私有 KWin 测试使用独立桌面与输入，依赖 NextKDE 测试构建输出的 SurfaceShape。Fedora 默认可能隐藏测试依赖的 QML 调试日志。

```sh
export QT_LOGGING_RULES='qml.debug=true'
export QML_IMPORT_PATH="$PWD/.build/tests/qml"
export QML2_IMPORT_PATH="$QML_IMPORT_PATH"
python3 tests/dock-retro/run.py --private-compositor
node tests/dock/runtime.mjs surface /usr/bin/qs
```
