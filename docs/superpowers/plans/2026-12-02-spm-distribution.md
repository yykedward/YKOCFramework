# YKOCFramework 1.4.1 SPM 分发实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 发布 1.4.1，让消费者可以通过 Swift Package Manager 引入预编译的 `YKOCFramework.xcframework`，与 CocoaPods 并行。

**Architecture:** 在二进制分发仓库根目录新增 `Package.swift`，用 `.binaryTarget(url:checksum:)` 指向仓库内提交的 `YKOCFramework.xcframework.zip`；SPM 按 tag `1.4.1` 解析包，zip 通过 GitHub raw tag URL 下载。XCFramework 二进制本身不变，podspec 版本同步升到 1.4.1 但不推送 trunk。

**Tech Stack:** Swift Package Manager（binaryTarget）、XCFramework、CocoaPods podspec、Git tag。

**Spec:** 本文件即短设计（方案 A：zip 提交进仓库），经用户 2026-12-02 确认，1.4.1 为专为 SPM 适配的首个版本，不要求与 1.4.0 内容重叠。

## Global Constraints

- 版本号统一为 `1.4.1`；tag 为 `1.4.1`；podspec `spec.version` 为 `"1.4.1"`。
- 二进制产物不重建、不修改：使用仓库现有 `XCFramework/YKOCFramework.xcframework`。
- `Package.swift` 使用 `// swift-tools-version:5.6`，平台 `.iOS(.v15)`。
- binary target URL 固定为 `https://raw.githubusercontent.com/yykedward/YKOCFramework/1.4.1/XCFramework/YKOCFramework.xcframework.zip`。
- 不向 CocoaPods trunk 推送 1.4.1；不移动或删除已有 tag。
- 没有用户明确同意前，不 commit、不 tag、不 push。
- 所有验证必须实际运行并记录输出；未运行的项目不得声称通过。

## Review Focus

- **旧编译器消费方**：二进制由 Xcode 27 / Swift 6.4 构建，Swift 消费方需要同等或更新编译器；README 必须写明，不能暗示任意 Xcode 可用。
- **zip 顶层结构**：SPM 要求 zip 根目录直接包含 `YKOCFramework.xcframework`；多一层目录或符号链接丢失都会导致解析失败，需用 `unzip -l` 验证。
- **checksum 与 zip 不一致**：`Package.swift` 中的 checksum 必须来自最终提交的那个 zip；zip 重新生成后必须重算并更新。
- **tag 未推送时的 URL**：raw URL 依赖 tag 存在，push 前 404 属于预期；验证必须在 tag 推送后进行。
- **CocoaPods 用户路径**：podspec 升到 1.4.1 但 trunk 只有 1.4.0，README 不得声称 1.4.1 已可通过 CocoaPods 安装。

---

### Task 1: 生成并验证二进制 zip 与 checksum

**Files:**
- Create: `XCFramework/YKOCFramework.xcframework.zip`

**Interfaces:**
- Produces: zip 文件路径与 `swift package compute-checksum` 输出的 64 位十六进制 checksum，供 Task 2 使用。

- [ ] **Step 1: 生成 zip**

Run:
```bash
ditto -c -k --sequesterRsrc --keepParent XCFramework/YKOCFramework.xcframework XCFramework/YKOCFramework.xcframework.zip
```
Expected: 命令退出码 0，生成文件存在。

- [ ] **Step 2: 验证 zip 顶层结构**

Run:
```bash
unzip -l XCFramework/YKOCFramework.xcframework.zip | head -10
```
Expected: 所有路径以 `YKOCFramework.xcframework/` 开头，没有额外的顶层目录；`Info.plist` 位于 `YKOCFramework.xcframework/Info.plist`。

- [ ] **Step 3: 计算 checksum 并记录**

Run:
```bash
swift package compute-checksum XCFramework/YKOCFramework.xcframework.zip
```
Expected: 输出一个 64 位十六进制字符串；记录下来供 Task 2 使用。

---

### Task 2: 新增 Package.swift

**Files:**
- Create: `Package.swift`

**Interfaces:**
- Consumes: Task 1 的 checksum 字符串。
- Produces: product 名 `YKOCFramework`，target 名 `YKOCFramework`，供消费者 `.product(name: "YKOCFramework", package: "YKOCFramework")` 引用。

- [ ] **Step 1: 写入 Package.swift**

内容（`<CHECKSUM>` 替换为 Task 1 的输出）：
```swift
// swift-tools-version:5.6
import PackageDescription

let package = Package(
    name: "YKOCFramework",
    platforms: [
        .iOS(.v15)
    ],
    products: [
        .library(name: "YKOCFramework", targets: ["YKOCFramework"])
    ],
    targets: [
        .binaryTarget(
            name: "YKOCFramework",
            url: "https://raw.githubusercontent.com/yykedward/YKOCFramework/1.4.1/XCFramework/YKOCFramework.xcframework.zip",
            checksum: "<CHECKSUM>"
        )
    ]
)
```

- [ ] **Step 2: 验证清单可解析**

Run:
```bash
swift package dump-package
```
Expected: 输出 JSON 退出码 0；包含 `"name":"YKOCFramework"`、platform iOS 15.0、binary target 的 URL 和 checksum。

---

### Task 3: 更新 podspec 与 README

**Files:**
- Modify: `YKOCFramework.podspec:4`
- Modify: `README.md:16-39`（Requirements / Installation）
- Modify: `README.md:220-231`（Binary distribution）

**Interfaces:**
- Consumes: Task 2 的 SPM 包名与版本 1.4.1。
- Produces: 版本一致、文档准确的 1.4.1 发布内容。

- [ ] **Step 1: podspec 版本升到 1.4.1**

把 `spec.version = "1.4.0"` 改为 `spec.version = "1.4.1"`，其余不动。

- [ ] **Step 2: 验证 podspec 可解析**

Run:
```bash
pod ipc spec YKOCFramework.podspec | grep '"version"'
```
Expected: 输出 `"version": "1.4.1"`，退出码 0。

- [ ] **Step 3: README Requirements 增加 SPM 编译器说明**

在 Requirements 列表追加一条：
```markdown
- With Swift Package Manager, the bundled binary was built with Xcode 27 / Swift 6.4;
  importing it from Swift requires a compiler at least as new.
```

- [ ] **Step 4: README Installation 拆分为 CocoaPods 与 SPM**

将现有 Installation 内容改为两个子节；CocoaPods 部分保持原文，新增：
```markdown
### Swift Package Manager

1.4.1 is the first release that supports Swift Package Manager:

```swift
dependencies: [
    .package(url: "https://github.com/yykedward/YKOCFramework.git", from: "1.4.1")
]
```

Add the product to your target:

```swift
.product(name: "YKOCFramework", package: "YKOCFramework")
```
```

- [ ] **Step 5: README Binary distribution 补充 zip 说明**

在该节末尾追加：
```markdown
`XCFramework/YKOCFramework.xcframework.zip` is the same framework packaged for the
Swift Package Manager binary target declared in `Package.swift`.
```

---

### Task 4: 提交、打 tag、推送（需用户确认）

**Files:**
- Commit: `Package.swift`、`XCFramework/YKOCFramework.xcframework.zip`、`YKOCFramework.podspec`、`README.md`、本计划文档

**Interfaces:**
- Produces: 远端 tag `1.4.1`，供 Task 5 验证 raw URL。

- [ ] **Step 1: 检查工作区**

Run:
```bash
git status --short
```
Expected: 只包含上述预期文件，没有意外改动。

- [ ] **Step 2: 征得用户同意**

向用户展示将要提交/推送的文件与 commit message，得到明确同意后再继续。

- [ ] **Step 3: 提交**

Run:
```bash
git add Package.swift XCFramework/YKOCFramework.xcframework.zip YKOCFramework.podspec README.md docs/superpowers/plans/2026-12-02-spm-distribution.md
git commit -m "update 1.4.1"
```
Expected: 提交成功，工作区干净。

- [ ] **Step 4: 打 tag 并推送**

Run:
```bash
git tag 1.4.1
git push origin master
git push origin 1.4.1
```
Expected: 两条 push 均成功。

---

### Task 5: 远端 SPM 消费验证

**Files:**
- 临时目录（不提交）：`/tmp/ykocframework-spm-test/`

**Interfaces:**
- Consumes: 远端 tag `1.4.1` 与 raw zip URL。

- [ ] **Step 1: 验证 raw URL 可下载**

Run:
```bash
curl -sIL https://raw.githubusercontent.com/yykedward/YKOCFramework/1.4.1/XCFramework/YKOCFramework.xcframework.zip | head -5
```
Expected: HTTP 200；下载文件大小与本地 zip 一致。

- [ ] **Step 2: 创建临时消费包**

Run:
```bash
mkdir -p /tmp/ykocframework-spm-test/Sources/App
cd /tmp/ykocframework-spm-test
```
写入 `Package.swift`：
```swift
// swift-tools-version:5.6
import PackageDescription

let package = Package(
    name: "App",
    platforms: [.iOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/yykedward/YKOCFramework.git", from: "1.4.1")
    ],
    targets: [
        .target(name: "App", dependencies: [
            .product(name: "YKOCFramework", package: "YKOCFramework")
        ])
    ]
)
```
写入 `Sources/App/App.swift`：
```swift
import YKOCFramework
```

- [ ] **Step 3: 解析依赖并验证 checksum**

Run:
```bash
cd /tmp/ykocframework-spm-test && swift package resolve
```
Expected: 成功解析 1.4.1 并下载 binary artifact，无 checksum 错误。

- [ ] **Step 4: 清理临时目录**

Run:
```bash
rm -rf /tmp/ykocframework-spm-test
```
