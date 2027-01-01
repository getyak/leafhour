# iPhone 阅读、AI 与本机记录

更新于 2026-11-05。本文说明本轮 iPhone 实现的操作和数据范围。自动化、模拟器画面、性能测量与待验项目以[本轮验证总页](verification/2026-11-05-reading-experience/README.md)为准。源码实现不代表线上、TestFlight 或物理 iPhone 已验收。

## 加书与继续阅读

书架默认按“最近活动”排序，取真实加入时间和真实阅读时间中较晚的一项。新加入的书可以排在较早的续读记录之前。下载云端副本的时间不会冒充加入时间。置顶优先，主动选过的书名、作者或加入顺序会保留。刷新失败保留已载入书架，相同快照不反复发布。同一账号补充邮箱资料不会重建书房。

已经完整保存在设备上的书可以先读，不等待上传、云端阅读记录、封面或 AI 前导。显式上传期间仍能打开本机原件。书正在阅读时，迁移会保留回执并显示待迁移，回书房后重试复用回执。第一次云端下载仍需取得并验证完整副本，随后先显示本机书，再延后同步记录。

打开时准备的正文窗口会用于首次呈现。后续窗口仅复用同章、同段落 ID 且原句完全一致的偏移信息，保留原文锚点。它仍是现有离线包的窗口读取，没有宣称第一次云端下载已改为按页取书，也没有整书分段存储或真机首帧耗时承诺。

## 默认 AI 阅读前导

登录后，首次打开尚无有效缓存的书，会在正文出现后异步准备 AI 阅读前导。它先提示值得留意的原文用语，再配一个可立即试做的读法和一个读前问题，并标明“AI 阅读前导 · 开篇取样草稿”、来源版本和实际取样位置。后文尚未核对，前导不能作为全书结论。未登录时仍可本机阅读。

模型每次选择1–2个原文片段和1–3个原词或短语。原词和引句逐字核对来源，原词可来自已选段落内已发送的完整原文，不限于显示的引句，不能取自未选段落。方法与问题由阅读器按所选读法提供，支持简中、繁中、英文、日文，是给读者的阅读建议，不是作者原话，也不自动补人物经历、作者背景或全书结论。想深入理解术语、背景或其他章节，可以点击追问进入原有对话。历史导览和已引用的 AI 内容保留，新读法只用于新生成的结果。

本机原件留在设备。前导只向配置的网络模型发送有界书目、最多 24 个目录标题和最多 6 段开篇原文。原文总计不超过 6,000 个 Unicode scalar，编码后的取样上下文不超过 18,000 bytes。云端书由服务先核对当前账号可读的书与版本，再取同样有界的开篇。前导不读取私人笔记，也不扫描整书来补齐内容。

缓存按账号、书、来源、原文版本和语言隔离，进行中的租约避免重复生成。前导使用赞助额度，不扣普通聊天的阅读点。有效缓存不占新的生成额度。模型未配置、赞助额度不足、失败或取消均显示状态，原书继续可读，之后可显式重试。收起卡片保存的是入口显示选择，不能据此认定已经发出的模型请求已撤销。

前导和完成的 AI 回复下方各有三个追问。点击会直接发送所点问题，不再确认。前导引用保存在单独的 `guideContext`，由服务核对账号、书、来源及版本后填入标为 AI 的前导快照。用户 `text` 仍只保存问题，AI 前导不会写成用户原话。点击追问保留输入草稿、录音和待发送选文。三个追问本身不另发模型请求，点击后的回答沿用普通对话计费与恢复。

前导的赞助额度不恢复普通聊天已经取消的产品轮数、日频、工具次数或 2,000 字限制。普通聊天继续按配置模型容量处理上下文，原始历史另行保留，详见[普通对话范围](reading-chat-scope.md)。外部 MCP 的指定书籍、数据类型和单独写入授权保持原规则。

## 在目录里找原文

“原文”搜索在设备上查当前书的章节正文、标题或 PDF 页码，结果按真实目录顺序分组，显示原文片段和位置，不调用模型。点击片段回到来源锚点。PDF 文字层无法精确定位时会提示，可改点页面标题打开原页。扫描页没有可核对文字时不会生成假的命中。

“AI 查找”需要显式点击或提交问题，只读当前书冻结的本机快照，不读其他书、私人笔记或网络。AI 查找使用独立对话存储，不覆盖普通 Chat 草稿。每次生成沿用普通对话点数。结果只有通过书籍、版本、章节、段落、原文和偏移核验后才成为跳转入口。没有有效来源时提示本次未找到，不断言整书不存在相关内容。

停止查找会撤销设备任务，并核对后台状态。后台停止或计费结果不明确时，原请求保留为“核对上次搜索”，不能靠重新点一次建立重复任务。

## 书签保存在此设备

可在阅读区下拉达到阈值后松开，也可用显式书签按钮或 VoiceOver 动作保存当前位置。滚动模式只在书页顶部的下拉越界触发。PDF 放大时关闭这项手势，按钮仍可用。当前位置标记和本书书签列表都可改色、命名或移除。重复添加同一位置保留原有名称与颜色。保存失败显示待重试，不冒充成功。

书签是与私人笔记分开的实体，按当前设备或账号书房目录保存。原文保存稳定段落与实际偏移，PDF 和插图保存对应页内位置。译文书签另存译法、目标语言、已核验完整译文的指纹、UTF-16 位置及阅读模板，保留独立原文锚点。原文版本变化、译文变化或尚未加载时标“待核对”并拒绝猜位置跳转，也不会自动生成译文。

书签可以随本机阅读记录导出。当前没有云端书签同步、网页版完整备份的新书签通道或本轮新增的记录导入界面。导出能力不代表跨实例恢复已经验收。

## 译文模板与显式随读翻译

“翻译成”只需写目标语言，例如 English 或日语。新书默认 English，原文自动识别。支持中文、英文、日文、韩文、法文、德文、西班牙文及已支持的别名。含糊、不支持或与原文相同的目标会要求修改，不猜另一个语言。已有明确目标保持原值。缺少新默认版本标记的旧书继续用原有规则，即中文原文默认译入英文，其余原文默认译入中文。旧书没有阅读状态文件或修复离线包，也保留旧语义。

原版、译文、对照三个模板使用实际缓存文字小样。未选过随读翻译时，切换模板只改变显示。缺译时保留原文并标明状态。对照中的原文／译文顺序、原文字号与深浅、段间距实时作用于小样和正文。原文、直译、意译及各自选文位置分别保留。

需要新译文时，在阅读翻译中明确选择目标语言。设备按已同步书籍的账号、原文版本和翻译语言记住这项选择。每个窗口只含实际可见页及紧邻的最多两段，止于本章，上限 12 段。已保存的完整双译跳过，窗口的结束位置固定。单段超过 4,000 个 Unicode scalar 或所需邻文超过 24 KiB 时保留原文。计费实例仍在提交前核对报价。

开始拖动、翻页或跳章时取消旧窗口。书页稳定后处理新窗口。普通译文到达或排版重算不会扩大已经开始的窗口。切到后台、原版、听书或阅读 AI 时暂停。回到同一本书的译文或对照页后，沿用已经选择的语言。明确点按「停止翻译」可清除本书的随读选择。随读开启后，缺译段落仍有状态文字，翻译控制集中在工具栏。

取消信号从设备传给服务器和模型。若旧请求已经提交，自动接续先只读核对已保存的译文。结果仍不明确时保留原请求，暂时跳过对应段落，继续翻译新页中其余符合条件的段落。读到待核对的段落时可以继续读原文，或在翻译设置中发起重试。计费回执仍按原请求核对。

## 实现与验证依据

操作与数据事实对应 [总规格](superpowers/specs/2026-11-05-reading-experience-design.md)、[书架](verification/2026-11-05-reading-experience/shelf-implementation.md)、[本地打开](verification/2026-11-05-reading-experience/opening-implementation.md)、[前导与追问](verification/2026-11-05-reading-experience/ai-implementation.md)、[书签](verification/2026-11-05-reading-experience/bookmarks-implementation.md)、[译文书签修正](verification/2026-11-05-reading-experience/bookmarks-presentation-fix.md)、[随读翻译](verification/2026-11-05-reading-experience/translation-implementation.md)和[导航／旧默认修正](verification/2026-11-05-reading-experience/translation-review-fixes.md)。历史实施记录中的阶段测试只适用于当时版本，当前统一结果见[本轮验证总页](verification/2026-11-05-reading-experience/README.md)。

托管翻译保留平台总量与并发保护。个人固定十段/小时的旧限制已移除，避免一个有效的十二段窗口无法完成。这不启用计费、不改变每段报价，也不会启动无人阅读的全书任务。服务容量不足时暂停，保留原文、已保存译文和必要的请求回执。

单段四千 Unicode scalar 与邻近上下文二十四 KiB 的限制由共用领域服务检查，未启用计费的请求也不能跳过。超限在模型调用前拒绝，既有完整译文仍可直接读取。旧个人频次限制的移除属于本轮实现取舍，同一账号可用到平台共享容量，服务端仍保留总量和并发保护。
## 2026-11-07: Quiet voice questions and listening controls

The AI affordance appears and disappears with the reader/listening navigation menus (updated by the later 2026-11-07 correction). Hold to record, release to submit and slide upward to cancel. A submitted question stays in the current book's conversation while reading continues. Completion only lights a marker; tapping opens the saved answer full screen and returning preserves the page and listening state. Reduce Motion uses a static status indicator.

Listening navigation/settings and playback collapse independently. Idle hides navigation only. The transport's down arrow folds it into a mini strip with direct pause/resume and an expand action. Voice capture temporarily hands over audio and resumes only unchanged prior playback. Original voice captures are staged within the account before auth/network work and expose recovery/export on failure.

Scope, actual tests and device/publication limits: [2026-11-07 verification](verification/2026-11-07-quiet-native-ai.md).

## 2026-11-07: Menu visibility and local navigation repair

The reader AI button now follows the menus. Reading with sleeping chrome leaves no floating AI button; receiving a reply does not wake the menus. Hold capture keeps its visible controls alive until release or cancellation.

Reading/listening switch inside the same reader window. The native source view stays mounted with explicit visibility, touch and accessibility state, preserving the source viewport on return. Listening navigation uses an inline header rather than pushing another system navigation destination. Returning to reading reveals its menus; listening playback and its explicit mini-player collapse remain independent.

Contents uses one paper-themed drawer from either mode, without a sliding system-white list surface. Closing it restores the originating mode and navigation. Choosing a listening chapter updates the listening target without overwriting the source reading position. Listening, including paused listening, does not accumulate reading time.

Current verification and remaining device limits: [navigation repair](verification/2026-11-07-reader-navigation-repair.md).

## 2026-11-27: Book Ideas

The initial offline editorial sequence is available from a compatible downloaded edition of *Finite and Infinite Games*. Book details, the shelf's book menu, and the reader's contents open the same six ideas. Page restoration and saved ideas stay on the device, scoped by account, book, and edition.

The immersive revision opens the same full-screen feed from each entry. The next idea appears below the current one. On a regular viewport, swipes settle at a neighboring idea. On a short viewport, at a larger text size, or while reading an expanded interpretation, the feed can scroll through the content continuously. [SwiftUI view-aligned scroll behavior](https://developer.apple.com/documentation/swiftui/viewalignedscrolltargetbehavior)

Each interaction changes the content of its own card. The opener switches between a final score and next week's game. Comparison, scenario, story, and reflection cards show the result of each choice in place. Interpretation opens in the card, and a source preview returns to the same feed position and selection.

The bundled material contains Leafhour's explanations, examples, and links. The source preview reads the user's authorized copy. The documented PDF can be located by file digest and physical page. Other supported copies need the exact opening definition in a unique passage and matching book metadata. Previewing a source does not open a reading session. Choosing Continue from here uses the verified reader path and lets the reader return to the preceding position.

Local verification on November 27 covered 530 Core tests with 2 skips and zero failures. The synthetic native journey on iPhone 17 Pro passed paging by swipe, choice feedback, saving and reopening a card, source preview and return, and continuing from the shelf into the source passage. The exact-file resolver is covered by Core tests. The native journey used a synthetic text copy.

The immersive revision passed a fresh iPhone 17 Pro Simulator run. It reached the second and third ideas by consecutive swipes, switched the opener and scenario in place, restored the choice and the open interpretation after source preview, hid the root tabs when entering from the shelf, and continued into the verified source text.

### Live card play

A choice in any of the six cards asks the Agent to play out one move. It improvises a consequence, then offers two further moves or a conclusion. The card shows the chosen move while it waits and renders the response in place. A session lasts up to three moves, and the reader can start over or continue through the feed. An editorial example remains available for the first move when the Agent cannot answer. Source, interpretation, bookmarking and scrolling work locally.

The hosted route uses the existing Reading AI grant and DeepSeek runtime. Each request carries the pack, card, language, move index and, after the first move, an account-bound signed continuation with a 30-minute lifetime. The model receives only the editorial scenario, the opening's reading lens and the choices and scenes from this game. It writes a fictional scene and short actions within a schema that iOS renders natively. The scenes live in the current feed session. The separate API and Agent deployment currently serves the editorial fallback for these cards.

## 书架、封底与思想活页

书架采用底边对齐的封面，保留图片比例。书脊附近的压痕、书口和接触阴影聚在书本边缘。没有封面时，用书名与作者排出布面书封。续读信息和书架共用纸面。装帧参考 [Design Books](https://designbooks.directory/books) 的开本与光影处理，使用 Leafhour 的书封和字体。图像无法证明真实装订类型，书口深浅仅作视觉提示。

长按一本书，选择「我的封底」。已读完的书也可以点「翻看封底」，单本完读分享默认先看封底。原有书籍卡片、文件与赠书入口在「其他分享方式」内。封底可以留白、写下感想，或主动选择一条保存过的笔记作为可编辑的文字。阅读位置来自当前版本可核对的阅读段落、书签和笔记，最多选择三个，同段合并。PDF 显示页码。只有已有的完读日期可以印出。封底不生成或代写读者感想。

保存的封底按本机书房、书和版本隔离，保存在书房的 `back-covers` 目录，独立于原件、同步队列和书籍导出。清空文字和位置后保存即可移除。换设备不会自动带上封底。分享只提交用户看过的图片，书名、作者和选中的章节名会出现在图中。不会附带文件、笔记列表、书签名称、AI 对话或私有链接。

「书中思想」现有六张活页都解读同一处经核对的卡斯开篇。每张标注共同出处，展开「试一试」才显示情境选择。只有主动选择一步才会按已有规则请求 AI 续写。收藏和上次阅读的卡片按原有范围保留。展开状态、选择与已完成的即兴场景只在本次阅读往返时保留。

点「原文」直接打开书里的对应位置。点「听这段」打开同一处的原文听书，按播放键才发声。正文位置以章、段和 Unicode 标量偏移为准，进入听书时转换为原文 UTF-16 偏移。仅有扫描页、无已核验文字时只定位到原页。唤醒阅读工具后可回到活页，也可以返回跳转前的阅读位置。手动翻页或改变阅读位置后，普通听书继续遵守原有的跟随规则。
