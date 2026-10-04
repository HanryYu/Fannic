# Fanline — selected concept implementation review

## 本地签名迁移与真实控制验收 — 2026-10-04（当前版本）

从用户授权的 ssh-mac 仅迁入 Apple Development 身份及对应私钥，补齐并验证 Apple WWDR G3 中间证书；加密传输的临时文件已在两端清理。本机保留 Command Line Tools，未安装 Xcode。应用与 helper 同属 Team `LVKMK8ZPGF`，最终应用安装并启动于 `/Applications/Fanline.app`，strict 签名验证通过。

真实运行揭示并修复了两类缺陷：XPC 的 error/reply 回调继承 MainActor、却由后台队列调用导致崩溃；本机控制器在 Ftst metadata 查询返回明确的 `SmcNotFound (0x84)`，旧代码却强制等待该接口。回调现显式 Sendable；Ftst 仅在首次 metadata 明确缺失时无操作通过，保留手动目标与自动恢复回读。传输错误、无效长度、读数据阶段错误和曾见 Ftst 后的缺失均仍失败。恢复错误不再被 preparing 状态隐藏。

验收：SMAppService 的旧开发路径注册已更新为已安装签名版本，helper 处于 running，LWCR 校验 Team 与 signing identifier。签名 XPC 获得真实传感器数据；20 秒上限的短时 override 测试设定 2617 RPM，手动模式和目标已读回，机械启动后实测 2696 RPM，随后显式恢复并确认 System Automatic，持久标记为 `managed=false, dirty=false`。先前两秒启动等待不足已记录，未作为成功结果使用。

生产 Swift 6 类型检查、四类后台回调 smoke、恢复错误 smoke、CSMC 模拟传输回归通过；本机仍缺 XCTest，未声称 XCTest 全套运行通过。证据位于 `work/signing-migration/`，包含 `smc-key-readonly.log`、`control-check-settled.log` 与构建记录；可重复的 C 回归在 `Tests/CSMCBridgeTests/FirmwareHandoffTests.c`。原生 Computer Use 因 ScreenCaptureKit -3811 无法截图，本轮不声称完成鼠标交互或设置页视觉验收。

## 首次批准与重复选择 — 2026-10-04（上一轮历史）

重复选择已经运行且没有改动的配置时，不再重复写入或重新准备控制。等待系统批准期间变更配置只更新待执行选择，不再反复拉起系统设置；此时底栏提供可选的 Open System Settings 恢复入口，批准后仍自动继续，不需要再 Apply。

Debug 构建、浅深色等待状态渲染及 11 项生产 store 模拟断言通过（包含本轮两项新增场景）。真实签名和风扇写入仍待用户在 Xcode 准备开发签名身份。已核对本机使用 Command Line Tools，常规安装位置和 Spotlight 未找到 Xcode，codesigning 查询为 0 个有效身份；登录及建证书步骤依据 Apple 官方文档。

## 配置直接切换与控制不可用排查 — 2026-10-04（上一轮历史）

**Verdict: Blocked for real fan control — 交互实现及模拟验证完成，实际调速仍缺少可用开发者签名。**

用户指出选配置后仍要点击 Set up，而且功能无法使用。两处原因已确认：旧侧栏只执行编辑选择，底栏另行引导设置；当前交付 app/helper 均为 ad-hoc 签名、没有 TeamIdentifier，实际系统钥匙串也没有有效 codesigning identity。已登记的 `io.fanline.helper` 指向当前仓库 `dist/Fanline.app`，launchctl 显示 spawn failed / EX_CONFIG，没有正在运行的 helper；尚未确认 EX_CONFIG 的具体内部日志原因。未找到 `/Applications/Fanline.app` 或可恢复的已签名旧安装。

| Before | After | Why |
| --- | --- | --- |
| 侧栏仅换编辑对象，菜单又单独应用 | 侧栏点击/方向键、右键、菜单栏和快捷键共用 requestProfileActivation | 一次明确选择即可请求实际切换 |
| 首次设置与应用分成多个步骤 | 选配置时按需注册服务；macOS 首次批准后自动续接原选择 | 去掉 Set up 和首次 Apply 的重复操作 |
| 未签名版本仍引导无效授权 | 主窗口直接说明构建限制，设置中隐藏不能成功的授权入口 | 明确区分构建缺失与用户未批准 |
| 连续选择/取消可能留下迟到动作 | 最新选择排队、串行执行；取消/删除/退出清除待执行请求；退出和睡眠取消并等待在途任务 | 避免旧请求覆盖新选择或迟到生效 |

当前编辑仍保留：创建、导入、复制后的内部 select 不自动控制；编辑正在运行的曲线保留 Apply changes。温度、热状态、硬件能力和 helper 签名验证未放宽。生命周期中在途请求断开连接，以 helper 自有安全租期恢复；迟到回复不会重新标记激活。

验证：Debug 构建及 strict ad-hoc 签名校验通过；主窗口、等待批准、设置阻塞状态完成原生浅深色离屏检查。独立 Swift harness 直接编译生产 AppStore/Services，用模拟连接和服务验证 9 个场景：一次点击、批准续接、取消等待、删除等待、快速切换、取消在途、关闭时迟到回复、未签名构建、温度安全守卫。全部通过，未发送真实风扇写入；见 `work/profile-activation/smoke.log`。新增对应 XCTest 回归代码；当前环境缺少 XCTest，未声称套件运行通过。

待完成：在本机或构建机配置有效 Apple 开发者签名身份，构建真正可认证的 app/helper，再验收首次系统批准及真实曲线切换。用户已收到签名来源的待答问题。当前版本不能作为真实调速已恢复的交付。

## 控件细节打磨 — 2026-10-04（上一轮历史）

**Verdict: Approve with changes — 构建、浅深色渲染与隔离窗口按键路由通过；激活窗口中的完整鼠标/焦点验收尚未完成。**

根据用户三张局部截图继续修整真实控件，保留主窗口与设置页的信息结构。

| Before | After | Why |
| --- | --- | --- |
| Add / Remove 使用基础渐变、额外渐变、边框与阴影，深色表现为重金属高光 | 单色轻表面、单设备像素边线；悬停和按下仅改变表面明度，统一最小高度 28 点 | 减少装饰层叠与视觉重量，保留明确反馈 |
| 操作按钮居中于“标签＋输入框”整列，实际高于输入框 | 编辑行底部对齐；输入框及按钮均 28 点；选点菜单与标题左边缘对齐 | 修复截图里的垂直错位与细小横向偏移 |
| 输入框、默认尺寸步进器及单位各自分离 | 数值、单位和原生 small Stepper 合为同一输入表面 | 减少零碎轮廓，保持系统步进操作与原有数据提交逻辑 |
| 设置标签同时显示系统蓝色焦点效果与自绘轮廓，点击还强制设焦点 | focusEffectDisabled 去掉重复系统效果，保留单层中性焦点线；只在方向键导航时显式移动焦点 | 保留可达性，去掉截图中的双层外框 |
| 临时速度弹窗 Cancel 与 Apply 高度和风格不同 | 共用同一按钮样式，仅主操作使用强调色 | 保持按钮层级和尺寸一致 |

验证：Debug 构建及 strict 签名检查通过，`git diff --check` 通过。重新检查主窗口、设置与临时速度弹窗的浅深色原生离屏渲染；[主窗口深色](docs/images/main-dark.png)、[浅色](docs/images/main.png)、[弹窗深色](docs/images/temporary-speed-dark.png)。数据为原有隔离 fixture；本轮没有更改监听或风扇写入逻辑。

隔离 SwiftUI 窗口通过真实 NSEvent 派发验证 General → Display → Control → About → General → Display 的方向键路由和 first responder 转移（`work/control-polish/interaction.log`）。该窗口未成为系统 key window，动态 Form 的位图捕获也有合成异常，因此没有将该截图作为完整视觉证据，亦不宣称激活窗口下的系统焦点及鼠标端到端验收通过。本轮未为纯样式变更增加单元测试。

## 设置切换与自动监听 — 2026-10-04（上一轮历史）

**Verdict: Approve with changes — 构建、原生视图渲染及采样路径通过；完整原生键鼠验收仍受环境限制。**

本轮按 emil-animations、emil-design-foundations、emil-ui-polish、emil-ui-review、emil-unslop-design 检查，保留主窗口结构，重点处理 Settings 页切换与无需操作的自动采样。

| Before | After | Why |
| --- | --- | --- |
| 设置标签缺少完整焦点、悬停和按下反馈 | 固定 78 × 50 命中区，稳定字重与位置；左右方向键切页、选中语义及可见焦点 | 高频切换即时完成，不以动画拖慢键盘操作 |
| 内容视图可能继承上页滚动位置，重复辅助文案分散注意力 | 各页独立身份、固定 570 × 540 窗口；精简 About、Display、Control 的重复说明 | 保持切页稳定，突出当前设置 |
| 监听刷新与控制连接共用流程；服务错误混入硬件读数状态 | 独立自动采样任务，控制忙碌和 XPC 失败不阻止只读采样；控制错误独立显示 | 温度和 RPM 无需控制授权或点击按钮即可自动更新 |
| 服务返回空读数时可能跳过本机采样 | 保留已有只读数据并自动降级到本机 SMC；读失败自动重试，新的服务数据不会被较早的本机读取覆盖 | 空响应、短暂故障与异步竞态不再阻断监听 |
| Control 页有手动检查按钮，主窗口状态强调连接而非读数 | 移除手动检查入口；自动检查服务状态；底部显示 Monitoring / Connecting / Retrying | 不暗示用户必须操作才能监听 |

验证证据：

- Debug 构建及 strict ad-hoc 签名验证通过。所有四个 Settings 页、浅深色、隐藏菜单栏、动态内容预览及较长控制错误均完成原生 NSHostingView 离屏渲染，尺寸保持 570 × 540。无用截图替代真实控件。见 [Control](docs/images/settings-control.png)、[Display](docs/images/settings-display.png)、[深色错误状态](docs/images/settings-control-error-dark.png)。
- 独立 Swift 验证直接链接生产 AppStore、HardwareMonitor 和视图代码：模拟首次读取失败、控制 busy、重复 startMonitoring；无需调用 refresh 恢复采样；0 RPM 有效；后续采样时间递增；shutdown 后不再采样；空服务数据不丢弃在途本机样本，有效的新服务样本不被迟到的本机数据覆盖。全部断言通过。原始日志：`work/automatic-monitoring/smoke.log`。
- 沙盒外以当前普通用户运行只读生产路径，无界面操作、无授权、无风扇写入：11:08:45 UTC 自动获取 40.287°C / 0 RPM，11:08:47 UTC 再次取得新样本，状态为 System Automatic。日志：`work/automatic-monitoring/live.log`。这些真实样本不作为界面占位数据。
- 添加 `AutomaticMonitoringTests.swift` 回归测试；定向 XCTest 运行被当前 Command Line Tools 的 `no such module 'XCTest'` 阻挡，不声称 XCTest 套件通过。
- 原生 Computer Use 此前返回 ScreenCaptureKit -3811，本轮不声称实际鼠标/方向键切页、睡眠唤醒或系统批准流程已经端到端验收。仍需在具备可用原生捕获的环境完成该项。

已正常退出旧实例并启动最终 `dist/Fanline.app`。控制写入与监听分开：只读自动监听已验证；当前交付为 ad-hoc 构建，不能认证特权 XPC 控制服务。真实风扇写入仍要求合适的开发者签名及 macOS 首次服务批准，未绕过安全策略。

## 设置与固定转速交互 — 2026-10-04（上一轮历史）

用户要求参考 Macs Fan Control 优化部分设置交互。本轮保留上一轮主布局，集中改进设置组织、状态反馈及现有临时转速的入口。

参考：[官方功能与控制模式说明](https://crystalidea.com/macs-fan-control)、[官方预设说明](https://crystalidea.com/macs-fan-control/fan-presets)、[官方界面字符串](https://github.com/crystalidea/macs-fan-control/blob/master/languages/English.xml)。借鉴其模式区分及独立菜单栏显示设置，没有移植尚不支持的传感器选择或逐风扇控制。

- General：登录启动的等待批准、不可用、更新中与错误反馈放在开关旁；温度单位分段选择；刷新周期明确只影响显示。
- Display：可见性采用单选项；菜单栏内容有真实读数预览；隐藏菜单栏时禁用相应设置并说明恢复路径；温度来源与最高风扇转速的含义可见。
- Control：未安装、等待批准、已授权未连接、已连接和不可用有对应说明与下一步；刷新期间禁止重复请求；启动错误、服务错误与移除失败分开呈现；移除前仍要求确认自动控制已恢复。
- Fixed RPM：主窗口增加现有临时转速的直接入口。弹窗把 RPM、实际硬件范围及持续时间放在一起，明确作用于所有风扇且不修改曲线。范围取各风扇支持范围的交集，输入要求有限、整数且在范围内；显式点击 Apply 后才调用现有 setOverride。倒计时和自动恢复沿用原逻辑，保留 Until stopped。

视觉：四标签设置仍为 570 × 540，固定速度弹窗宽 470、内容按状态伸展。检查了浅深色、菜单栏隐藏/温度预览、服务不可用、主窗口服务就绪和临时速度弹窗。修复了 Control 页底部说明接近裁切的问题；使用系统字体、语义颜色、原生选择控件和现有细高光按钮，布局与文案均完整显示。证据：[Display](docs/images/settings-display.png)、[Control](docs/images/settings-control.png)、[固定转速](docs/images/temporary-speed.png)。这些均为原生离屏渲染，服务就绪和读数为隔离 fixture，不是实际服务授权或风扇写入证据。

验证：Debug 构建与严格 ad-hoc 签名验证通过；独立 Swift 检查实际生产输入校验代码的 19 项边界断言全部通过，未发送硬件命令；新增对应 XCTest 回归用例；本轮定向执行因本机缺少 XCTest 模块而停止，未声称测试套件通过。实机交互此前受 ScreenCaptureKit -3811 阻挡，本轮不宣称登录授权、系统设置跳转、弹窗输入或真实风扇写入通过端到端验证。当前本地应用仍为 UI／只读用途的 ad-hoc 构建。

## 编辑流程与布局优化 — 2026-10-04（上一轮历史）

本轮根据用户“整个布局不好、使用体验差”的最新反馈调整信息结构，取代此前保留原布局的方案。当前设计把流程集中为：左侧选择配置 → 中央曲线及其下方的选点／数值编辑 → 底部应用或设置控制服务。

**final result: passed — 原生视图渲染范围内。** 这不是实机交互验收结论。

### 当前布局与操作

1. 配置选择：196 点侧栏，固定新建、设置、导入导出入口，支持滚动和选中项定位；配置名称显示不下时可悬停查看全文。上下键处理限定于侧栏行的焦点，保留曲线自己的方向键编辑。
2. 曲线编辑：名称直接编辑，菜单保留复制与删除；曲线和选点下拉、温度、RPM、增删操作属于同一面板。传感器来源与硬件范围移入就近的信息弹层，硬件警告仍在主视图显示。
3. 控制操作：未连接服务时主按钮是 Set up fan control，连接后显示 Apply profile 和 System Automatic；原有 canApply、安全限制和 Preparing 取消逻辑保留。输入草稿以配置和点位 ID 归属，仅提交用户实际编辑的字段；侧栏切换、创建、复制及应用入口先提交编辑，避免陈旧视图值覆盖模型。
4. 窗口：最小及默认 960 × 640，可向上拉伸，曲线随窗口扩大；列表内容不再抬高最小窗口高度。设置仍为独立 570 × 540 窗口，菜单栏保持原生菜单。

### 视觉依据和检查

保留 Pieoneer 参考中的克制层次、内嵌控件与浅高光按钮，按 Fanline 编辑流程重排布局；未宣称按参考逐像素复刻。参考窗口 `work/pieoneer-redesign/reference-window.png` 与最终浅深色视图在同一次工具输出中比较。

| 检查面 | 结果 |
| --- | --- |
| 字体 | 系统字体，22 点配置标题；侧栏名称、字段标签、数值和辅助说明层次分明。长名称在主标题可见，侧栏截断有 tooltip。 |
| 间距与结构 | 24 点主内容边距，曲线与 80 点输入带合成一个编辑面板；操作区固定在底部。960 × 640 和 1200 × 800 下无内容裁切。 |
| 颜色与控件 | 语义明暗色、选中浅蓝侧栏行、淡边框及细高光按钮。未连接服务的主入口可用；就绪和只读状态分别渲染。 |
| 图像质量 | 曲线仍为实时矢量，图标使用 SF Symbols，当前主界面移除装饰点阵。无截图替代控件。 |
| 内容与状态 | 保留原有配置、监控、控制功能；通过布局调整降低信息密度，未增加新的产品字段。 |

证据：[主界面](docs/images/main.png)、[深色](docs/images/main-dark.png)、[Preparing／华氏温度](docs/images/main-edge.png)、[较大窗口](docs/images/main-large.png)、[21 条配置与长名称](docs/images/main-many-profiles.png)。均为真实 SwiftUI NSHostingView 离屏渲染，不含系统窗口外框；普通图为 960 × 640，较大窗口为 1200 × 800，每逻辑点一个像素。数据来自禁用监控和偏好持久化的隔离 fixture，未写入真实硬件。

迭代中修复：原生 List 选中材质离屏渲染黑块（改为可聚焦平面按钮行）；多配置推高视图理想尺寸（外层约束后仍保持 960 × 640 最小尺寸）；配置或点位切换后的旧输入归属问题；未编辑字段可能提交陈旧值的问题；增删按钮点击区域过小的问题。

### 验证边界

最终 macOS 26.5 SDK Debug 构建与严格 ad-hoc 签名验证通过；渲染覆盖浅深色、服务就绪、Preparing、12 点、硬件警告、21 配置及扩大窗口；`git diff --check` 通过。本次开始时能读取旧应用的 AX 控件结构，随后截图及后续原生交互连接返回 ScreenCaptureKit -3811。隔离交互测试 App 已构建和启动，但未完成交互测试，收尾已关闭。因此不宣称新侧栏键盘、拖动、输入提交、信息弹层或设置跳转通过实机测试。现有 XCTest 环境缺失未解决，未声称新增测试套件通过；ad-hoc 产物只用于 UI／只读检查。

## 保留原布局的控件细化 — 2026-10-04（上一轮历史）

用户最终要求：保留原有合理布局，参考 Pieoneer 设置的控件质感与视觉层次。中途的整窗分栏和装饰风扇方案已撤回；以下记录取代此前同日的布局方案，后续章节是历史记录。

**final result: passed — 仅限已渲染的原生视图内容。** 实机输入、窗口外框和权限流程仍有下述验证限制。

### 参考与当前证据

- [Pieoneer 官方参考](https://appahead.studio/assets/images/app-screenshots/pieoneer-v1-1-en-4.png)：原图 `work/pieoneer-redesign/reference.png`（2880 × 1800）；窗口裁切 `reference-window.png`（1892 × 1476）。参考窗口与最终主视图已在同一次工具输出中并排检查。按用户要求借鉴控件语言，不复制参考布局。
- 当前主界面：[浅色](docs/images/main.png)、[深色](docs/images/main-dark.png)、[华氏温度和 Preparing 状态](docs/images/main-edge.png)，均为 900 × 600。保持顶部配置卡片、左曲线、280 点右检查器和底部状态栏。
- 设置：[General](docs/images/settings-general.png)、[Control](docs/images/settings-control.png)、[About](docs/images/settings-about.png)，均为 570 × 540；另检查隐藏图标、菜单栏温度选择和深色状态。设置仍使用独立窗口，菜单栏仍使用原生菜单。
- 图片由实际 SwiftUI `NSHostingView` 以每逻辑点一个像素渲染，不包含原生窗口外框，不是实机屏幕截图。测试数据为 Balanced、70°C / 3200 RPM、当前温度 65°C、两风扇范围 2317–7826 RPM；禁用监控和偏好持久化，不写硬件。另用仅渲染的服务就绪 fixture 检查蓝色 Apply 状态，不代表真实服务已授权。

### 五项设计检查

| 项目 | 当前结果 |
| --- | --- |
| 字体 | 系统字体；主标题、配置名、分组标题和次要标签有明确层级。Temperature 标签固定 75 点且单行，数字使用稳定对齐。 |
| 间距与布局 | 原布局不变；曲线有独立底板，检查器分成两个内嵌组，操作固定在底部。拖动说明移到曲线标题下，避免重复挤占右侧空间。 |
| 颜色与控件 | 系统语义底色、浅色选中卡片、细边框、输入框内阴影、按钮细高光与按下状态；浅深色均已检查。未授权 Apply 保持禁用。 |
| 图像质量 | 图表和缩略图仍为实时矢量，图标使用 SF Symbols。仅背景纹理使用 Image Gen 生成的低对比青紫点阵素材 `Resources/PreviewBackdrop.png`；不使用截图充当控件。降低透明度时隐藏纹理。 |
| 文案与内容 | 保留既有设置和控制入口、硬件范围、恢复与授权说明；只压缩重复提示并调整位置，不添加产品功能或虚假硬件数据。 |

### 已修复的迭代问题

1. 撤回不符合最新要求的整体布局重构，恢复原主窗口与原生菜单。
2. 背景纹理越界遮盖顶部配置卡片：改为严格按所属区域尺寸裁切。
3. Temperature 标签换行：调整标签宽度并限制单行。
4. 右侧硬件范围在 Preparing 状态下被挤出：移走重复说明、收紧组间距；最终两行范围及取消入口均完整可见。
5. 设置 TabView 的离屏渲染出现黑块：改为窗口内部图标标签页头，保留原设置状态绑定；Control 最后一组内容在 540 点高度完整显示。

### 构建与验证边界

macOS 26.5 SDK Debug 构建成功，严格 ad-hoc 签名验证通过，产物为 `dist/Fanline.app`。最终渲染覆盖主窗口浅深色、服务就绪示例、华氏温度／10,000 RPM／Preparing、12 个曲线点、硬件警告，以及全部设置页浅深色；所有 fitting size 与目标尺寸一致。`git diff --check` 通过。

本机 Command Line Tools 缺少 XCTest，测试套件未运行成功。原生 Computer Use 捕捉返回 ScreenCaptureKit `-3811`，因此实机鼠标、键盘、窗口外框、菜单跟踪、登录启动和权限授权未完成自动化验证。ad-hoc 构建用于 UI／只读检查，不代表具备特权服务所需的正式签名。保留原工作区其他未提交修改。

## Fixed-size GUI refinement — 2026-10-03

The main content now has a single 900 × 600 point size, enforced by a fixed root frame and the scene's content-size resizability. The inspector is 280 points wide. Earlier adaptive/compact sizes below are historical.

Profile cards have clearer text/curve hierarchy; New profile and Settings remain outside the scrolling library. Selection changes reveal the selected profile. The chart uses primary/secondary grid lines, a gradient fill, selected-point guides and a halo. The tooltip moves below points near the top boundary. Temperature-source details sit below the chart, leaving the inspector focused on editing, hardware limits and pinned actions.

Visual verification used actual NSHostingView renders at 900 × 600, comparing the previous screenshot with the revised view. Light, dark, and Fahrenheit / 10,000 RPM / preparing-control fixtures are saved as `docs/images/main.png`, `main-dark.png`, and `main-edge.png`. All three reported a 900 × 600 fitting size. Inspector spacing was tightened after the initial render clipped the last fan's limits; the final three captures show the complete limits and pinned actions. Fixtures disable monitoring and never write to hardware.

Release build and strict code-sign verification passed using the installed macOS 26.5 SDK and SwiftPM native build system. This machine's macOS 27 SDK is missing SwiftUI macro components. No valid development identity is available, so the local bundle is ad-hoc signed for UI/read-only preview, not privileged-service authorization. The bundle at `dist/Fanline.app` opened successfully through LaunchServices.

The XCTest suite could not run because the installed Command Line Tools lack XCTest. Native Computer Use capture returned ScreenCaptureKit -3811, so interactive resizing, keyboard/drag gestures, native window chrome and real fan control are not claimed as verified. Prior test results below belong to earlier work, not this revision.


## Compact layout and visibility update

The current editor defaults to 860 × 540, with an 820 × 510 minimum and a fixed 260-point chart. Profile tiles are 116 × 64; the inspector is 268 points wide, with scrolling details and pinned actions. An explicit Settings button remains visible beside the profile library. The current main, compact, and General Settings images in `docs/images` replace the larger earlier captures described below.

General Settings now persists three visibility modes: menu bar and Dock, menu bar only, and hide both. Reopening the application restores access to the main window without changing the saved mode. Legacy preferences retain their existing values.

Validation: all 52 tests passed, including preference migration/persistence, visibility mapping, reopen routing, and native offscreen renders at both compact sizes. The release app builds and passes strict signature verification. Native computer-use inspection timed out, so live Dock/menu transitions and Finder reopening are not claimed as interactively verified. Installation over `/Applications/Fanline.app` requires approval; the built candidate is `dist/Fanline.app`.

The original concept review below records the earlier layout and its historical acceptance limits.

final result: passed

Scope: **rendered native view content**. This is not a pass for live window chrome, menu tracking, authorization, or physical fan control; those acceptance gaps are recorded in [VALIDATION.md](docs/VALIDATION.md).

## Visual truth and evidence

- User-selected direction: the third generated concept, [selected-concept.png](docs/images/selected-concept.png), 1488 × 1058 pixels, including the surrounding desktop, native window frame, and menu-bar example.
- Implementation: [main.png](docs/images/main.png), 1120 × 740 pixels; [main-compact.png](docs/images/main-compact.png), 900 × 620 pixels; [settings-general.png](docs/images/settings-general.png) and [settings-control.png](docs/images/settings-control.png), 570 × 540 pixels each.
- These are the actual SwiftUI views rendered by `NSHostingView` at one bitmap pixel per logical point. CSS dimensions and browser deviceScaleFactor do not apply. No screenshot was stretched or rescaled for a claimed pixel-exact match.
- State: light appearance, three preset profiles, Balanced selected at 70°C / 3200 RPM. An injected, clearly read-only hardware fixture has two fans, 65°C, and hardware limits of 2317–7826 RPM. No fixture is shipped as fallback telemetry.
- The concept and implementation images were opened together in the same comparison input. The main chart/profile/inspector proportions were compared within app content, excluding the reference desktop and title bar. Settings were checked as the requested extension to the selected direction.

## Findings and resolved iterations

1. **[P2, fixed] Inspector overflow.** Early point-input layout could exceed the available inspector height and hide actions. The inputs now use compact native horizontal rows. Secondary information scrolls, while Apply and setup/cancel actions stay pinned at the bottom. Post-fix evidence is both main-view images; all profile tiles, chart controls, Apply, and the setup link remain visible at 900 × 620.
2. **[P2, fixed] Default-size source clipping.** Pinning actions initially cut the source label at the default size. Reduced vertical spacing and removal of duplicated policy copy make the full source visible at 1120 × 740. At the minimum size, secondary details can be reached by scrolling without moving the action area.
3. **[P2, fixed] Control settings content below the fold.** Adding the experimental-hardware explanation pushed the final protection copy outside the initial 490-point content height. The Settings scene and render fixture now use 540 points. The complete Control page is visible in the post-fix evidence.
4. **[P2, fixed] Curve fill shape.** The original area-path construction could restart its path before closing to the baseline. It now draws each segment explicitly and closes only at the baseline. The rendered translucent area follows the visible polyline correctly.

## Required fidelity surfaces

| Surface | Review |
| --- | --- |
| Typography | Native system typography, clear title / field / secondary-text hierarchy, monospaced numeric readings. Concept typography is interpreted at native desktop density rather than copied from generated pixels. |
| Spacing and layout | Horizontal profile library, dominant left chart, 278-point right inspector, and a persistent bottom status strip preserve the selected composition. Default and minimum sizes keep primary actions available. |
| Colors and tokens | Semantic native surfaces and text, system accent blue, a thin curve and quiet area fill. Disabled Apply reflects the actual unauthorised state. Only light appearance was visually captured. |
| Image quality | The curve and thumbnails are live vector plots. Native controls use runtime system symbols. The original curve artwork for the app icon is reproducible from source; no screenshot is used as application UI. |
| Copy and content | Profiles remain temperature curves. Temporary speed uses a separate duration flow. The app discloses its built-in temperature source and experimental control status, and includes the requested Settings entrances and functionality. |

## Intentional adaptations

- Reference menu speeds are examples; implementation speed choices are constrained by the connected fans' shared hardware limits.
- The plotted RPM domain starts at zero and expands to encompass both curve points and hardware limits. This avoids suggesting that an arbitrary reference ceiling of 6000 RPM is universal.
- Profile name editing, hardware limits, service setup, and a cancellable Preparing state are added to make the concept operational.
- The reference's active blue Apply button becomes disabled before authorization. The rendered fixture does not pretend that privileged control is available.
- Native title-bar/settings-tab chrome is supplied by SwiftUI scenes, not drawn into the view. Offscreen content rendering does not capture that chrome.

## Validation and residual gaps

App-store tests cover profile creation/duplication/rename/deletion, point clamping and persistence, preferences, preparing-state transitions, and read-only gating. Render smoke tests produce the evidence above. Source-level inspection verifies toolbar SettingsLink, menu-bar SettingsLink, the Settings scene's Command-comma integration, speed → duration menus, and System Automatic actions.

ScreenCaptureKit returned `-3811` for native computer-use capture. Accordingly, actual mouse dragging, native menu tracking, tab switching, Command-comma, window chrome, dark-mode rendering, and the System Settings authorization flow are **not** claimed as end-to-end tested. The visible view-content comparison has no remaining actionable P0/P1/P2 findings; the separate native-interaction and hardware acceptance work remains documented.

Later runtime observation did confirm native status-menu traversal, a running authorized service, a real 5000-RPM temporary override, and automatic fan modes after the recorded expiration. These runtime checks add functional evidence but do not replace the missing visual/native-input automation coverage.
