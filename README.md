# TaskDeck

[English](README.en.md) | 简体中文

## 网页试用版

[打开 TaskDeck 网页版](https://taskdeck.frostblast.cn/) · [查看更新日志](CHANGELOG.md)

TaskDeck 同时维护 macOS 版和网页版。使用 Node.js 22.13 以上版本和系统自带的 zip，在仓库根目录运行 `node scripts/build_web.mjs`，打开生成的 `outputs/web/index.html` 即可试用。首次打开有示例任务，可以直接编辑、计时、复盘，也可以选择 **Remove sample data** 清除示例，保留自己新建的任务。

网页版的数据保存在当前浏览器中。通过 **Import & export** 手动导入或导出 Mac 版兼容的 JSON 备份。导入会替换现有工作区，两个版本之间没有自动同步个人数据。网页提醒需要保持页面打开。

查看[网页版使用、双端测试和站点接入说明](docs/WEB.md)。

## 在时间轴上安排一天或一周

点击 **Planner**，Mac 上也可按 `⇧⌘L`。在 **Day** 或 **Week** 里查看各方向的未完成任务。周一是一周的开始。收件箱里的任务可以直接选时间加入计划。

拖动任务起始日的时间块，按 15 分钟对齐。点击任务也可以输入精确时间。先查看起止时间和重叠的任务，有冲突时需点 **Move anyway** 才会保存。取消预览会保留原计划。

时间块按当前估时显示，跨午夜的任务分天展示，预算仍计入开始日。移动时间块会保留截止日、自定义提醒和正在运行的计时器。冲突检查只覆盖 TaskDeck 内的安排。可把会议录成任务，应用不会读取系统日历。

## 单独设置提醒

任务可以关闭提醒、按计划时间提醒，或自选提醒日期和时间。收件箱里的想法也能单独设置提醒。手动改期会保留自定义提醒，按计划提醒则跟随计划。生成下一次重复任务或跳过一次时，自定义提醒和截止日会一起顺延。

Mac 版使用已授权的系统通知。网页版需要保持页面打开，同时到期的提醒会一起列出。跨端传递自定义提醒请使用 2.10.0 或更新版本。

## 整理专注记录

在报告区打开专注历史，可按时间段筛选，或搜索任务、方向和备注。忘记开计时器时，可以为已有任务补记。只改备注会保留原始秒数，修改起止时间会重新计算用时。跨午夜的记录可以整体修改，报告仍按天分摊。

两个任务的专注时段可以首尾相接。重叠、未来时段和当前计时器占用的时段不能补记。删除需要确认，最近一次手动修改可在当前工作区撤销。导入或恢复备份会清空撤销记录。

## 截止日、重复与筛选

计划日决定当天的时间预算和按计划发送的提醒。截止日可以单独设置，收件箱任务也可以有期限。手动改期不会改变截止日。计划晚于期限时，任务卡会提示。

按天、周、月重复可设 1 到 99 个单位，工作日模式会跳过周末。可以选择从计划日或实际完成日计算下一次。跳过一次会同时顺延计划和截止日，不会留下完成记录。

在 Mac 搜索栏点书签，或在网页版打开 **Filters**，可保存当前列表、方向、搜索词和筛选条件。日期每天重新计算。视图保存在当前设备。降级前请保留新版 JSON 备份。

## 快速录入和空档推荐

在 Mac 菜单栏或网页任务列表下方输入 `撰写初稿 @明天/14:30 30m #设计 !1`。确认预览后按回车，任务会排到明天 14:30，预计 30 分钟，方向为设计，优先级为紧急。关闭解析即可保留原文。Mac 可在设置中按需开启全局快捷键 `⌃⌥⌘N`。

在今天或方向视图选择 15、30 或 60 分钟。推荐会扣除已记录的专注时间，优先显示紧急且快到期的任务。开始专注不会更改任务的日期。[查看完整语法和筛选规则](docs/WEB.md#quick-entry)。

## 估时复盘

任务首次设为 60 分钟，后来改为 90 分钟，累计专注 85 分钟。今日预算使用最新的 90 分钟，完成报告仍与最初的 60 分钟比较，显示多用 25 分钟（+42%）。复盘汇总只包含有计时记录的已完成任务。没有记录的任务显示为未计时，明确记录的 0 秒仍参与比较。

旧版任务以升级或导入时保存的估时为准。每次生成新的重复任务，使用当时的估时重新起算。

## Fork 后在自己的 Mac 上安装

需要 Apple Silicon Mac 和安装了 Swift 6 的完整版 Xcode；主应用支持 macOS 13+，桌面 Widget 需要 macOS 14+。当前本机打包脚本仅生成 Apple Silicon 版本。首次使用 Xcode 时，请先完成其许可协议和组件安装。

1. 打开 [TaskDeck 仓库](https://github.com/USYDDonghaoLi/TaskDeck)，点击右上角 **Fork**，将仓库复制到自己的 GitHub 账号。
2. 在“终端”中克隆自己的 Fork 并构建本机测试包（把 `YOUR_GITHUB_USERNAME` 换成你的 GitHub 用户名）：

   ```bash
   git clone https://github.com/YOUR_GITHUB_USERNAME/TaskDeck.git
   cd TaskDeck
   zsh scripts/package_app.sh
   ```

3. 构建成功后，在访达中将 `outputs/TaskDeck.app` 移到“应用程序”文件夹。若已安装旧版，先在应用的“设置”中导出 JSON 备份、退出 TaskDeck，再选择“替换”；不要同时保留多个同名应用副本。替换应用不会删除保存在用户资料目录中的任务数据库。
4. 首次启动时，如果 macOS 提示安全确认，请确认代码来自你信任的 Fork，再右键应用选择“打开”；若系统询问是否允许访问 TaskDeck 的共享数据目录，请允许，以便读取任务和专注记录。

此脚本生成的是 **ad-hoc 临时签名包，仅供本机测试**，不需要付费 Apple Developer 账号；系统桌面 Widget 可能不会出现在小组件库。要让 Widget 稳定可用，需按下文“构建”章节为主应用和 Widget 配置同一个 Development Team。要向他人分发，请走正式签名与公证流程，不能直接发送此测试包。Fork 功能也不等于获得重新分发或商业使用许可；参见下方“公开仓库说明”。

TaskDeck 是一个本地优先、极客风格的原生 macOS TODO 与专注管理应用，使用 SwiftUI 构建。它把长期方向、精准行动、时间预估、专注计时和复盘报告放在同一个工作台中。

## 公开仓库说明

本仓库已经公开，用于展示 TaskDeck 的设计、实现与持续迭代过程。仓库只包含源码、测试、文档和不含个人数据的演示材料；你的任务数据库、专注记录、JSON 导出、自动备份、签名证书和本机发布配置均不会被 Git 跟踪。

- 发现普通问题或希望提出功能建议，请使用 [GitHub Issues](https://github.com/USYDDonghaoLi/TaskDeck/issues)。
- 安全漏洞或可能涉及隐私的数据泄露，请按照 [SECURITY.md](SECURITY.md) 私下报告，不要创建公开 Issue。
- Public 仅代表源码可见。仓库目前尚未选择开源许可证，因此不自动授予复制、修改、分发或商业使用权。

## 功能

### 每日计划

- 菜单栏快速添加的任务和其他未排期任务进入 Inbox（收件箱），按 `⌘4` 查看。点击任务卡片的日历按钮即可加入今天。
- 今日完成率只统计排在今天的任务。以前未完成的工作单列在「已逾期」，Tomorrow 显示明天，Next 7 Days 按日期列出从今天起七天内的待办。
- 点击今日计划卡上的 Budget 或进入「设置 → 任务编辑」调整每日时间预算。本机默认 8 小时，可按 15 分钟调整。计划超出时，可用 Move to tomorrow 选择一项延期到明天 09:00。
- 已经完成的计划任务保留预计用时。Focused 显示今天所有任务的专注时间，包含正在运行的计时。报告按实际完成日期统计，单项累计时间可跨日。

详见[竞品调研与产品路线](docs/PRODUCT_ROADMAP.md)。

### 任务、专注与报告

- 使用“大方向 + 精准任务描述 + 预计时间”创建任务
- 新建或编辑任务时，通过可搜索下拉菜单匹配已有方向，也可直接创建新方向
- 为任务拆分可单独勾选的子任务，重复任务会复制一套未完成步骤
- 通过任务卡片上的铅笔编辑名称、预计时长、优先级、备注和日程
- 支持每天、工作日、每周和每月重复任务
- 一键延期到一小时后、明天或下周一
- 通过 macOS 系统通知发送提醒
- 针对具体任务开始、暂停、继续和结束专注计时
- 结束专注时可选择仅停止、完成任务或切换下一项，并可记录本次完成内容
- 专注开始后可在屏幕顶部显示悬浮控制条，可在设置中选择始终显示、划过顶部把手时展开或完全隐藏
- 在顶部专注悬浮栏中直接勾选或恢复当前任务的子任务，不中断计时
- 可选番茄钟支持自定义专注/休息时长、轮次提醒和自动开始休息
- 闲置返回时询问是否计入离开期间，避免虚高的专注报告
- 显示连续完成天数和最近 12 周活动热力图
- 自动生成日、周、月完成与实际专注报告
- 复制 Markdown 战绩，或导出一页式 PDF 行动报告
- 可置顶并跨桌面显示的紧凑任务板
- 原生 WidgetKit 桌面小组件：小号显示今日完成率，中号显示前三个待办，大号显示方向、任务和预计时间
- 通过 App Intents 直接在小组件中勾选完成，并通过深链接定位到应用内对应任务
- 任务、专注记录和 Widget 共用本地 SQLite 数据库
- 每次修改前自动备份，并保留最近 30 份可恢复数据库
- 任务先移入回收站，可立即撤销、稍后恢复或永久删除
- 在设置中浏览自动备份、检查完整性，并安全恢复任务与专注数据
- 全局搜索任务、方向、备注和子任务，并叠加优先级与日期筛选
- 通过菜单栏快速添加任务，无需先打开主窗口
- 支持 `⌘N` 新建、`⌘F` 搜索、`⌘⌥F` 清除筛选、`⌘1/2/3/4` 切换任务流、`⌘⇧D` 打开桌面板、`⌘⌥K` 打开专注任务切换器和 `⌘⌥J` 切换到最近任务
- 全新安装且没有任务时显示双语新手引导；已有任务的用户不会被打断
- 为任务、子任务、专注、报告、筛选和桌面板控件补充 VoiceOver 标签与状态
- 内置原生 XCTest 目标，使用独立临时数据库验证核心数据安全与兼容性
- 通过设置窗口导入或导出完整 JSON 归档
- 在设置窗口切换简体中文与英文，语言偏好会自动保存
- 支持 Hardened Runtime、Universal Binary、Developer ID、Apple 公证和 DMG 公开发布流水线
- 发布前自动检查任务数据、JSON、证书、邮箱和本机路径是否被误打包

## 隐私与数据

TaskDeck 不会上传任务内容。1.5 起，任务、专注记录和运行中的计时统一保存在 App Group 内的 SQLite 数据库，主应用与 Widget 使用事务化读写：

```text
~/Library/Group Containers/group.local.taskdeck.shared/TaskDeck/
├── taskdeck.sqlite3
└── Backups/
    ├── Database/       # 每次修改前备份，最多 30 份
    └── Legacy/         # 迁移前 JSON 的额外副本

~/Library/Application Support/TaskDeck/
├── tasks.json            # 升级前原文件，迁移后仍保留
├── focus-sessions.json   # 升级前原文件，迁移后仍保留
└── focus-runtime.json    # 升级前原文件，迁移后仍保留
```

升级应用不会删除已有任务。1.5 首次启动会优先读取 1.4 的共享 `tasks.json`，再迁移专注 JSON；原文件不会被移动、覆盖或删除。导入 JSON 前也会先备份当前数据库。

1.6 又增加了旧开发 App Group 到正式发布 App Group 的只读 SQLite 迁移：正式版首次启动会复制任务、专注历史和运行中计时，旧数据库原样保留。1.7 的删除操作改为回收站，并提供经过完整性校验的数据库备份恢复；升级时只新增可空字段，不会删除已有任务。1.8 启用早已预留的子任务关系表，因此不需要破坏性迁移。1.9 不改变数据库结构；XCTest 始终使用临时目录，新手引导也不会读取或修改任务。2.3 仅为专注记录新增可空的总结字段，迁移前会自动备份数据库；番茄钟、闲置检测和最近任务偏好只保存在本机。完整隐私声明见 [PRIVACY.md](PRIVACY.md)。

## 系统要求

- 主应用需要 macOS 13.0 或更高版本
- 原生桌面 Widget 需要 macOS 14.0 或更高版本
- Apple Silicon Mac（当前打包脚本目标为 arm64）
- Swift 6 工具链（仅源码构建需要）

## 构建

```bash
zsh scripts/check_logic.sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project TaskDeck.xcodeproj -scheme TaskDeck \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
zsh scripts/package_app.sh
```

也可以在 Xcode 中选择 `Product → Test`（`⌘U`）运行同一组 XCTest。测试数据仅写入系统临时目录并在结束后清理。

构建结果位于 `outputs/TaskDeck.app`，压缩包位于 `outputs/TaskDeck-macOS.zip`。

`scripts/package_app.sh` 会生成供本机测试的 ad-hoc 签名包。macOS 要求 Widget 扩展使用 Apple Development 或发行证书签名，才能稳定出现在系统小组件库中。完整 Widget 构建流程：

1. 安装完整版 Xcode，打开 `TaskDeck.xcodeproj`。
2. 在 TaskDeck 与 TaskDeckWidget 两个 Target 的 Signing & Capabilities 中选择同一个 Development Team。
3. 保留并注册 App Group `group.local.taskdeck.shared`，然后运行 TaskDeck Scheme。

项目已包含独立 Widget Target、嵌入阶段、App Sandbox、App Group 和 App Intents 配置。以后提交 Mac App Store 时也应从该 Xcode 工程 Archive。

### 官网公开发布

```bash
cp scripts/release.env.example scripts/release.env
cp scripts/privacy_denylist.txt.example scripts/privacy_denylist.txt
zsh scripts/check_release_readiness.sh
zsh scripts/release_taskdeck.sh
```

公开发布流水线会构建 arm64 + x86_64 Universal 应用，执行 Developer ID 导出、两层 Apple 公证、票据附加、Gatekeeper 检查、隐私审计和 SHA-256 生成。详细步骤见 [官网直发指南](docs/PUBLIC_RELEASE.md)。

## 使用

本机测试包如保存在同步目录，请先把 ZIP 复制到未同步的本地文件夹，再解压。同步服务可能给应用和 Widget 附加 Finder 属性，影响签名校验。

1. 解压 `TaskDeck-macOS.zip`，将 `TaskDeck.app` 拖入“应用程序”。
2. 第一次打开时，如 macOS 显示安全确认，请右键应用并选择“打开”。
3. 添加精准任务，然后使用播放按钮开始专注。
4. 点击悬浮条的“结束专注”可仅停止、完成任务或切换下一项；也可以填写本次成果。
5. 使用 `⌘⌥K` 打开带搜索和方向分组的切换器，使用 `⌘⌥J` 快速切回最近任务。
6. 点击任务卡片上的铅笔，可修改名称、预计时长和优先级。
7. 点击右上角“设置”，可切换语言，并将顶部专注悬浮窗设为“始终显示”“划过时显示”或“不显示”；划过模式平时只保留屏幕顶部的小把手，鼠标移入后展开完整控制条。
8. 设置中还可配置番茄钟与闲置检测、管理回收站、浏览/恢复自动备份，以及导入/导出 JSON。
9. 从右侧报告面板查看日、周、月战绩或导出 PDF。
10. 点击“桌面悬浮”打开常驻桌面的迷你任务板。
11. 在桌面空白处右键“编辑小组件”，搜索 TaskDeck，并选择小号、中号或大号。

## 项目结构

```text
Sources/TaskDeck/   SwiftUI 应用源码
WidgetExtension/    WidgetKit + App Intents 扩展源码
Assets/             应用配置
TaskDeck.xcodeproj/ 可签名、可归档的 Xcode 工程
scripts/            构建与逻辑检查脚本
outputs/            使用说明、更新说明和示例报告
```

## 版本

当前版本：TaskDeck 3.0.0（Build 26）。

这是一个持续迭代的个人 Vibe Coding 项目。公开仓库不包含作者或用户在 TaskDeck 中创建的任务数据；每次提交和发布也会经过自动隐私检查。
