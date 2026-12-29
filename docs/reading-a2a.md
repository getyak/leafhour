# 在 AgentRoom 回顾 Leafhour 笔记

本机网关使用 A2A 1.0 HTTP+JSON。笔记和按章取出的原文片段都附出处，可以从 AgentRoom 打开 Leafhour 阅读页。

| 阅读路线 | 可以这样问 |
| --- | --- |
| 目录 | 我可以查哪些书和章节？ |
| 笔记 | 找《茶之书》第一章的笔记，关键词：茶道 |
| 回顾 | 回顾《爱丽丝梦游仙境》第一章和《茶之书》第一章 |
| 原文 | 对照《爱丽丝梦游仙境》第一章和第二章的原文，关键词：Alice |

自然语言支持《书名》、中英文书名、配置别名、章号和章节标题。可以说「第一章、第二章」或「第一至三章」。当轮没有指定书时，Agent 会请你补充书名。要遍历连接中的书，可明确提到「所有授权书籍」。关键词放在句末，避免和书章选择混在一起。回顾把已有笔记与问题按书章组织，不调用生成模型。

## 连接自己的书房

需要 Node.js 22.13 及以上，以及包含当前笔记读取投影的 Leafhour 服务。每个连接只配置同一个账号的书籍。登录书房后，用现有授权接口为每本书签发 `content` 令牌。需要查找笔记或回顾自己的记录时，为该书同时授予 `notes`。

- `POST /api/library/grants` 使用同源书房会话，请求 JSON 为 `{"bookId":"gutenberg-alice","scopes":["content","notes"]}`。保存回执的授权 `id`，以及只在创建时返回的 `token`。该授权有效期为七天。
- `GET /api/agent/manifest?bookId=gutenberg-alice` 使用该书令牌的 Bearer 鉴权，返回章节 ID。按需沿 `nextCursor` 翻页。`GET /api/library/grants` 可以从同一书房会话核对授权，`POST /api/library/grants/<id>/revoke` 携带 `{}` 立即撤回。
- 另外生成一个随机的网关凭据，如 `node -p 'require("node:crypto").randomBytes(32).toString("base64url")'`。这个凭据只给 AgentRoom，Leafhour 的单书令牌留在网关配置中。

先用 `umask 077` 创建一个本机配置文件，再填入真实值。已有文件用 `chmod 600` 收紧权限。下面的令牌字段是占位值。

```json
{
  "leafhourOrigin": "https://leafhour.com",
  "port": 18755,
  "credential": "REPLACE_WITH_RANDOM_BASE64URL_CREDENTIAL",
  "books": [
    {
      "bookId": "gutenberg-alice",
      "token": "REPLACE_WITH_LEAFHOUR_BOOK_GRANT",
      "aliases": ["爱丽丝"],
      "chapterIds": ["ch01"]
    }
  ]
}
```

`chapterIds` 省略时允许该书的所有章节。配置每书独立范围，最多八本书，重启网关后生效。本机 Leafhour 可将 `leafhourOrigin` 设为其 `http://127.0.0.1:端口` 地址。网关拒绝转发到其他来源，启动时输出本机地址。

```bash
node server/a2a-reading-server.mjs /absolute/path/to/reading-grants.json
```

在 AgentRoom 的连接设置中选择 **A2A Agent**，粘贴网关地址，展开凭据并填写 `credential`。添加「Leafhour · 阅读笔记」后打开直接对话。先问可查书章，再指定要回顾的范围。离开本机时，当前连接不可用。更换书籍授权后更新文件并重启，撤回 Leafhour 授权后，旧结果也无法从网关重新获取。AgentRoom 已收到的聊天记录仍由 AgentRoom 管理。

## 其他 A2A 客户端

发现地址为 `/.well-known/agent-card.json`。连接地址是 `/a2a`，支持 `POST /message:send`、`GET /tasks/{id}` 和 `GET /tasks`。采用 A2A 1.0，读取同步完成。结果通过 Artifact 返回 Markdown 和结构化资料，近期任务在内存中保留最多五分钟，每次读回核对源授权和快照。完成的任务没有可取消的后续工作。

除了文字消息，还可在 `parts` 中提交一个 `data` 对象。下面的结构指定要回顾的两本书和各自的章节。

```json
{
  "tour": "recap",
  "books": [
    {"bookId": "gutenberg-alice", "chapterIds": ["ch01"]},
    {"bookId": "gutenberg-book-of-tea", "chapterIds": ["ch01"]}
  ],
  "limit": 6
}
```

`tour` 支持 `catalog`、`notes`、`recap`、`evidence` 和 `chapter`。`notes` 和 `recap` 可带 `query` 关键词，`kind` 可设为 `comment` 或 `question`。结构化查询使用书籍和章节 ID。授权记录和网关配置都可移除，连接只在本机使用 Bearer。浏览器 OAuth 接入及外部部署需另行配置。

## 保存复读清单

有账号会话的网关可额外提供 `study-plan`。在原配置中加入下面的字段。将同一个 Leafhour 账号的会话值注入所指的环境变量，配置文件只写变量名。书房需开启阅读 AI 与阅读记录；会话过期后更新环境变量并重启入口。只启用复读清单时可省略 `books`。

```json
{
  "study": {
    "ownerId": "LEAFHOUR_ACCOUNT_ID",
    "sessionEnv": "LEAFHOUR_STUDY_SESSION",
    "timeZone": "Asia/Singapore"
  }
}
```

`timeZone` 用于计算最近阅读和周末的日期，省略时使用网关所在的时区。客户端可以发文字请求，也可提交 `{"tour":"study-plan","request":"对照我最近读过的两本书，做一份周末复读清单并保存。"}`。Agent 查询该账号的阅读与提问记录，获取带段落、版本的原文，再将计划保存到「我的书房 → 阅读计划」。网关从账号读回计划后才返回完成状态。Artifact 包含项目、预估时间、计划 ID 和打开链接。重发同一条 A2A 消息会读回已保存的清单。

[复读清单端到端验收](verification/2026-12-04-reading-plan-eval.md)

## 按章获取原文证据

`evidence` 要求明确指定一本书和一至六章。可以提供原文关键词，也可以省略关键词查看各章开头。每章默认提供最多两段。

```json
{
  "tour": "evidence",
  "books": [{"bookId": "gutenberg-alice", "chapterIds": ["ch01", "ch02"]}],
  "query": "Alice",
  "limit": 2
}
```

网关检查配置中的章节范围，再通过该书的 `content` 授权读取。Artifact 的 JSON 和 Markdown 都按章组织。每章给出命中原文或缺口，引用附版本及段落。任务回读会用同一组章节、关键词和快照重新验证；撤权或版本变化后的旧任务须重新发起。该路线可直接拿给外部 Agent 作答，原文证据的导出过程无需配置模型。

[Agent 接入架构](reading-agent-interop.md)

## 分页读取一章

结构化 `chapter` 任务选择一本书的一个章节。返回的 `passages` 带原文、已有译文和各层的文字范围。下一次提交使用新的 A2A 消息 ID，保持相同书章，并把响应的 `nextCursor` 原样放在 `cursor` 字段中。游标属于指定章节和版本。

```json
{
  "tour": "chapter",
  "books": [{"bookId": "gutenberg-alice", "chapterIds": ["ch01"]}],
  "limit": 2
}
```

## 按书回顾自己的思考

向网关发送结构化任务 `{"tour":"reflections","books":[{"bookId":"gutenberg-alice"}],"query":"时间"}`。每本书需单独授权 `content` 和 `reflection:read`，仅限章节的连接不能读取全书思考。可以一次选多本书，结果先列自己书架上的书。每条文字标明读者、Agent 或保存的上下文。要继续读某本书，下一条消息只选这本书，保留原查询，把它的 `nextCursor` 原样放进 `cursor`。A2A 只读，写入见 [MCP 工具](mcp-reading.md#reflection-tools)。
