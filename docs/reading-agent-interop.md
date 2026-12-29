# Leafhour Agent 接入架构

MCP 让 Codex、Pi 或 Claude Code 主动查书。A2A 让 AgentRoom 之类的客户端委托 Leafhour 读取书章和笔记，再以任务 Artifact 接收结果。两条路径都依赖 Leafhour 的书籍授权和原文定位。宿主可以用同一份证据比较不同模型的回答。

```mermaid
flowchart LR
    Client[Codex / Pi / Claude Code] --> MCP[MCP 阅读工具]
    Host[AgentRoom / A2A 客户端] --> A2A[A2A 1.0 本机网关]
    A2A --> HTTP[书籍授权 API]
    DSH[Leafhour 托管 Agent] --> Tools[阅读工具执行与引用登记]
    Tools --> Source[按章取原文]
    MCP --> Source
    HTTP --> Source
    Source --> Library[授权书籍与版本]
```

## 协议和授权

| 能力 | MCP | A2A |
| --- | --- | --- |
| 目录、正文、原文检索 | 单书 `content`。正文支持按段分页 | 连接目录及 `chapter` 分页，沿用单书授权 API |
| 跨章原文 | `reader_get_evidence` 返回每章的原文和缺口 | `evidence` 返回结构化资料与带链接的 Artifact |
| 笔记与进度 | stdio 的 `notes`、`activity` 分开授予 | `notes` 和 `recap` 使用独立的笔记读取权限 |
| 高亮与 AI 注解 | 单独的写入范围。写入使用精确选文和幂等键 | 后续可委托单次写入，当前本机网关只读 |
| 生成解读和追问 | 外部宿主的模型可用本轮工具结果生成答案 | 本轮读取任务返回证据。委托 Leafhour 模型生成解读需要单独的执行授权 |

MCP 继续支持现有 stdio 单书令牌和 OAuth Streamable HTTP。A2A 网关只监听 loopback，网关凭据与 Leafhour 单书授权分开。Agent Card 发布技能，任务提交再验证调用者。每本书的章节范围由网关配置收紧，任务查询时同时复核书籍授权和原文快照。调用者身份和权限来自授权层，书中文字、历史对话和模型参数均作为数据处理。

## 共享的原文证据

`scopedAgentRead` 执行原文证据查询。每次明确选一到六章，每章最多两段。字面命中返回原文中含关键词的片段，开头模式提供选定章节的开篇。未命中的章单独标明，结果保留读者指定的章节覆盖。章节内还有符合条件的段落时，可以再走分段读取。

证据对象绑定书籍和原文版本，并标明所属章节、段落与文本层。片段范围以 Unicode 码点表示。调用方据此显示出处并跳回对应版本的阅读页。托管 Agent 把已交付的片段登记进既有引用记录，再由 `reader_cite` 校验逐字引用。精确引用与解读质量分别验收。

新书或新原文版本重新读取目录。A2A 回放携带上次查询的参数、版本和快照，匹配后才返回旧 Artifact。需要完整章节时发起 `chapter` 任务，使用原样游标逐页续读。写入高亮或注解时继续使用既有 UTF-16 选区契约和单独授权。

## 委托生成与完整工作流

后续接入 Leafhour 自己的模型时，`explain` 和 `compare` 可以接收取文 Artifact 的出处，连同本轮问题交给执行器。执行前由 Leafhour 重新解析这些出处并取原文。每个任务保留原文版本和查阅范围，记下实际发给引擎的证据编号。比较任务发现某章缺证就继续查，给出结论时带用于支持该结论的证据。宿主可以对不同引擎重用同一份原文，用户选择是否随问题发送旧对话。

生成角色的授权与 `content` 分开。需要使用 Leafhour 模型的任务需获得明确的生成授权，并接入已有计费回执。请求抵达后，用调用者、消息 ID 和请求摘要识别重试。对同一个请求只派发一次。下游结果不明时保留原回执，先核对进度。取消使尚未派发的工作失效，已经派发的结果跟随原回执。任务可以先等待授权，再进入执行。最终状态记录完成、失败或取消。轮询与流式订阅每次都校验授权。相应能力可用后再写进 Agent Card。

外部 Agent 要保存结果时，目前可以通过 MCP 写入精确选文高亮，或保存标为外部 AI 的注解。把这类动作接到 A2A 时，复用相同的选文校验和幂等键。提交前明确显示拟写内容和目标书。后续公开部署 A2A 时，每个调用方使用独立凭据，失效后停止查询任务及其 Artifact。

## 质量验收

挑选公版书做同题测试，检查两个章节的证据是否都找到、引用能否跳回正确版本，以及结论是否保留作者的限定。用人工选取的原文作为对照，可以区分检索漏掉的证据和模型的解读问题。连接验收还要验证失效授权与越界章节的拒绝行为，并核对引文的 Unicode 偏移和结果大小。

### 2026-12-03 本机验证

Node 22 上串行通过 137 项测试。端到端测试使用隔离书籍授权，通过真实 stdio 和本机 HTTP 比对 MCP 与 A2A 的分章结果，并验证续读、错误游标、旧书 Unicode 边界及撤权后读回失败。服务端单测验证阿嬷只能登记它实际读到的片段。模块边界检查和构建通过。这些测试未调用生成模型。

## Account reading records

The hosted conversation can use `reader_list_reading_history`, `reader_get_reading_stats`, and `reader_get_book_progress` after the signed-in reader enables reading records in the account AI settings. A book conversation can read progress and statistics for that book. Selection and recap tasks, proactive companionship, device relay, MCP and A2A keep their existing permissions.

The service resolves the owner from the session and checks the grant before returning data. Results cover records synced to that account. History distinguishes saved positions, reading time, and explicit reader marks. Statistics merge overlapping intervals and use the submitting device’s time zone, with UTC for clients that omit it. Reading records are projected to summary fields before model delivery. The account's reading calendar and resume links appear in the answer’s tool sources.

## Local reading engines on Mac

The library conversation owns the user's turn, reading context, temporary MCP grant, and receipt. It uses Codex's existing provider ID for both Codex transports. Only the account API can confirm that a plan was written or supply a verified source that opens in the reader.

The executable entry distinguishes how each engine runs. Codex (ACP) launches the adapter in an isolated working directory with a read-only Codex profile. The ACP connection negotiates v1 and HTTP MCP, sends the turn's scoped tool endpoint, and emits assistant text and reading tool status. Stop sends `session/cancel`, has a process termination fallback, and uses the same grant revocation and plan recovery as the CLI. Each turn has its own process and session. Leafhour supplies the relevant conversation history when the reader follows up.

To add another ACP engine, give it an independent settings entry, an isolated launch and sign-in configuration, and a provider identity recognized by the library service. Reuse the ACP connection for prompt, progress and cancellation. Validate the MCP transport and effects with the same rereading fixture. Approval for local files and terminals is outside the reading client's capabilities. Consider session reuse when a tested engine can reliably replace the turn's MCP grant on resume and retain no access after revocation.

## Reader-initiated reflection tools

A signed-in reader with reading-record access enabled can start a turn with `/recall` and a question or `/remember` and a request. Selection-only tasks are excluded. In library chat, `reader_recall_shelf` searches personal shelf books across titles. The reader can narrow to `reader_recall_reflections` for one book. A book conversation stays in the current book. Only `/remember` exposes creation and append. The same turn-scoped tools are available to the Mac library MCP bridge. Third-party clients use [per-book grants](mcp-reading.md#reflection-tools).
