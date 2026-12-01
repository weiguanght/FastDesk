**iPhone 与 Mac 配对后自动通过 IPv6 连接**

此功能让 iPhone 在局域网首次获得 Mac 授权后，保存设备身份、访问凭据和地址。外出后点击同一张设备卡片即可连接，不需要输入 IPv6 地址。iPhone 和 Mac 都需要运行包含此功能的新版程序。

使用步骤：

1. 在 Mac 的“设置 → 安全”中开启“允许已配对设备通过 IPv6 连接”。Mac 需允许 RustDesk 的屏幕录制、辅助功能及本地网络访问，并保持联网运行。
2. iPhone 与 Mac 连接同一个可互访的 IPv4 局域网，允许 iPhone App 访问本地网络，在局域网设备列表中点击这台 Mac。
3. Mac 会显示配对请求。确认设备后点“允许”。这次操作授予该 iPhone 后续免密码访问权限；原有全局密码设置不需要改动。
4. Mac 的 IPv6 防火墙和家庭路由器需允许访问这台 Mac 的 **TCP 21120**。这是新功能的端口，与 codex-link 的 18443、原有 RustDesk 直接 IP 端口 21118 分开。
5. iPhone 关闭 Wi-Fi 后，点击最近设备中的这台 Mac。连接信息会显示 `Paired IPv6`；在局域网连接时显示 `Paired LAN`。

Mac 上“撤销所有已配对设备”会实际清空独立的设备凭据文件，使已有凭据无法用于新连接；写入失败时设置页显示错误。普通设置同步不会恢复这些凭据。重新配对时，先在 iPhone 删除对应的最近设备记录，再回到同一 Wi-Fi 完成配对。关闭此功能会停止新的配对直连；已建立的会话可在连接管理器中断开。

地址在首次配对和后续通过配对通道连接成功时同步。连接保持期间，Mac 每 30 秒重新读取接口，随后通过加密会话同步地址；地址未变化时，iPhone 不重复写入凭据文件。非 temporary 公网 IPv6 排在临时地址前。Bonjour 只承担局域网发现，不发布访问密钥。

局域网配对与已记住地址的直连不依赖 hbbs 或 DDNS。若两端离线期间家中 IPv6 前缀变化，手机可能无法用旧地址找回 Mac，需回局域网同步；只有 IPv4 的外部网络也无法使用 IPv6 直连。保存地址均不可用时，程序会尝试原有 ID 连接流程，并按原有密码或人工确认规则认证。

实现与回归范围：

- 新代码集中在 `src/paired_ipv6/` 和 `libs/base/src/paired_ipv6.rs`。新端口强制执行绑定 Mac 身份的加密握手；首次授权仅允许直接相连的 IPv4 局域网，并要求 Mac 点击确认。Mac 只保存设备密钥哈希；iPhone 使用 RustDesk 现有本机加密保存设备记录。
- `libs/base/protos/message.proto` 增加可选的配对认证字段和地址更新消息。旧消息保持原有格式和含义，旧版本忽略新增字段。
- `src/client.rs` 仅在 iOS 增加选路、会话状态和配对登录钩子；`src/client/io_loop.rs` 接收可信地址更新。没有配对记录和已发现设备时，使用原有连接流程；强制中继和其他会话类型沿用原有流程。
- `src/lib.rs`、`libs/base/src/lib.rs` 和选项键文件注册新增模块/常量；`src/rendezvous_mediator.rs` 在 Mac 启动独立监听任务；`src/server.rs` 仅调整既有安全握手函数的模块可见性，供新入口复用。
- `src/server/connection.rs` 增加配对授权、地址发送和独立审计类型。配对请求之外的密码、2FA、ID 白名单和会话权限检查保留原有逻辑；配对凭据不绕过 2FA。
- `src/ipc.rs`、`src/ui_cm_interface.rs` 增加配对请求通知。Flutter 的连接管理模型与页面为这类请求单独显示长期授权说明和允许按钮；原有仅密码请求的按钮规则不变。撤销操作通过独立 IPC 指令清空凭据并返回结果，`src/flutter_ffi.rs` 复用现有通用接口转发，不改普通设置的同步方式。
- iOS `AppDelegate.swift` 增加 Bonjour 浏览，通过专用方法通道复用现有局域网设备列表；`main.dart` 启动发现。两端 Info.plist 增加本地网络说明和服务类型声明。
- iOS 配对模块使用 `getifaddrs` 读取 IPv4 地址和子网掩码，避免 `default-net` 引用 iOS arm64/arm64e 均不提供的 `kSCNetworkInterfaceTypeIrDA`。修改仅涉及新配对通道的同网段检查。
- Mac 设置页增加功能开关及撤销按钮。语言表仅追加对应文案，保留已有翻译。

已完成的验证：

- `cargo test -p base paired_ipv6 --locked`：2 项通过，覆盖设备身份与地址校验、IPv4/IPv6 回环加密通信及错误身份拒绝。
- `cargo check --features flutter --locked`：Mac Rust 源码检查通过。
- iOS 原生依赖已使用 iPhoneOS SDK 重新编译；Rust `cargo build --lib --release --features flutter --target aarch64-apple-ios --locked` 和最终 Xcode Release 链接均通过。
- iOS `AppDelegate.swift` 使用 iPhoneOS SDK 和 Flutter framework 完成 Swift 类型检查；两端 Info.plist 校验通过。
- 本次涉及的 Dart 文件分析无错误或警告，仍有原有的弃用等 info 提示。
- `cargo test --lib --features flutter paired_ipv6 --locked` 被仓库已有的 `saved_fps_tests` 编译错误阻塞：`src/client.rs` 的测试直接初始化不存在的 `LoginConfigHandler.image_quality` 字段。已核对该代码存在于 HEAD，本次未修改它；因此新增 Mac 网卡筛选测试尚未执行。

构建已完成，版本 1.5.0，构建号 20261110。最终产物统一位于 `/Users/hoto/GitHub/rustdesk/构建产物/`：

- `RustDesk-IPv6配对版-macOS-Intel.app`：Intel x86_64，最低 macOS 12.3，包含后台服务、硬件编解码和 ScreenCaptureKit 系统音频支持，已通过完整 App 签名和运行时接口检查。
- `RustDesk-IPv6配对版-iOS-arm64-未签名.ipa`：最低 iOS 13，兼容 arm64e iPhone，约 24.5 MiB，需自行签名安装。已检查 324 个运行时接口、全部 Mach-O 的 arm64/iOS 真机架构、无代码签名及描述文件、IPA 目录结构和 ZIP 完整性。

已按 iOS 16.5 进行构建兼容性检查：直接读取最终 IPA 内全部 21 个二进制的 Mach-O 最低系统版本及包内 Info.plist，最高要求为 iOS 13。新增 Bonjour 发现、定时器、前后台通知和 `getifaddrs` 接口均支持 iOS 16.5。现有 IPA 无需重编译；检查结果保存于 `target/paired-ipv6-release/ios16_5-compatibility.json`，尚待 iOS 16.5 真机安装及连接验收。本次仅补充兼容性校验与说明，未改动 App 运行路径。

iOS 配对同网段检查还使用本机真实网卡与独立计算的子网结果进行验证，7 组本地地址、公网地址及网段外地址均通过。中间文件和构建日志位于 `target/paired-ipv6-release/` 和 `flutter/build/`。

尚未替换已安装的 App。实际 Mac 确认弹窗、撤销操作及蜂窝网桌面控制需使用新版本程序真机验收；现有 codex-link 的 IPv6 连接证明当前链路可达。
