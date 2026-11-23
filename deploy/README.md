# 独立托管兼容配置

Leafhour 正式站由新加坡 VPS 提供 Web、API、PostgreSQL、Auth 和对象存储。生产部署和恢复命令见 [Linux VPS 部署](../infra/linux/README.md) 与 [VPS 数据服务](../infra/supabase/README.md)。本页其余 Vercel 说明供独立实例参考。

本机新增听读服务；当前托管配置不运行进程内语音队列，也不把音频写入函数临时目录。听读能力接口明确返回暂不可用，书籍和原有功能继续运行。启用前需要私人音频对象存储、数据库任务状态及持久 worker，另外验收取消与授权撤回。本轮不部署此功能。

环境变量统一在 [`.env.example`](../.env.example) 的“托管部署”一节；旧的 `.env.hosted.example` 已合并并移除。在 Vercel 的 Environment Variables 逐项填写四个必填值，需要 AI 文字功能时再填 `DEEPSEEK_API_KEY`。模板中的托管项默认注释，不会被本机直接加载。函数只读取平台环境变量，不读取本机 `.env`；初始化只打印配置状态，不验证或输出密钥。高级选项与旧配置兼容见 [配置说明](../docs/configuration.md)。

官网 `/`、书房 `/library` 和阅读页 `/read?book=ID` 使用同一套网页与领域服务。默认 64 册／版本（中文原典、英文原著或旧英译）可匿名阅读；原有三本保留中文开篇试读，许可与出处见 `catalog/manifest.json`。私人样书不会迁移到公开入口；旧单书 `/api/book`、`/api/records` 等接口返回 404。

应用先执行 `supabase/migrations/202610130001_hosted_library.sql`。它新增 `reader_documents` 与只供服务端调用的比较写入函数，并创建 20 MB 限制的私人 `reader-originals` 存储桶；不修改现有 `reader_books` 和 `reader_states`。RLS 开启，匿名和普通认证角色无数据表权限。

服务端配置 `SUPABASE_URL`、`SUPABASE_SECRET_KEY`、`SUPABASE_PUBLISHABLE_KEY`、`READER_PUBLIC_ORIGIN`。密钥只留在 Vercel 的受保护环境变量，不能提交。可选 `DEEPSEEK_API_KEY` 提供显式的当前段落及邻段双译草稿，以及官方 DeepSeek Harness 阅读对话。对话临时运行文件使用函数临时目录，问题和回答按账号保存在共享领域存储。每次生成最多 45 秒、费用预留最多 0.10 元；每个账号每小时最多 10 次提问，同书只允许一个运行中的请求；全服务最多同时 2 项、每小时 100 项、每天 500 项。关闭窗口保留任务，停止操作通过共享状态通知运行实例。费用预留不是供应商结算金额，费用参照过期时拒绝生成。构建时按部署平台提取官方 SDK、最小 profile 与实际插件依赖，生成不公开的 `.reader-runtime/`，并在无真实密钥、零模型请求的条件下启动一次真实子进程。不得把本机生成的原生绑定直接复制到其他平台。

Linux x64 托管运行包同时携带固定的官方 Node 22.23.3 二进制和完整许可证。当前官方原生绑定无法识别 AWS Node 22/24 发行构建的内部 getter；相同依赖在官方 Node 发行版中通过。构建器逐项校验二进制与许可证的 SHA256，只复制运行文件；SDK 用 `dshBin` 入口在原子进程中 `execve` 到随包运行器，保留原 PID、标准输入输出、EOF 与停止语义，不创建中转进程，也不调整沙箱或模型工具权限。Linux 运行包约 128.2 MiB，生成后必须低于 200 MiB；CI 额外在固定 AWS Lambda 24 镜像中断网启动并关闭真实 SDK，确认进程回收与零模型请求。平台 Node、原生绑定或随包版本变更时必须重新验收，不能只依据开发机或 Ubuntu 上的通过结果。

托管版默认用邮箱与密码登录，密码直接交给 Supabase Auth 验证，不写入应用数据。验证码登录继续可用；新建书房使用邮箱验证码确认身份后设置密码，找回密码使用 Supabase recovery 验证码后设置密码。新密码至少八个字符，已有密码登录兼容旧长度。密码尝试按邮箱与全站共享限流，供应商故障保留可重试提示。仅配置 SMTP 的本机实例保留原有验证码与本机书房入口。

生产验证码为六位、十分钟有效，同一邮箱至少六十秒后重发。服务端保留六到八位输入兼容。发信未配置时保留匿名试读和已配置的密码登录，禁用发信入口。默认 Supabase 邮件只供项目团队成员使用，不能视为生产注册服务。

Resend 先验证自己的发件域名。按控制台返回的真实类型和内容添加发信用途的 DNS 记录；用于域名验证的 CNAME 保持 DNS only。保留现有邮箱接收记录，不要把根域的接收 MX 改成 Resend。使用仅限该域名的发信密钥，在 Supabase Auth 的 Custom SMTP 设置 `smtp.resend.com`、端口 `465`、用户名 `resend`、密码为该密钥，发件名称和地址使用自己的产品配置。将 `deploy/auth-email.html` 同时用于确认注册与 Magic Link 模板，两个模板都要保留实际 `{{ .Token }}`。在 Supabase 设置 `mailer_otp_length=6`、`mailer_otp_exp=600`、`smtp_max_frequency=60`，邮件发送额度与本站每小时三十次总额度匹配。真实收信、验证和退出通过后，再设 `READER_EMAIL_ENABLED=true`。

将 `deploy/auth-recovery-email.html` 用于 Reset Password 邮件模板，标题可设为“Leafhour · Reset your password / 重设密码验证码”。模板必须包含 `{{ .Token }}`，默认重设链接无法填入本站的验证码表单。设置密码需要当前会话与本次验证返回的独立凭据同时匹配，十分钟内有效；普通登录会话不能调用改密入口。凭据在首次派发改密前消费，响应不确定时需重新验证，避免重复修改。

Google 与 Apple 从 Supabase 公共能力配置读取实际启用状态，未配置的入口显示“准备中”。Google 使用网站 OAuth 客户端，授权来源为本站正式 HTTPS 来源，授权回调为 `https://YOUR_DATA_ORIGIN/auth/v1/callback`，只申请登录所需的身份资料。Supabase 的 Site URL 设为本站正式来源，额外跳转白名单加入精确的 `https://YOUR_READER/api/auth/callback`；浏览器不保存供应商令牌。本站用一次性事务、浏览器 Cookie 和 PKCE 交换授权码，成功后继续使用随机会话 Cookie。

Apple 使用网站 Services ID，与启用 Sign in with Apple 的主 App ID 关联，登记 Supabase 域名及上述供应商回调。网站登录需要专用签名密钥、Team ID 与六个月内有效的客户端密钥；iOS 分发密钥不能直接当作网站凭据。记录到期时间并在到期前更新 Supabase 配置，再做一次真实授权返回。使用隐藏邮箱时保留 Apple 给出的身份，不能按猜测的真实邮箱合并书房；如要向隐藏邮箱发信，先登记合法发信来源。

Web 会话在连续 30 天未使用后到期，iOS 会话在连续 90 天未使用后到期。前台打开或实际交互通过同源、账号绑定的活动接口延长服务端闲置期限；客户端最多每五分钟提交一次，没有周期保活。普通身份检查、后台同步和供应商令牌刷新不延长闲置期限。浏览器凭据只在登录时写入，物理保留上限为 365 天；活动响应不改写认证 Cookie，避免旧响应覆盖新账号。即使 Cookie 尚在，服务端闲置到期后仍须重新登录。持续使用 Web 满 365 天也须重新登录；此上限不控制 iOS 钥匙串。尚有效的旧服务端会话可在活动时升级，但旧 Web Cookie 仍按原期限到期，重新登录一次后才获得较长的浏览器保存期限。已过期或撤销的会话必须重新登录。客户端类型只选择保留期限，不增加权限。令牌只留在服务端，多个实例共同持有刷新租约。退出先撤销本站会话，再通知供应商。网络或供应商短暂不可用显示可重试的错误，避免把服务故障当成错误验证码。登录返回只允许书房、上传入口及经过验证的阅读地址，不接受任意外站跳转。回调被取消或过期时可重新选择登录方式。

验收分别记录“配置已保存”“邮件已发出”“邮箱实际收到”“登录已完成”。Google、Apple 必须各自经过官方授权页并返回本站，不能用测试响应或按钮可点击代替真实验证。维护凭据和验收记录时遵守实例拥有者指定的存储位置，勿进入发布镜像。

PDF统一入口支持256 MiB/1200页，自动区分文字层和扫描页；同一账号同源直接复用。TXT/Markdown仍为20 MiB。PDF原件以2 MiB分块传输，服务端校验SHA256，处理批次最多30页/20 MiB，扫描页在一次明确确认后交官方识别。完整书籍合计32 MiB，阅读通过1 MiB校验分段传输，私人记录仍有独立容量限制。详见[配置说明](../docs/configuration.md#pdf-扫描识别)。

笔记、位置、译文与授权使用数据库版本比较写入，跨 Vercel 实例不会靠进程内队列猜顺序。按段翻译全服务最多同时两项；每个账户每小时最多 10 项、每天 50 项，全服务每小时 100 项、每天 500 项。失败请求也占用额度，以限制重复计费。限制不是订阅或购买。

网页与 MCP 共用授权，云端接入配置从开源 `v0.3.0` 包启动 stdio 客户端，显式连接 HTTPS 书房。令牌按指定书与正文、笔记、阅读活动、写评论范围生效，七天过期，可撤回。

Vercel 的 JSON 请求和响应仍受平台限制（当前 4.5 MB）；网页整库导出使用带SHA256校验的逐书分段传输，每份响应最多1MiB原始字节，浏览器合成普通JSON。旧整库导出接口供现有本机客户端兼容，仍受托管响应上限约束。单份备份最多100本；云端恢复仍受单书、单次请求与文档上限约束，特别大的单本备份应在本机恢复。PDF分块请求及TXT/Markdown直接存储上传均避开大函数请求体。

发布前运行 `npm run verify:deploy`，执行测试、构建与发布边界检查；`release-files.json` 和 `.vercelignore` 共同限定发布内容，排除私人资料、记录与凭据。源代码与开发文档统一在公开仓库维护，Vercel 直接连接该仓库的 `main`；不再同步源码或部署镜像。发布流程与回退方式见 [自动检查与发布](../docs/ci-cd.md)。正式域名更新后，自动检查源提交与匿名访问；账户隔离、原件校验、并发记录和授权撤回仍需另外验收。

## Leafhour production domain

Web and iOS use `https://leafhour.com`. Production sets `READER_PUBLIC_ORIGIN=https://leafhour.com`, and the VPS Auth service allowlists `https://leafhour.com/api/auth/callback`. The provider callback is `https://data.leafhour.com/auth/v1/callback`. Review Google web origins, Apple web domains and Private Email Relay sender configuration in their respective provider consoles. Separate installations use their own origins and provider configuration.

Before selecting `Leafhour <hello@leafhour.com>` as SMTP sender, verify its Resend domain with the provider's exact DKIM and SPF records, retain the existing SMTP credential, and apply both source templates. Confirmation and magic-link subjects: `Leafhour · Your verification code / 邮箱验证码`; recovery: `Leafhour · Reset your password / 重设密码`. Keep six-digit, ten-minute codes and the existing rate limits. A successful send response does not prove inbox delivery.

Check the sending credential's domain permission as well as DNS authentication. A key restricted to the former domain cannot send from Leafhour even after the new domain is verified. The existing product-specific sending key can be updated in place to the new domain while retaining its secret and sending-only permission; avoid granting all-domain access for this migration. Register the exact sender with Apple's Private Email Relay and verify the incoming `hello` and `support` aliases with actual routing events before publishing them.

Google's consent-screen branding has its own verification lifecycle. Verify ownership of the homepage domain in Search Console, retain the DNS proof, and follow the provider's propagation/review instructions. Saving a name, logo, or authorized JavaScript origin does not establish that the new consent-screen brand is visible. See [the launch acceptance record](../docs/verification/2026-10-16-leafhour-launch.md) for actual results and remaining gates.

Changing the origin requires a fresh sign-in; the account ID and stored library remain stable. Local browser drafts belong to each origin. Preserve access to the former host for recovering or exporting unsynced drafts. Do not configure a blanket redirect that forwards posted passwords or authorization codes. See `docs/superpowers/specs/2026-10-16-leafhour-brand-launch-design.md` for the design and launch gates.

For the Leafhour transition, set `READER_ADDITIONAL_WEB_ORIGINS=https://reader.cubxxw.com` in the production environment. This is an explicit HTTPS-origin allowlist for legacy password/email login and draft recovery; it never changes the canonical OAuth callback. Extra origins with paths, wildcards, credentials, query/fragment, or plain HTTP are rejected. Third-party buttons are hidden on noncanonical hosts, and OAuth starts there are rejected before provider state is created. Neither the request Host nor forwarded-origin headers grant authorization.

## PDF 后台处理

本机进程使用持久队列和定时续作；退出服务后，下次进入书房会恢复未完成任务。托管运行使用 Vercel `waitUntil`、带认证的内部续作及每分钟一次的空闲感知恢复检查。

在已有Supabase项目执行[ingestion-worker.sql](ingestion-worker.sql)，首次处理任务时服务器自动用现有配置写入专用Vault项；也可在有现有服务器配置的环境提前运行：

```sh
node tools/configure-ingestion-worker.mjs --env-directory /path/to/private/config
```

脚本从现有 `SUPABASE_SECRET_KEY` 派生专用唤醒凭据，通过仅服务角色可调用的设置函数存入Vault。无需新增用户配置变量。`READER_PUBLIC_ORIGIN`须为正式HTTPS站点，轮换服务器密钥或站点后重新运行。不要打印Vault解密值或将凭据放入SQL/日志。

`leafhour-ingestion-recovery`仅在私人队列有到期工作且没有有效租约时发送内部请求；队列为空时不会请求应用。不确定的付费提交、未授权识别和失败任务均不自动重发。迁移存在与Cron启用不代表真实运行通过；部署后应以关闭网页仍完成一个有界新任务作验收。
