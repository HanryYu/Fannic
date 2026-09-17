# Fanline 硬件与 helper 边界

本文记录 Fanline 当前实现的硬件事实、可行性边界和安全状态机。温度和风扇读数来自本机只读诊断，不代表 Apple 原厂风扇策略的输入。自动化开发验证没有主动发出风扇写入；应用安装后的正常用户操作则已有实机控制观察，详见验证记录。

## 已核实的本机事实

本轮机器为 arm64 的 MacBook Pro `Mac16,8`（Apple M4 Pro，14 核，48 GB），macOS 27.0，SDK 27.0。AppleSMC 只读快照能得到两只风扇的转速、硬件报告的最小/最大 RPM、模式和目标读回；此前一次快照的代表值为实际约 2695/2897 RPM，范围约 2317…7826 RPM，模式为 automatic。数值会随负载变化，不能当作固定规格。

Apple Silicon 的 HID 温度枚举在修正 `IOHIDEventSystemClientSetMatching` 的返回值处理后能得到 77 个匹配服务。本机可读且在有效范围内的 `PMU tdie1`…`PMU tdie14` 约为 60…66°C；`tdev` 等无效值会被丢弃。当前机器没有一个可以据此命名为“GPU 温度”的独立传感器。Fanline 选择这些内建 die 值的最大有效值，并将来源报告为：

```text
built-in SoC die aggregate (maximum valid die reading)
```

这是 Fanline 为曲线安全检查定义的聚合值，不等同于 Apple 私有风扇策略所使用的温度或单一输入。

只读诊断入口为 `FanlineHelper --diagnose`。它只构造 `SMCReader` 并输出 `HardwareSnapshot`，不会调用任何写入函数；服务安装、SMAppService 注册和打包也不属于该入口。

## 温度来源边界

Apple 公开的 [ProcessInfo thermalState](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.enum) 只有 nominal/fair/serious/critical 等系统热状态，并没有公开原厂风扇曲线、控制阈值或策略使用的原始温度。Apple 的 [关于 Mac 风扇噪声和气流的支持说明](https://support.apple.com/en-au/101576)也只描述用户可观察到的风扇行为。因此，Fanline 不会把 `thermalState` 或当前 SoC 聚合值标成 Apple 原始策略输入。

Apple Silicon 的温度路径只接受限定的内建产品名：`pACC MTR Temp Sensor`、`eACC MTR Temp Sensor`、`GPU MTR Temp Sensor`，以及本机实际使用的 `PMU tdie*`/`PMU2 tdie*`。值必须为有限数且在 `(0, 130]`°C；电池、NAND、校准和 proximity 设备不会进入默认控制源。Intel 路径读取限定的 AppleSMC CPU/GPU key 家族并取最大有效值。UI 不提供任意传感器列表，也不会用第三方传感器替代缺失的内建源。

`temperatureSource` 的文字明确是 Fanline 的聚合定义。读不到内建温度、读数过期超过 5 秒、温度达到 100°C，或系统热状态为 serious/critical 时，helper 会停止自定义控制并恢复 automatic。

## SMC 读写与支持范围

Fanline 的 C bridge 使用串行的 AppleSMC user client 访问。每次 key-info 和 bytes 请求都检查 IOKit 返回值、SMC result byte 和完整 output size；风扇数量范围为 1…16。真实 `FNum` 报告的任一风扇缺少实际值、最小值或最大值时，快照整体失败，不返回可被误用的部分风扇数组。模式聚合只有在每只风扇模式均成功读取且一致时才有效；缺少目标读回或模式不明会让 helper 的控制能力保持 unsupported/read-only。

写入接口只在 `FanlineHelper` 使用的 `FanlineSMCController` 中暴露。每只风扇都按硬件报告的 min/max clamp，写后必须按风扇检查 manual mode 和目标 RPM 读回；任何一只失败都会尝试恢复全部风扇 automatic。读写 key 和 AppleSMC packet layout 属于私有/逆向接口，参考了 [exelban/stats 的传感器读取源码](https://github.com/exelban/stats/blob/master/Modules/Sensors/readers.swift)和 [其 SMC 实现](https://github.com/exelban/stats/blob/master/SMC/smc.swift)的公开协议线索，没有复制大段代码。

Intel 路径使用风扇模式 key/`FS! ` bitmask，并且逐风扇恢复。Apple Silicon 的 `F0Md`/`F0Tg` 直写是否被当前固件接受不能从读回 automatic 推断。公开的 [macos-smc-fan 研究](https://github.com/agoodkind/macos-smc-fan)以及 [exelban/stats 的 M3/M4 问题记录](https://github.com/exelban/stats/issues/2928)指出，部分 M3/M4+ 系统需要先写 `Ftst=1`，等待 thermal manager 让出控制，再重试模式和目标；恢复时要写回 `Ftst=0`。这些资料是第三方逆向研究，不是 Apple 承诺的 API。

因此，arm64 helper 将 Ftst handoff 作为实验性、可取消的阶段：

1. 先读取并验证温度、风扇全集和曲线，再以 root-owned dirty marker 持久化“将要控制”的状态。
2. 写 `Ftst=1` 最多尝试到 9 秒 monotonic deadline；XPC 请求立即返回 `mode=preparing`，不会阻塞 4 秒客户端调用。
3. watchdog 每秒最多推进一组风扇。每次用最新安全温度重新计算目标，然后用同一份目标为组内每只风扇各执行一次 mode/target 写入，再合并检查所有风扇读回；整组确认后才返回 `profile` 或 `override`。任一写入失败会在下一 tick 重试整组。
4. override 的 `expiresAt` 从全部风扇成功确认的时刻开始计算。新 apply/override 在 preparing 或 pending restore 时被拒绝；`.cancel`、`.automatic`、断连、睡眠、超时都会停止自定义写入并执行 automatic + `Ftst=0`。

应用安装后，在正常用户操作期间，已通过只读回查观察到本机两枚风扇均为 manual、目标均为5000 RPM、实际约4992/5007 RPM，且 helper marker 为 override。这是本机一个临时速度控制的实机证据，不能外推为所有 M4/系统版本均兼容。只有目标平台实际返回逐风扇 manual/target readback，UI 才能把 helper reply 视为控制成功；Ftst、模式或目标 key 不存在/被拒绝时应显示错误并恢复自动。未来若扩大覆盖面，必须先做 capability probe 和可取消的 handoff 实测，不能用“写调用返回成功”冒充风扇已改变。

## helper 失效恢复

`FanlineHelperEngine` 是串行状态机，`FanlineHelperOperations` 把硬件动作注入为可测试闭包。自定义控制有三层边界：

- dirty marker 在硬件写入前落盘；生产路径为 `/Library/Application Support/Fanline/managed-state.json`，目录/文件拒绝 symlink，并要求 root owner、无 group/world write。路径不安全或无法写入时不开始控制。
- 心跳租约为 6 秒，只有显式 `.heartbeat` 续租；status、曲线刷新和 preparing 的重试都不会自行续租。曲线每秒最多更新一次，并为每只风扇保存独立 `CurveController`。
- automatic 恢复会尝试所有风扇，然后尝试 `Ftst=0`，最后再验证每只风扇和聚合模式。任一步骤不能确认时保留 dirty/pendingRestore；下一次 tick 先重试恢复，期间不接受新的自定义写入。启动时发现旧 marker 也走同一恢复路径，以清除可能残留的 Ftst。

IPC 只有 `FanServiceProtocol.request(Data, reply:)` 一个窄方法。helper 在 listener 上设置由自身签名推导的 code-signing requirement（固定 app identifier `io.fanline.app`），XPC 根据 audit identity 验证连接；请求体限制为 1 MiB。helper 由 `io.fanline.helper` LaunchDaemon 承载，SMAppService 注册由用户在应用设置中触发；构建和打包不会自动注册服务。恢复尚未确认时，服务明确返回 `mode=recovering`，界面禁止新的自定义控制。

## 只读验证与未决事项

纯逻辑测试覆盖曲线刷新节流、心跳不被曲线续租、过热恢复、marker 过期/断连、partial speed write 回滚、pending restore 优先重试、超大 IPC 请求、Ftst 延迟成功、超时、取消和恢复失败门控。测试使用 fake operations，不打开 AppleSMC，也不写硬件。

已知未决事项如下：

- Apple 没有公开原厂 fan policy 的温度源、阈值或曲线；Fanline 的 die maximum 只是安全控制输入。
- AppleSMC user client、SMC key、HID product name 和 `Ftst` 行为是私有且随机型/系统版本变化的。当前 arm64 Ftst 流程是实验性边界，真实控制必须由用户主动授权并逐风扇读回确认。
- 自动化验证没有注册服务或发出调速请求。应用安装后，已观察到服务获授权并运行、一次5000 RPM临时控制，以及其到期后两枚风扇恢复automatic且dirty/managed标记清除；曲线连续升温、睡眠、崩溃和故障恢复仍需受控实机测试。证据与边界见 [VALIDATION.md](VALIDATION.md)。

相关系统接口：[SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)、[NSXPCConnection code-signing requirement](https://developer.apple.com/documentation/foundation/nsxpcconnection/setcodesigningrequirement(_:))。
