# Windows 独立 Codex 代理入口

`Start-CodexEgress.ps1` 通过正常 Codex 应用执行别名启动桌面端，只给新的进程树传 Chromium 代理参数和 HTTP 代理环境变量。不写系统代理、路由或 TUN，不启动 FlClash UI。仍用 `%APPDATA%\Codex\web\Codex`；已有其他方式启动的 Codex 时，保留现有进程，等用户正常退出后再应用新路由。原 Microsoft Store 图标并不会因为此脚本而自动走代理。

本地 sing-box 使用仅绑定 `127.0.0.1` 的 HTTP 端口，可通过在运行的 Mihomo mixed 端口，也可通过从本地订阅单节点严格转换出来的独立出站。URLTest 对 ChatGPT 做真实 HTTP/TLS 探测，为新连接选择可用线路；不主动中断存量连接，物理网络全断时两路都可能不可达。本方案不复制整个 FlClash 规则集，不静默放宽 TLS 或降级成直连。

Windows 的「工具 → 应用代理」可以保存其他本地 `.exe`。进程环境模式适用于识别代理变量的程序；Chromium 模式另外传浏览器代理参数，并使用独立资料目录。每项可以选择 Mihomo、本机当前运行的独立内核，或这里配置的独立双核代理；后者使用 `-Endpoint` 握手启动本地后端，不要求安装或启动 Codex。不接管已有程序，不更改默认快捷方式。

在已有 Dart 依赖的仓库中运行 `dart tool/windows/codex_egress_config.dart` 可见参数：源 Clash 配置、未存在的输出 JSON、两个互不相同的本地端口。源 profile 保持不变；候选 JSON 含订阅凭据，只放当前用户的私有目录、不得提交。当前支持直出的 VLESS 和可无损转换的 Hysteria 2，最多六个不同服务器；不兼容的节点跳过。更换订阅或 Mihomo 端口后需重新生成本地配置。给启动脚本旁放置 `codex-egress.json`、从官方 Release 校验后解包的 `sing-box.exe` 和该可执行文件的十六进制 SHA-256 文本 `sing-box.exe.sha256`。用 `powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File Start-CodexEgress.ps1 -Check` 可只启动和验证本地后端，不打开或关闭 Codex。桌面快捷方式不带 `-Check`。脚本不注册开机启动项。
