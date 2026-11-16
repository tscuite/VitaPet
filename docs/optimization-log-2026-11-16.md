# VitaPet 全自主代码优化日志(2026-11-16)

授权范围:诊断 → 优化 → 验证 → 记录 → 交付,一次一处改动、单独提交。

## 0. 环境探测

| 项目 | 结果 |
| --- | --- |
| 系统 | macOS 27.3(26C5035r),已运行 11 天 |
| Swift | 6.4.2(swift-driver 1.168.6),仅 Command Line Tools |
| xcodebuild | 不可用(无 Xcode,xcode-select 指向 CLT) |
| 工程 | 纯 SwiftPM(无 .xcodeproj),scheme/target 概念不适用 |
| 可用构建 | INSTALL=0 bash scripts/build_app.sh(自动选 MacOSX26.5.sdk,绕开 CLT 缺 SwiftUI 宏插件的 27.x SDK) |
| 可用测试 | 6 个项目检查脚本;swift test 无法构建(CLT 缺 XCTest)→ 完整单元测试未运行,属环境约束 |

验证手段:以「release 构建通过 + 6 个检查脚本全绿」为最低验证基线;启动耗时、Instruments 采集在本环境(无 Xcode、单实例锁)不可自动量化,改动收益以构建警告数与检查脚本结果量化。

## 1. 基线(含工作区既有未提交改动)

- 构建:通过(增量 2.5s,全量约 84s)
- 检查脚本:check_companion / check_fs_events / check_usage_ui / check_usage_monitor / check_rendering / check_shuttle 全部 PASS
- 运行时(安装版,已运行 2d21h):idle 0.6-0.7% CPU、RSS 29MB、无 VitaPet 崩溃报告、主线程阻塞在事件循环、全部后台线程空闲
- 构建警告:20 条 = 16x ld 搜索路径噪声(CLT 环境固有,非仓库可修)+ 2x 真实 Swift 警告(ImplicitStrongCapture)
- 静态扫描:无 try!/as!/越界 fatalError;Timer 生命周期配对完整;NotificationCenter 观察者有移除;20 个 @unchecked Sendable 逐一核对均有 @MainActor/actor/NSLock 保护;OllamaService/DatabaseManager/MCPClient/EventBus 均为 actor;ConfigManager/ChatViewModel 为 @MainActor

## 2. 问题清单(按收益/风险排序)

| # | 问题 | 严重度 | 依据 | 处置 |
| --- | --- | --- | --- | --- |
| 1 | PetWindowController.swift:563 Task 隐式强捕获 self,与 621 行 [weak self] 不一致 | 低 | 构建警告 | 已修(ea29757) |
| 2 | PetInteractionManager.swift:512 闭包隐式强捕获 leader,与 513 [weak leader] 不一致 | 低 | 构建警告 | 已修(e357e19) |
| 3 | check_rendering 在显示器休眠时确定性假失败 | 中(测试基建) | pmset displaysleepnow 复现,基线提交同样失败 | 已修(0e74798) |
| 4 | 16 条 ld 搜索路径警告 | 不可修 | CLT 环境固有 | 记录跳过 |
| 5 | AppDelegate 4078 行、SettingsView 3387 行过大 | 维护性 | wc -l | 拆分高风险、无量化收益 → 建议人工评估,不动 |
| 6 | 性能/线程安全/内存 | 已达标 | idle 0.6% CPU、29MB RSS、隔离完整、FSEvents/CodexActivity/渲染节拍已在前几轮优化 | 无动作 |

## 3. 改动明细

### 改动 1 — ea29757:mouse-up Task 显式捕获 self
- 问题:见清单 #1;Task 保持强捕获是正确语义(点击处理不应被拆台中断),但隐式写法触发警告、意图模糊。
- 改法:Task { → Task { [self] in,加注释说明内层 DispatchWorkItem 保持 [weak self]。行为不变。
- 验证:release 构建通过;真实 Swift 警告 2→1。

### 改动 2 — e357e19:group-follow 闭包显式捕获 leader
- 问题:见清单 #2;外层 asyncAfter 闭包为构造内层 weak 桶隐式强捕获 leader。
- 改法:外层闭包加显式 [leader](转发语义不变);tracking 目标仍弱持有 leader,生命周期不变。
- 验证:全量干净重建通过;真实 Swift 警告 1→0(剩 16 条全为 ld 噪声);check_rendering、check_companion PASS。
- 插曲:提交时 check_rendering 假失败(管道 tail 吞退出码),后证实与改动无关,见改动 3。

### 改动 3 — 0e74798:check_rendering 保持显示器唤醒
- 问题:显示器休眠(本机 3 分钟无输入自动休眠)时 display link 暂停,SKView 无法在 350ms settle 窗口内进入 15fps 静态回退节拍,"Static fallback must remain responsive" 断言确定性失败。在基线提交 e2fe965 上复现同样失败,证明是环境敏感而非代码回归。
- 改法:脚本用 caffeinate -u -d -i 运行检查(-u 唤醒已休眠显示器,-d -i 运行期间保持显示/系统唤醒);无 caffeinate 时回退原样运行。断言未弱化。
- 验证:pmset displaysleepnow 后运行 PASS;正常状态 PASS;bash -n 通过。

## 4. 最终验证对比

| 指标 | 基线 | 最终 |
| --- | --- | --- |
| release 构建 | 通过 | 通过 |
| 6 检查脚本 | 6 PASS | 6 PASS |
| 真实 Swift 警告 | 2 | 0 |
| 总警告 | 20 | 16(均为 CLT ld 噪声) |
| check_rendering 显示器休眠鲁棒性 | 确定性假失败 | PASS |

无法自动量化:启动耗时(单实例锁 + 无 Xcode Instruments)、单元测试通过率(CLT 缺 XCTest,完整单元测试未运行)。

## 5. 停止说明

问题清单已清空(#4 环境固有、#5 标注人工评估)。工作区既有未提交改动(usage bar / FSEvents,前次会话产物)按约定保留原状,未纳入本次提交。
