# 跨设备、切译文与听书定位交接验收

2027-01-02。以合成双语语料在隔离本地环境中实现并验证共享 Locator v2：Web、iOS 与 macOS 的阅读、听书和临时查阅位置都能回到同一句，换版或歧义位置不会被静默采用。未使用生产账号、用户书籍或真实模型。

## 实现范围

- 共享定位字段：`locatorVersion: 2`、显示的文本层（原文/直译/意译）、译入语言、该层 UTF-16 偏移、SHA-256 文本指纹和前后文校验（前 24、后 40 个 UTF-16 单元）。原文继续使用 Unicode 标量坐标；译文位置禁止写入 `sourceCharacterOffset`，不以译文百分比映射源坐标。
- 同步与服务端：阅读和听书位置各自保存、各自使用修订号（CAS）。服务端校验版本、文本层、译文目标语言、指纹、上下文与偏移；备份恢复同样校验；源版本迁移只映射唯一精确段落，否则把旧位置保留在 `retainedPositions`（最多 20 条）。
- Web：保存精确文本点位置；恢复时按指纹与上下文校验，只有一个上下文候选时重建位置，多个候选或译本变化时提示并回退段落，旧位置保留在恢复备份；切译文按句序映射；临时查阅保留阅读原点；听书位置独立同步，并在打开时优先接上较新的听书位置；切换目标语言同样映射或提示。
- iOS 与 macOS：共享 Swift Locator 解析器；CloudBookSync 支持阅读与听书独立字段和冲突/无效远端位置提示；打开时可由较新听书位置交接；临时查阅只改变显示锚点，不写阅读进度，可返回之前位置；译文层恢复校验指纹/上下文/句序，失败时提示并回段落。
- 阅读器主包预算未提高：新增的定位运行时放在共享外置模块 `app/reader-locator-runtime.mjs`，主包 JS 为 327,648/327,680 字节，CSS 为 204,412/204,800 字节。

## 验收矩阵结果

明细见 [2027-01-02-locator-handoff.json](2027-01-02-locator-handoff.json)，逐条记录预期文本、实际落点/文本、同步版本、恢复路径和通过状态。

| 验收项 | 结果 |
| --- | --- |
| Web、iOS、Mac 六个有向组合（Web→iOS、Web→Mac、iOS→Web、iOS→Mac、Mac→Web、Mac→iOS），每组 20 次：长段 5、重排 5、同句重复 5、离线冲突 5 | 120/120 通过；每组 20/20 |
| 同版可定位样本（长段、重排、同句重复 × 原文/直译/意译） | Web 90/90 首屏命中（真实 Chrome 视口）；iOS 90/90 落点命中目标句；Mac 90/90 落点命中目标句；均高于 89/90 要求 |
| 换版或歧义样本（版本变更 10、译文变更 10、歧义上下文 10） | Web 30/30 提示并可回退；iOS 30/30 提示并可回退；Mac 30/30 提示并可回退 |
| 离线冲突 | 30 次过期写入均被服务端 CAS 以 409 拒绝，最新位置保持不变，新旧位置均保留在恢复备份；自动覆盖 0 次 |
| 错书与错译本 | Web 浏览器 4 次错书 + 4 次错译本均提示且未采用；平台校验同样拒绝；自动采用计数为 0 |
| 听书交接 | Web 真实页面 2/2 命中：较新听书位置覆盖旧阅读位置、以及只有听书位置时都打开同一句 |
| 切译文 | Web 真实页面从直译切意译按句序落到同一句（可见）；iOS/Mac 由共享解析器和测试覆盖 |
| Web 发送端捕获 | 真实 Chrome 阅读页捕获 90/90 个定位文本点，层与偏移落在目标句内，指纹与上下文写入定位 |

## 复跑命令与证据

1. 共享模块、服务端持久化、备份、严格校验、离线冲突与恢复测试：

   `node --test tests/reading-locator.test.mjs tests/reading-locator-handoff.test.mjs tests/reading-progress.test.mjs tests/library-reading.test.mjs tests/offline-position.test.mjs tests/progress-sync.test.mjs tests/reader-pagination.test.mjs tests/reader-page-inputs.test.mjs tests/reader-entry.test.mjs tests/reader-return.test.mjs tests/source-revisions.test.mjs tests/source-revision-restore.test.mjs tests/reading-pending-backup.test.mjs tests/reader-chat-workspace.test.mjs tests/book-audio-web.test.mjs tests/library-account-chat.test.mjs tests/reader-web-build.test.mjs tests/audio-boundary-graph.test.mjs tests/reader-tool-focus-boundary.test.mjs tests/reader-annotation-assets.test.mjs tests/offline-reader-boundary.test.mjs tests/ui-locale-graph.test.mjs tests/reading-preferences.test.mjs tests/library-reading-preferences.test.mjs tests/reader-view.test.mjs tests/ui-locale-reader-foundation.test.mjs tests/reader-import-feedback.test.mjs tests/reader-note-refresh.test.mjs tests/observability-browser.test.mjs`（427 项通过）

2. Swift 共享 Core 全量：`swift test --package-path apps/ios/LeafhourCore --jobs 2`（580 项，3 项跳过，0 失败；跳过含普通环境缺少跨端交换文件的 Mac→iOS 用例）。
3. Mac 原生全量：`swift test --package-path apps/macos --scratch-path <mac-scratch> --skip-update --jobs 2`（149 项，3 项跳过，0 失败）。
4. iOS App 无签名 Simulator 构建：`xcodebuild -project apps/ios/Leafhour.xcodeproj -scheme Leafhour -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' ... CODE_SIGNING_ALLOWED=NO build`（成功）。
5. 完整跨端矩阵（需要本机 Chrome 与 Playwright 模块；临时交换目录和 Mac scratch 自定）：

   `LEAFHOUR_PLAYWRIGHT_MODULE=<playwright/index.mjs> node tools/verify-locator-handoff.mjs --exchange <dir> --mac-scratch <scratch> --report docs/verification/2027-01-02-locator-handoff.json`

   该脚本先用 Web 模块与真实浏览器生成/接收定位，再调用 Core 与 Mac 测试交换 iOS/Mac 生成的载荷，最后运行 30 次真实 LibraryService CAS 冲突并汇总上述计数。

## 边界与未覆盖

- 90 个同版样本的 Web 首屏命中由无头 Chrome 真实视口与 DOM Range 测量；iOS 与 Mac 的命中由真实共享解析器/平台恢复函数验证落点偏移与目标句文本，未在本轮自动化中逐条驱动 SwiftUI/AppKit 像素首屏或 Simulator 画面。
- 临时查阅返回在 Core 测试中验证（阅读进度不随查阅移动、返回原层）；Web 的引用/注记返回由现有页面与工作区测试覆盖，本轮矩阵未新增 Web 脚注 UI 的逐例浏览器录制。
- 未在真实 iPhone/iPad 或物理 Mac 上人工操作，也未验证 Safari/Firefox、VoiceOver、慢网与生产账号同步；生产发布与 App Store/TestFlight 上传不在本轮范围。
- 中文文章式导读未改动；新增界面文案复用了既有阅读器键或简短双语文案，未新增模型调用。
