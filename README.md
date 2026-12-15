# Hunter · 镜架答疑助手

Hunter 帮助定制镜架商家从小红书和抖音的公开讨论中识别求助，起草有用的回答。第一版面向使用普通个人号的运营者，在 Mac 上处理手动选取的文字或截图。浏览、核对和发布由人完成。

举个例子，面对「想定制一副 155 mm 宽的镜框，预算 800 元，能做吗？」，助手会把它排入「待答疑」，建议先核对总宽的量法和报价范围。「镜架断了，后来已经配好了」会被过滤。示例均为虚构内容。

## 在 Mac 上运行

需要 Apple 芯片、macOS 14 或更高版本，以及带 macOS SDK 的 Xcode 工具链。构建只用系统框架和命令行工具，脚本执行本地临时签名，不包含 Apple 公证。

```bash
git clone https://github.com/tracymac7/hunter.git
cd hunter
bash macos/build.sh
open "macos/build/镜架答疑助手.app"
```

点击「载入示例」即可查看 8 条虚构发言的分组和草稿。无需开放平台凭证。只想试试需求判断和获客成本测算，也可以在本地打开 [HTML 试跑手册](docs/eyewear-pilot.html)。

```bash
open docs/eyewear-pilot.html
```

## 使用流程

1. 选平台和搜索词，打开站内搜索。在求助帖或作品的评论区寻找具体问题。
2. 按作品分批导入有权处理的文字或截图。校正 OCR 结果，删去身份信息，每行保留一条完整发言。
3. 检查「待答疑」「待核对」「已过滤」。编辑草稿，返回原帖核实发言人和后续回复。
4. 在平台内手动答复，回到助手标为已处理。关闭窗口后队列清空。

工具不自动抓取全站内容、不自动发评、不发送私信。分类使用本地规则和可用的中文句向量，草稿来自可编辑模板。浏览器和剪贴板可能保留各自的历史记录。

## 文档和代码

| 入口 | 内容 |
| --- | --- |
| [需求与对话决策](docs/project-context.md) | 为什么做、方案怎样演变、当前边界与后续验证 |
| [操作说明](docs/usage.md) | 截图、校对、分组、回到原帖，以及误判处理 |
| [两周试跑手册](docs/eyewear-pilot.html) | 24 个候选词、8 个判断样例、4 种来源和成本测算，包含后续方案 |
| [应用入口](macos/App.swift) · [工作台](macos/Controller.swift) | 窗口、导入、去重、浏览器和剪贴板交互 |
| [判断逻辑](macos/Engine.swift) | 搜索链接、OCR、分类和答复模板 |
| [构建脚本](macos/build.sh) · [回归用例](macos/tests/Checks.swift) | 构建、签名和本地行为检查 |

## 本地检查

在仓库根目录执行以下命令。测试使用内置样例和内存中生成的中文图片，不需要平台账号，不会发布消息。

```bash
mkdir -p macos/build
swiftc -module-cache-path macos/build-cache macos/Engine.swift macos/Controller.swift macos/tests/Checks.swift -o macos/build/checks
macos/build/checks
```
