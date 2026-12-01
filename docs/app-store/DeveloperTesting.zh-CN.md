# 本地开发模式

[English](DeveloperTesting.md) · [官方应用上架文档](https://github.com/NextKde/appCatalog/blob/main/README.zh-CN.md)

1. 打开「应用与服务 → 更新设置」，在「本地开发模式」一行点击「开启」。
2. 回到「应用」页，在「开发者模式应用列表」点击「添加」。
3. 填写名称、应用 ID、版本、Release 下载地址和 SHA-256，选择本地 PNG 图标后保存。GitHub Release 的地址要指向 `.flatpak` 附件，例如 `https://github.com/example/notes/releases/download/v1.2.0-rc.1/notes-x86_64.flatpak`。可以用 `sha256sum notes-x86_64.flatpak` 获取包的摘要。
4. 在该条目选择「试装」或「试升级」。kos-settings 会下载包、校验 SHA-256、读取 Flatpak 应用 ID、架构和依赖，并在安装应用或依赖之前显示确认清单。

包使用与本机匹配的架构和 `stable` 分支，且不嵌入额外的软件源。如果包包含 AppStream 版本，它必须和表单一致。

试升级时，点击「编辑」，填写同一仓库中更高版本的下载地址和 SHA-256。应用 ID 沿用已安装版本，试升级会使用其现有数据和签名要求。关闭模式后，开发者区域收起，条目和已安装的测试包保留。官方应用和更新设置在本地开发模式开启期间照常可用。
