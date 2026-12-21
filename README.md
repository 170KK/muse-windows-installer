# Muse from Meta Windows 一键安装助手（非官方）

适用中国地区设置、中文路径的 Windows 10 2004 及以上或 Windows 11，限 Intel / AMD 64 位。请确认你有权安装和使用 [Muse from Meta](https://apps.microsoft.com/detail/9ppfk9b2fp5m)。仅在当地可用且满足官方要求时使用。安装工具不能提供地区资格、账号、订阅或商店许可。

## 给第一次安装的人

1. 保持能正常访问微软服务和 Muse 的网络连接。如果使用代理，请先开启系统代理或已配置的网络模式。
2. 点击 [下载 Windows x64 一键安装包](https://github.com/170KK/muse-windows-installer/releases/latest/download/Muse-OneClick-Windows-x64.zip)（测试版，约 11 MB），右键选择「全部解压」。如果使用 WinRAR，打开 ZIP 后点「解压到」→「确定」，再打开下载目录中的同名文件夹。不要在压缩包窗口里直接运行。
3. 打开解压后的文件夹，双击 **一键安装启动器.cmd**。如果系统隐藏扩展名，找灰色齿轮图标的 **一键安装启动器**，不要点蓝色的 Install-Muse 或解压里面的 Python 包。运行前请核实发布来源和脚本内容。留出约 2 GB 可用空间。下载时不要关窗口，看到微软系统确认时请核对发布者。
4. 等待 Muse 窗口打开，按官方页面提示自行登录。看到「欢迎使用 Muse」和「登录」按钮，就表示客户端已经启动。以后在开始菜单搜索 Muse 即可，无需再次运行安装器。软件安装位置由 Windows 管理。

无需另装 Python、Git、Node.js 或 WinGet。安装器检查当前用户的 Muse、Windows App Runtime 2、WebView2，只下载缺少的组件。已装好时再次运行会检查窗口，不重复安装。不会自动升级已有 Muse，不会卸载其他程序。

## 如果出现管理员确认

首次启动需要 Windows 向微软取得应用许可。若系统把许可服务解析到 198.18.0.0/15 虚拟网段且连接检查异常，脚本会请求管理员权限运行 License-Network.ps1。你可以拒绝，脚本会继续尝试直接启动。

同意后，助手只对受影响的微软服务临时追加 hosts 记录，不会替你登录、激活 Windows 或修改订阅。地址通过阿里公共 DNS 获取，HTTPS 域名会验证证书。Windows 联网检测地址必须与系统自带的预期值一致。范围包含 licensing.mp.microsoft.com、licensing.md.mp.microsoft.com、displaycatalog.mp.microsoft.com、purchase.mp.microsoft.com、storeedgefd.dsx.mp.microsoft.com、slscr.update.microsoft.com、dns.msftncsi.com、login.live.com。

助手不覆盖已有自定义域名记录。应用响应、等待超时或主进程退出时会清理本次临时记录。不要强制关机或终止网络助手。意外断电时若留下记录，请先备份 hosts，再只移除本工具写入的、带有 `# Muse temporary` 标记的行。请勿关闭防病毒软件或关闭 UAC。

## 排查

- **下载失败**：先检查代理节点和系统时间，再重试。下载器优先使用 Windows 用户代理，失败时会尝试系统直连和阿里公共 DNS 的 HTTPS 解析。后者仅查询下载所需的微软域名。系统服务的联网方式可能和浏览器不同。
- **签名校验失败**：确认日期正确，更新 Windows 和受信任根证书，重新下载。不要关闭签名校验。
- **组件安装失败**：检查报错中的组件名和退出码，查看 [Windows App Runtime 官方下载](https://learn.microsoft.com/windows/apps/windows-app-sdk/downloads) 或 [WebView2 官方下载](https://developer.microsoft.com/microsoft-edge/webview2/)。受组织策略限制的电脑请联系管理员。
- **安装成功却打不开**：确认 Microsoft Store 能正常打开且具备使用许可。事件查看器 → 应用程序和服务日志 → Microsoft → Windows → Store → Operational。若出现 0x800705B4 或 0x80072EFD，检查代理的虚拟 IP 和微软许可域名的连通性，必要时换网络再双击。窗口有响应不代表账号已登录。
- **闪退 0x80131506**：这是 Muse 进程的 .NET 运行时异常。先核对系统版本和 Windows 更新状态。工具不会更改系统补丁、激活状态或重启电脑。
- **安装失败后重试**：脚本会再次检查已安装组件。临时下载文件在正常退出时清理，中断下载需重新下载。

本项目原创代码使用 [MIT 许可](LICENSE)。第三方组件各自保留原许可证。

## 给维护者

发布版附带 Python 官方 [3.12.10 x64 便携包](https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip)，许可见包内 LICENSE.txt。源码版不含便携包，会在需要时从 python.org 获取，二者都先校验固定 SHA-256，再解压到临时目录。无需修改系统 PATH。制作发布版时，将上述原始 ZIP 保持原名放在 一键安装启动器.cmd 旁，连同源文件一起打包即可。请勿打包 Muse 安装包、个人日志或配置。

产品 ID 为 9PPFK9B2FP5M，包名 Facebook.Muse。通过微软更新服务查询 x64 Retail 元数据，获取临时地址和 SHA-256。微软 CDN 有时返回 HTTP，文件必须匹配通过 HTTPS 获取的摘要，并通过签名、发布者和应用身份检查。微软运行库安装前检查微软签名。更新接口或发布者变化可能需要维护脚本。脚本不改地区、代理、网卡 DNS 或永久执行策略。CMD 中的 Bypass 仅作用于本次 PowerShell 进程。

StoreLib 目录的三个 XML 请求模板来自 [StoreDev/StoreLib 固定版本](https://github.com/StoreDev/StoreLib/tree/3f2a98ffede0bf3f78321c194e884fd0aaf14c29/StoreLib/Xml)，保留 MPL-2.0 许可证，运行时无需访问 GitHub。仅使用更新服务的临时会话，不读取 Muse 密码或浏览器 Cookie。

只检查、不安装的命令（在解压目录运行）：

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-Muse.ps1 -CheckOnly
~~~

下载器附带 [certifi 2026.11.20](https://pypi.org/project/certifi/2026.11.20/) 的 Mozilla 公共根证书集，许可见 certifi/LICENSE。仅在下载器进程内使用，不写入系统信任库。

