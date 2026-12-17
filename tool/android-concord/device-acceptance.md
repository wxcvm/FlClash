# Concord Android VPN：独立设备验收

**不是安装脚本，也不是发版步骤。** 只在获准联网、可临时断网的专用测试设备上运行。
严禁使用日常手机、企业设备、正在使用其他 VPN 或必须保留始终开启/锁定 VPN 的设备。
测试会接管整机 IPv4 路由，IPv6 可能暂时不可用。测试配置仅放行 1.1.1.1，
向 Cloudflare 发起 HTTPS 请求，经隧道 DNS 查询 example.com（上游 DoH）。
其他应用可能临时断网或通过该解析器查询 DNS；测试时不要运行其他应用。
不加载订阅，不自动授权、不安装、不清除数据、不改系统设置。

## 准备

1. 同一受信任的 FIC 诊断 CI 运行中取出 `pair.json`、`FIC-Concord-ARM64-diagnostic.apk`、
   `FIC-Concord-ARM64-androidTest.apk`。独立核对 Actions 页面上的提交与产物摘要，保留原始文件。
   两包必须使用同一调试证书，同次构建包含 `:app:assembleDebug :app:assembleDebugAndroidTest`、
   `-PflclashPrototypeConcord=true -PflclashMihomoIsolated=true -Ptarget-platform=android-arm64`。
   旧单 APK、签名不同的另一次构建、仅 sing-box 的双核测试均不适用。
2. 准备原生 ARM64、Android 10/API 29 以上的空白测试机或同等 ARM64 AVD。x86_64 模拟器
   和 ARM 转译层不能代替此项验收。使用普通 ADB 授权，不要求 root。不具备专用设备则停在编译验收。
3. 由测试人员自行安装匹配的两包。确认包名为 `com.follow.clash.dev` 和 `com.follow.clash.dev.test`。
   若有同名旧包或证书不匹配，请改用全新测试环境，不要卸载或覆盖有数据的应用。
   不要打开普通主页或导入个人配置；如调试版已有配置或共享状态，测试会拒绝启动。可在系统设置中手动允许通知。
   确保屏幕解锁、无其他 VPN、无正在进行的测试，调试应用及其服务未运行，正常网络能访问上述端点。

## 明确授权后运行

使用 Python 3.9+，ADB 已在 PATH。将示例中的三个环境变量换成独立确认的值。
首次授权时加上 `--ask-vpn-consent`，在 60 秒内亲自确认 Android 系统弹窗；未添加时只接受已有许可。

```sh
python3 tool/android-concord/device_acceptance.py \
  --artifact "$PAIR_DIR" --source-sha "$SOURCE_SHA" \
  --serial "$SERIAL" --confirm-full-device --ask-vpn-consent
```

脚本先读包哈希和系统状态，若无法确认则不启动测试。Instrumentation 入口要求
`-e concordVpn true -e confirmFullDevice true`，不可与旧模式 `liveVpn`、`nativeProxy` 等混用。
不要绕过脚本直接调用，工具会在启动前核对安装包、始终开启/锁定状态和已有进程。
不要在运行中切换账号、操作 VPN 或断开 ADB。若超时、中断或失败，先在设备上检查是否还有
FlClash VPN，必要时通过系统 VPN 设置手动断开该测试 VPN，再排查；不得把启动成功当作验收通过。

## 判定

只接受脚本退出码 0 并完整输出以下六段结果。保留输出作为本次设备证据，无需上传完整日志。

* `mihomo-initial`：仅调试应用走 Mihomo，严格 TLS 与 DNS 都成功。
* `preflight-rejected`：Concord 拒绝不支持的应用分流和错误 YAML；之前的进程和网络句柄不变，仍能转发。
* `concord-1`：私有进程启动、控制器确认会话、Mihomo RPC 被挂起；新 VPN 绑定的 HTTPS 和 DNS 成功。
* `mihomo-restored`：显式切回 Mihomo，使用新进程和新网络，重复流量探测；不代表触发过崩溃自动恢复。
* `concord-2`：再次启动，不能复用上一次 Concord 进程。
* `stopped`：显式停止、清理测试配置，确认无 VPN、无残留 Concord 进程和候选目录。

两个内核都使用 198.18.0.1，因此只检查 TUN 地址、存在 VPN 图标或有 APK 均不足够。此项只覆盖固定
IPv4 直连样例的真实控制器、Binder、进程切换和转发；不是订阅代理、IPv6、Flutter UI、网络切换、
崩溃恢复、长时功耗或普通用户升级的验收。没有设备报告时，结论仍为 **未运行设备验收**。
