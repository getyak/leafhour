# 03 弱网先读，断点续存：实现与验证记录

日期：2027-01-02。基线：`origin/main` `2946325d27fa126b8e1d235f305a4bc2ba049e08`。
本轮改动：`NativeCopyChunkStore` 已校验分块持久化、`CloudNativeCopy` 断点续传、
`OfflineBookSaves` 持久化保存任务与重启/重连自动续传、网络恢复后重试下一章预取。

## 实现摘要

- 服务端 `native-reading-copy` 公开 plan 增补 `partHashes`（字段为加法兼容；旧客户端忽略，
  新客户端逐块核对 SHA-256）。服务端原有的整包 SHA、gzip、模型、`/verify`、owner/book/快照/TTL
  校验保持不变。
- `NativeCopyChunkStore` 位于账号书房根目录 `native-copy-chunks/`，key 由
  `ownerID + bookID + contentVersion + snapshotId + archiveSha256 + partBytes` 派生；
  落盘前校验块长度和哈希，复用前再次校验；损坏块只删除自身并单独重下；manifest 不匹配只重置
  对应 key；整本发布成功后按账号/书/版本清理。分块不进入 `books/`，残包不能成为阅读副本。
- `CloudNativeCopy` 逐块检查本地已校验分块，只向 `/native-copy/part?archive=...&offset=...`
  请求缺失块；保留原有整包 SHA、gzip CRC/边界、JSON 身份、`/verify` 与账号 generation 栅栏。
  只有`importCloud` 整包校验并原子发布后才清理分块缓存。
- `OfflineBookSaves` 在开始保存时把 `PendingOfflineSave` 原子写入
  `states/offline-save-jobs.json`（含 owner，校验账号目录）；成功发布、显式取消时移除；
  失败、进程被杀或账号切换保留任务与已校验分块。iOS/Mac 启动、登录、网络恢复（NWPathMonitor）
  都会调用 `resumePending`；网络恢复同时重试当前阅读器的下一章预取。
- 笔记、草稿和锚点仍保存在书籍包之外的 `states/<bookID>.json`；整本替换与进程重启不改变它们。

## 自动化验证（本机实际运行）

| 检查 | 命令/范围 | 结果 |
|---|---|---|
| 服务端契约 | `node --test tests/native-reading-copy.test.mjs` | 12/12 通过（含公开 `partHashes` 字段与每块哈希比对） |
| LeafhourCore 全量 | `swift test --package-path apps/ios/LeafhourCore`（macOS，isolated worktree，Debug） | 573 个测试通过，2 skipped，0 失败；新增 `NativeCopyResumeTests` 6 项全覆盖 |
| Mac 应用 | `swift test --package-path apps/macos --filter DesktopShelfDownloadTests` | 5/5 通过，含新增 `testRelaunchResumesDurableOfflineSaveWithoutManualRetry` |
| Mac 应用 UI 可选字计时 | `swift test --package-path apps/macos --filter WeakNetworkOpeningTests` | 1/1 通过（20 次冷开 + 20 次缓存重开） |
| iOS 应用构建 | `xcodebuild -project apps/ios/Leafhour.xcodeproj -scheme Leafhour -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' ... build` | **BUILD SUCCEEDED** |
| iOS 应用 UI 可选字计时 | `xcodebuild test ... -only-testing:LeafhourAppTests/ReaderLayoutTests/testWeakNetworkWeakCopyOpeningAndCachedReopenReachSelectableTextWithinBudget` | **TEST SUCCEEDED**（20 次冷开 + 20 次缓存重开） |
| 关联服务端套件 | `node --test tests/native-reading-copy.test.mjs tests/reading-view.test.mjs tests/library-chapter-store.test.mjs` | 53/53 通过 |

新增 Core 用例覆盖：跨新 store/client（模拟重启）只请求缺失分块；损坏分块只重下自身；账号、
版本、快照、归档摘要四维隔离；中断副本不得替换已验证章节书且笔记/草稿/锚点在重启后保留；
`OfflineBookSaves` 持久任务在重新实例化后自动续传、发布后清空分块；跨账号 chunk store 拒绝。

## 12 MiB 弱网杀进程验证

环境：macOS 27.2.1 arm64（Darwin 27.2.0），Xcode 27.3 / Swift 6.4.4，
iOS 26.5 Simulator（iPhone 17 Pro，UDID `02B4F0C1-A92F-469D-9DCC-5ED13F119507`）。
探针 `tools/weak-network-probe` 以 Debug 构建，直接链接生产 `LeafhourCore`；iOS 通过
`simctl spawn` 运行，进程在主机会被真实 SIGKILL。

### 夹具与限速

- 合成书：144 章，`compressedBytes = 12,582,912`（恰好 12 MiB，12 × 1 MiB parts），
  `uncompressedBytes = 18,771,973`，`sha256 = 8a12619c6080ca6889fe363d730f696ac4916f13e9a93272034c1cd30f8093ea`。
- 目标章：`/reading?chapterOnly=1` 响应 125,890 B；`/chapters/c001` 响应 120,513 B；
  均 ≤128 KiB（131,072 B）。夹具与校验细节见 `tools/weak-network/fixture.mjs` 和
  `fixture-mac.json`。
- 限速代理：每个响应先等待 150 ms RTT，再以 375,000 B/s（3,000,000 bit/s = 3 Mbps）
  分片写入；对 `/native-copy/part` 单独记账。控制 JSON 与正文分块分开统计。

### 故障注入步骤

1. 每个运行使用独立账号 UUID 与账号根目录；探针先通过 3 Mbps/150 ms 代理打开首章
   （`openingReadingCopy`），导入章节副本并写入一条笔记、一个草稿和锚点，再启动
   `OfflineBookSaves.save`。
2. 代理按已发送的 `/native-copy/part` 正文字节累计，达到 25%/50%/90% 阈值时：
   - 读取探针写入的 pid 文件；
   - 宿主对真实探针进程发送 `SIGKILL`；
   - 代理立即进入 blackhole（丢弃连接）并保持约 1 秒，确认进程不存在；
   - 恢复代理，用同一账号根目录重新启动探针（不带 `--start`，只能从持久化 pending 任务和
     已校验分块恢复）。
3. 探针完成整包校验、`importCloud` 原子发布后写结果 JSON；宿主断言：
   - `complete`、`listedOfflineReady`、`pendingRemaining == 0`；
   - 新建 `OfflineLibrary` actor 重读的笔记、草稿、锚点均在；
   - 第二次会话首个分块 offset > 0 且不包含 offset 0；
   - 归档正文重复字节 = 总发送正文 − 12,582,912 ≤ 1,048,576（≤1 MiB）。
4. 每个平台 3 断点 × 10 次（共 60 次）；并发 5，各运行独立限速代理与状态根目录。

### 字节账（如实测）

每行单位为字节；`额外重复` = 总 archive part 字节 − 12,582,912。控制响应总计每次运行
128,419 B（含首次首章打开 125,890 B 与 plan/verify），单列且不计入 1 MiB 正文预算。

| 平台 | 断点 | 通过 | 首次正文发送（范围） | 恢复正文发送 | 额外重复（min / median / max） | 恢复首个 offset | 恢复 offsets |
|---|---|---:|---|---:|---|---:|---|
| macOS | 25% | 10/10 | 3,145,728 | 10,485,760 | 1,048,576 / 1,048,576 / 1,048,576 | 2,097,152 | 2,3,4,5,6,7,8,9,10,11 MiB |
| macOS | 50% | 10/10 | 6,291,456 | 7,340,032 | 1,048,576 / 1,048,576 / 1,048,576 | 5,242,880 | 5,6,7,8,9,10,11 MiB |
| macOS | 90% | 10/10 | 11,325,010–11,327,260 | 2,097,152 | 839,250 / 841,125 / 841,500 | 10,485,760 | 10,11 MiB |
| iOS | 25% | 10/10 | 3,145,728 | 10,485,760 | 1,048,576 / 1,048,576 / 1,048,576 | 2,097,152 | 2,3,4,5,6,7,8,9,10,11 MiB |
| iOS | 50% | 10/10 | 6,291,456 | 7,340,032 | 1,048,576 / 1,048,576 / 1,048,576 | 5,242,880 | 5,6,7,8,9,10,11 MiB |
| iOS | 90% | 10/10 | 11,324,635–11,327,260 | 2,097,152 | 838,875 / 840,375 / 841,500 | 10,485,760 | 10,11 MiB |

结果：**macOS 30/30、iOS 30/30 恢复完整**；全部 60 次笔记、草稿、锚点保留，全部 60 次
恢复未再请求 offset 0，全部 60 次正文额外传输 ≤1 MiB。逐次明细见
`ledger-mac.csv`、`ledger-ios.csv`。每个运行总耗时约 41.4–45.0 秒
（含一次 1 秒断网等待与两次进程启动）。

说明：25%/50% 断点正好落在 1 MiB 边界；被杀时最后一个已发出但尚未原子落盘的整块会被重新请求，
所以实测额外重复为恰好 1 MiB；90% 断点落在第 11 块中段，只重下该未完成块，额外重复约
0.80 MiB。这符合“每块立即校验落盘、只补缺块”的设计上界。

## 首章打开与缓存重开（实际运行）

### Core 路径（真实本地 HTTP 代理限速）

`tools/weak-network/open-benchmark.mjs` 在同样的 3 Mbps / 150 ms 代理下运行 20 次首章打开，
再在缓存命中后断网（无网络请求）运行 20 次重开。测量边界是生产 Core 路径：
`openingReadingCopy → importCloud → readingOpening → ReaderSession`，并断言
`preparedTextWindow.matchesSource(session.chapter)` 且章内有正文，即首章可选文本窗口的数据
已就绪。

| 平台 | 冷开 P50 / P95 / max（ms） | 冷开请求数 / 目标章最大响应 | 重开 P50 / P95 / max（ms） | 重开期间网络请求 | 完整校验+译文 P95（ms） |
|---|---|---:|---|---:|---:|
| macOS | 507.4 / **524.7** / 622.1 | 20 次，均仅 `/reading`；最大 125,890 B；`/native-copy` 0 次 | 2.6 / **4.3** / 6.3 | 0 | 12.1 |
| iOS Simulator | 515.6 / **526.7** / 777.4 | 20 次，均仅 `/reading`；最大 125,890 B；`/native-copy` 0 次 | 4.0 / **6.2** / 9.5 | 0 | 16.0 |

逐次数据见 `open-mac.csv/json`、`open-ios.csv/json`。

### 应用层至真实可选字（实际 UI 测试）

在应用测试内使用 3 Mbps / 150 ms 的 URLProtocol 限速响应（目标章 JSON 120,695 B ≤128 KiB），
每端各 20 次冷开和 20 次缓存重开，计时到真实界面文本视图可选中：

- iOS Simulator：`LibraryModel.openCloudBook → ReaderSession → TextReadingView / UITextView`，
  断言 `isSelectable`、文本非空、在窗口内；冷开 P95 **520.9 ms**（max 705.4），
  缓存重开 P95 **10.4 ms**（max 11.1）。
- macOS：`DesktopLibrary.open → openLocal → DesktopReader / DesktopProseTextView`，
  断言 `isSelectable` 且含目标正文；冷开 P95 **987.3 ms**（max 1,041.6），
  缓存重开 P95 **217.8 ms**（max 218.6）。Mac 冷开较高但低于 2,500 ms 门槛。

目标门槛（冷开 P95 ≤2.5 s，重开 P95 ≤0.5 s）在两端应用层测试均通过；原始输出见
`ui-selectable.txt`。应用层测试的限速由测试进程内 URLProtocol 模拟（而非外部代理），
且不是物理设备/Release 构建。

## 未测项与边界

- 未覆盖真实 iPhone/Mac 物理设备、Release 构建、真实点击手势到系统可选字的硬件首帧与低电量/
  内存压力；应用层可选字测试为 iOS 26.5 Simulator 与 macOS 测试宿主。
- 应用层 UI 测试的网络延迟由进程内 URLProtocol 按 375,000 B/s + 150 ms 模拟；真实外部代理
  已用于 Core 探针与 60 次杀进程测试，但未与 UI 测试合并为同一进程链路。
- 物理设备上的 3 Mbps / 150 ms 网络（Link Conditioner）未跑；iOS 杀进程结果来自 iOS 26.5
  Simulator 中通过 `simctl spawn` 执行的生产 Core 探针。
- 串号/混版/损坏分块/过期归档(410)/快照变化(409) 由 `NativeCopyResumeTests` 与服务端测试覆盖，
  未在真实部署服务器上做 30 次故障注入；本轮 60 次杀进程只注入正常网络断开与 SIGKILL。
- 未在本次自动化中验证：取消后重新保存的 UI 状态、真实账号云同步队列在长时间断网后的完整回放、
  并发多设备同时下载同一本书、VoiceOver/大字号。

## 复跑方法

完整步骤与命令见 `tools/weak-network/README.md`。核心命令：

```sh
node --test tests/native-reading-copy.test.mjs
swift test --package-path apps/ios/LeafhourCore
swift test --package-path apps/macos --filter DesktopShelfDownloadTests
swift build --package-path tools/weak-network-probe --scratch-path /tmp/leafhour-probe-mac
swift build --package-path tools/weak-network-probe --scratch-path /tmp/leafhour-probe-ios \
  --triple arm64-apple-ios17.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)"
node tools/weak-network/verify.mjs --platform mac --binary /tmp/leafhour-probe-mac/out/Products/Debug/weak-network-probe --workdir /tmp/leafhour-bench-mac --runs 10 --concurrency 5
node tools/weak-network/verify.mjs --platform ios --sim booted --binary /tmp/leafhour-probe-ios/out/Products/Debug-iphonesimulator/weak-network-probe --workdir /tmp/leafhour-bench-ios --runs 10 --concurrency 5
node tools/weak-network/open-benchmark.mjs --platform mac --binary /tmp/leafhour-probe-mac/out/Products/Debug/weak-network-probe --workdir /tmp/leafhour-open-mac
node tools/weak-network/open-benchmark.mjs --platform ios --sim booted --binary /tmp/leafhour-probe-ios/out/Products/Debug-iphonesimulator/weak-network-probe --workdir /tmp/leafhour-open-ios
```
