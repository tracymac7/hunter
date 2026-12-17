# Hunter · 镜架答疑助手

Hunter 帮助定制镜架商家从小红书和抖音的公开讨论中识别求助，起草有用的回答。1.5 版支持在 Mac 上点击「一键全部评论」，按队列顺序发布符合条件的小红书草稿。也可以只操作一张卡片。抖音仍使用应用内的原帖发布流程。

举个例子，面对「想定制一副 155 mm 宽的镜框，预算 800 元，能做吗？」，助手会把它排入「待答疑」，建议先核对总宽的量法和报价范围。「镜架断了，后来已经配好了」会被过滤。示例均为虚构内容。

## 在 Mac 上运行

需要 Apple 芯片、macOS 14 或更高版本，以及带 macOS SDK 的 Xcode 工具链。构建只用系统框架和命令行工具，脚本执行本地临时签名，不包含 Apple 公证。

```bash
git clone https://github.com/tracymac7/hunter.git
cd hunter
bash macos/build.sh
open "macos/build/镜架答疑助手.app"
```

运行 Codex 搜索还需要本机存在受信任的 Codex CLI，支持联网搜索、临时会话、忽略用户配置和结构化输出。可用现有 CLI 登录或在应用的「Codex 设置」输入 OpenAI API Key。无需启用 Codex 也能站内搜索、识别和拟稿。

点击「载入示例」即可查看 8 条虚构发言的分组和草稿。无需开放平台凭证。只想试试需求判断和获客成本测算，也可以在本地打开 [HTML 试跑手册](docs/eyewear-pilot.html)。

```bash
open docs/eyewear-pilot.html
```

## 使用流程

1. 选小红书后点左上角「账号设置」，用小红书 App 扫描 Hunter 卡片中的官方二维码，在手机上确认。搜索之前也会检查账号，需要登录时先扫码，确认后自动继续。抖音保留内嵌页面登录。
2. 输入需求并点「Codex 搜索」，应用使用 CLI 生成搜索词，自动在当前平台逐词搜索。已有单个关键词可直接按回车。小红书工作台默认显示进度和结果统计。平台要求额外验证时在应用内完成。
3. 每个词最多读取 20 张已呈现的结果卡片。确认页面与关键词匹配后，在本机按作品去重、过滤和拟稿。标题只是候选信号，需回到原帖核实语境。
4. 需要补充原文或评论时，可手动框选识别并校对，再点「筛选需求并起草回复」。
5. 在「答疑队列 → 待答疑」核对问题、编辑草稿，不想发送的点「忽略」。点顶部「一键全部评论（N）」立即按顺序公开提交这 N 条。只想发一条时用卡片上的「一键评论」或「一键回复」。
6. 每条提交后重新打开笔记核对账号和内容，确认后移至「已处理」。可以中途停止。登录失效、账号变化或结果不明时会停止整批，结果不明的条目会锁定，避免重发。

搜索不会触发发布，Hunter 不发送私信。Codex 搜索只向 CLI 发送主题和平台名称。截图识别、分类和拟稿在本机完成。队列和提交记录随退出清空，网站登录数据和剪贴板需单独管理。

## 文档和代码

| 入口 | 内容 |
| --- | --- |
| [需求与对话决策](docs/project-context.md) | 为什么做、方案怎样演变、当前边界与后续验证 |
| [操作说明](docs/usage.md) | 截图、校对、分组、回到原帖，以及误判处理 |
| [两周试跑手册](docs/eyewear-pilot.html) | 24 个候选词、8 个判断样例、4 种来源和成本测算，包含后续方案 |
| [应用入口](macos/App.swift) · [工作台](macos/Controller.swift) | 窗口、导入、去重、浏览器和剪贴板交互 |
| [界面](macos/Workspace.swift) · [内嵌平台](macos/Platform.swift) · [小红书账号](macos/RedAccount.swift) · [自动搜索](macos/StationSearch.swift) | 登录、导航、分平台存储和选区截图 |
| [Codex 搜索](macos/CodexSearch.swift) | CLI 发现、认证方式、搜索词与候选作品校验 |
| [判断逻辑](macos/Engine.swift) | 搜索链接、OCR、分类和答复模板 |
| [小红书评论](macos/Comment.swift) · [发布测试](macos/tests/CommentChecks.swift) | 目标核对、批量与单条提交、回查与防重复 |
| [构建脚本](macos/build.sh) · [回归用例](macos/tests/Checks.swift) | 构建、签名和本地行为检查 |

## 本地检查

在仓库根目录执行以下命令。测试使用内置样例、内存中的中文图片和模拟 CLI，覆盖分类、链接过滤、密钥传递、超时和跨平台切换，不需要真实账号或密钥。StationChecks 使用本地测试页和实际 WebKit 验证自动提交、登录等待、批量搜索、队列入库、取消和剪贴板保护，不能代表平台线上结果。

CommentChecks 在隔离页面验证单条和批量提交、跳过错帖、中途停止、账号变化与未确认结果。测试不会向真实用户发布评论。

```bash
mkdir -p macos/build
files=(macos/{Engine,Platform,RedAccount,StationSearch,Comment,CodexSearch,Controller,Workspace}.swift)
for test in Checks StationChecks CommentChecks; do
  swiftc -module-cache-path macos/build-cache/macos14 -target arm64-apple-macosx14.0 "${files[@]}" "macos/tests/$test.swift" -o "macos/build/$test"
  "macos/build/$test"
done
```
