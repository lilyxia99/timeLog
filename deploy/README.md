# TimeLog Next · 自托管试运行版

这是单用户测试发布包。app/RELEASE 标识版本，app/server、app/web 和 app/contracts/v1 随包提供。运行环境是 Node 24、SQLite、外部 Docker 网络 homelab。默认不连接外部服务。可选用服务器后台队列将待办、计划或已结束时间块单向写入已有 Notion 数据源。iOS 正式库和 APNs 未接入。

## 访问范围

本版 Compose 显式设置 TIMELOG_ACCESS=private-network。网页和 /mini 直接打开，应用不再要求密钥。仅供已有 Tailscale 私网 HTTPS 站点使用。能访问站点或在 homelab 网络中直接访问服务的客户端均可读写数据。先确认 Tailscale 访问范围和同网络服务可信，禁止配置公网、Funnel 或宿主机端口映射。Host 与来源校验不能替代网络访问控制。

## 首次安装边界

只在明确授权的 Ubuntu 服务器上执行。项目名、服务名均为 timelog-next。新根目录固定为 /srv/homelab/timelog-next，解压后直接包含 app 和 deploy。先核对 /srv/homelab 的真实路径、网络、可用磁盘、端口策略、Docker 用户映射、Compose 项目和 DNS 别名冲突。若目标已存在或是软链接，停止首次安装，改走版本升级流程。不得改动中央 Compose、Legacy 目录或现有门户。

先在独立暂存区对照发布人另发的 SHA-256，检查归档仅含 app/ 和 deploy/，无符号链接、上级路径或绝对路径。获准后新建项目根目录，限制权限。用 tar --no-same-owner 解包。不要从整个 Mac 仓库构建。以下命令假定管理员从新建的干净项目目录操作，Docker 使用普通 rootful 的 UID 映射，容器用户为 1000:1000。其他映射需先换算，不要扩大读写权限。

```sh
cd /srv/homelab/timelog-next
umask 077
install -d -m 0700 -o 1000 -g 1000 data backups
cd deploy
cp -n .env.example .env
# 只替换 .env 中 APP_ORIGIN 的占位值，填实际 HTTPS 来源，不带末尾斜线或路径。
# 保留发布包生成的 RELEASE_ID，无需创建密钥文件。
docker compose config --quiet
docker compose build timelog-next
docker compose up -d --no-deps --no-build --pull never --wait timelog-next
docker compose exec -T timelog-next node server/smoke.mjs
```

以上命令应逐步检查，任一步失败立即停止。不要用 docker compose config 打印配置，也不要读取已有其他服务的凭据。服务仅在容器内监听 4317，没有宿主机端口。自动健康检查读取 GET /timelog-next/health，只返回 ok。容器内 smoke.mjs 检查公开页面、免登录 API 和 WebSocket、拒绝跨来源 WebSocket 及同源重连，不写记录。构建时会运行合成数据测试。SQLite 主文件为 data/timelog.sqlite，启动时启用 WAL。空库和早期未标版本的 TimeLog SQLite 库在事务内初始化为 user_version=1，遇到更高版本则拒绝启动。单实例运行，禁止挂载任何旧应用的目录。

## 备份、校验与恢复演练

从 deploy 目录运行。maintenance 只读挂载 data，没有网络或登录密钥，备份目录可写。主服务无权访问 backups。备份使用 SQLite 在线备份接口，保留运行中计时及操作日志。metadata.json 仅含时间、发布版本、数据库结构版本、计数和 SHA-256。没有用户上传文件。

```sh
docker compose run --rm --no-deps --pull never maintenance create
# 将 NAME 换成 create 返回的 timelog- 开头的目录名，不带路径
docker compose run --rm --no-deps --pull never maintenance verify NAME
docker compose run --rm --no-deps --pull never maintenance restore NAME
```

verify 检查摘要、完整性、版本、游标、记录总数和运行中计时数量。restore 仅在 backups 下创建全新的 restored-UUID 目录，输出恢复结果，永远不覆盖活动目录。恢复副本更换 store ID，旧设备需重新补拉，未提交的旧操作进入冲突处理。演练完成后核对两份摘要中的 schema、version、count、running。备份与恢复副本包含用户数据，应保持权限受限，不发给开发者。

建议每天备份、升级前另存一份、每月做一次恢复演练。经确认异机副本有效并获准清理后，运行 `docker compose run --rm --no-deps --pull never maintenance prune 14` 保留最近 14 份受管快照。该命令会删除更早的已校验快照，不清理演练副本。定时任务、保留清理和异机备份均未自动启用。

## 反向代理与门户（另行授权）

保持 APP_ORIGIN 和外部 HTTPS 站点完全一致。Caddyfile.snippet 仅为候选片段，只进入现有 MagicDNS HTTPS 站点。先检查现有路由匹配顺序，尤其是旧版通配规则。使用保留前缀的 [Caddy handle](https://caddyserver.com/docs/caddyfile/directives/handle)，保留原始 Host，转发 WebSocket Upgrade。不要将新路由加到 HTTP、LAN、IP 入口或公网。验证配置、备份旧文件，再单独批准加载。

| 用途 | 路径 |
| --- | --- |
| 网页、快捷面板 | /timelog-next/ 和 /timelog-next/mini |
| 状态、命令 | /timelog-next/api/v1/state、commands |
| WebSocket | /timelog-next/api/v1/events |
| PWA | /timelog-next/manifest.webmanifest 和 /timelog-next/sw.js |

用全新浏览器会话确认打开即可用、两个浏览器互相切换计时、断线补拉、手机触摸和 PWA 可用。确认旧版 /timelog/ 仍可访问。之后另加 Homarr HTTPS 应用入口，不覆盖原卡片。Homarr 健康检查异常另案处理，不在本次修复。

浏览器缓存按路径命名，同站点下的应用须可信。仅在可信设备打开页面，浏览器会保存本地副本以便离线使用。

## 升级及回滚

保留上个发布包、镜像标签和备份目录。升级前做一次 create、verify 和 restore 演练。保存上版非秘密部署文件，停写后只更新 app 与 deploy 的发布文件，保留 secrets 与 .env 的站点设置。更新 RELEASE_ID 后构建并启动，重复内部验证。升级旧密钥版时同步更新 compose.yaml，移除旧容器的 TIMELOG_TOKEN 和 TIMELOG_TOKEN_FILE 配置，不要删旧密钥文件。确认此入口仅私网可达后，重新创建 timelog-next 容器。旧容器仅重启不会更新环境。不要对已有目录直接覆盖解包。

- 首次试运行失败时在新的 deploy 内执行 `docker compose stop timelog-next`。保留新目录供诊断。无须改动其他服务。
- 新增目标、时间分配或早晚总结后，旧版无法读取这些记录，即使 schema 编号相同也要按不兼容流程处理。
- 数据兼容时恢复上一版发布文件及 RELEASE_ID，核对镜像存在，再执行 `docker compose up -d --no-deps --no-build --pull never --wait timelog-next`。
- 若 schema 不兼容，先停止新服务和写入。获得恢复授权后将整个原 data 目录改名保留，把已校验的 restored-UUID 目录作为全新 data，核对其映射权限后启动匹配版本。不要覆盖单个数据库文件或混用 WAL。恢复点之后的新增记录需要单独核对。不得删除原库或对其他 Compose 项目执行 down。

## 可选的 Notion 同步

常规更新只使用 compose.yaml。没有 Notion 配置时不创建同步队列，不向 Notion 发请求。同步开关作用于整台服务器，任何能访问此单用户私网站点的人都能操作它。配置完成并开启后，服务器会将结束、补录及修改的实际时间块异步写入指定数据源。旧配置只同步已结束的实际时间块。待办和计划需要单独添加规则，运行中的计时不上传。网页关闭后服务器继续处理已收到的记录。离线浏览器中的改动需要先联网同步到服务器。

### 在网页配置多个数据库

1. 在部署后的私网 HTTPS 页面打开「设置 → Notion 同步 → 连接与数据库设置」。输入只授权给所需数据库的集成密钥。按名称搜索或粘贴数据库链接，选择具体数据源并点「添加」。同一数据库可能包含多个数据源。
2. 每条规则先选「待办（含计划）」「仅计划时间块」或「实际时间块（已结束）」，再点选分类或勾选同步全部。待办可以选择「未分类」。仅计划时间块需要起止时间，可按分类选择包含或排除。选择关联属性作为分类时，请逐项核对关联页面。新增分类后请补充映射并重试失败项。同一数据源可添加两次，两条规则需使用同一个 TimeLog ID 列。待办以任务名称为标题，可映射完成状态到复选框。普通待办按配置时区写入日期，转回普通待办会清空映射的结束时间和分钟。计划按所选时间方式写入。多个库可选相同的分类。旧 iOS 备份按分类名称匹配，有歧义时先检查名称。每个库选择专用文本编号列、标题和日期。可另选结束日期、分类、分钟和备注。已有记录以 TimeLog ID 匹配，首次接入前核对列的用途。
3. 点「保存并验证」读取字段结构，手动开启自动同步后才发送。改配置前先关闭自动同步。「刷新状态」只获取状态。「立即增量同步」优先补传今天的记录，今天按保存设置时浏览器时区计算，跨日记录按结束时间归入队列。暂时失败的项退避重试时其他日期可继续。已写入的记录可从时间块或待办详情打开对应页面。调整路由不会删除原库中的页面，字段或分类范围变更后可重新补传。
4. 密钥及映射保存在持久化数据目录的 notion.private.json，文件权限为 0600，内容为明文。只通过 HTTPS 在受信任的私网使用，禁止记录请求正文。持久化文件需单独安全备份，不在 SQLite 快照内。网页只返回是否已存密钥。关闭同步后可清除网页保存的连接。服务器上的旧环境配置继续兼容，网页设置优先。回滚到旧版本前暂停同步，不要在旧版本中启动新队列。

### 从 Notion 读取新增页面

服务器已配置 inbound 时，自动同步开关同时控制每 15 秒的增量读取，失败时至少等待一分钟再试。顶部同步按钮可立即读取，网页通过 WebSocket 接收变更。起始日期、数据源、分类和状态映射保存在 data/notion.private.json，备份时与数据库一起保留。导入按页面创建时间限定范围，重启后按页面 ID 去重。计划只填日期时导入为当天待办，未填日期时使用创建日。实际记录需具备完整时间范围和分类。重叠时不会覆盖本地记录，调整 Notion 时间后可再次读取。完成状态双向更新，删除不传播。运行时检查「立即读取 Notion」及上次检查时间。不要用真实任务做写入测试。

### 旧版单库文件配置（可选）

1. 等用户提供目标库链接和字段映射，核对具体的数据源 ID。链接中的数据库 ID 或视图 ID 不能直接当作数据源 ID。只给集成授权所需的数据源以及读取、创建和更新页面所需权限。先确认可用的唯一编号列，不能自动修改已有库结构。
2. 在服务器的 deploy/secrets/ 中保存两个文件。notion-token 为仅包含集成令牌的一行纯文本，notion-mapping.json 为以下格式的 JSON。确保容器的 1000:1000 用户可读且只有受信任用户能访问。禁止把令牌放入镜像、前端、聊天、日志、仓库或发布包。保留整个 secrets 目录供升级使用。
3. 示例字段名需要替换为目标库的实际字段名。id 是专用文本列，title 是标题列，start 是日期列。默认将起止时间写为日期范围。若开始和结束分列，可增加 end 日期列。category 可映射为单选或文本，minutes 为数字，notes 为文本。未指定的可选列不写入。标题写分类名。只配置允许由 TimeLog 更新的列。

```json
{
  "dataSourceId": "<目标数据源 UUID>",
  "fields": {
    "id": "TimeLog ID",
    "title": "名称",
    "start": "时间",
    "category": "分类",
    "minutes": "分钟",
    "notes": "备注"
  }
}
```

4. 配置就绪后在 deploy 目录执行以下命令。启用此功能后的升级也需要沿用两个 Compose 文件。

```sh
docker compose -f compose.yaml -f compose.notion.yaml config --quiet
docker compose -f compose.yaml -f compose.notion.yaml up -d --no-deps --build --wait timelog-next
```

5. 设置页点「检查连接与字段」只读取数据源结构。通过后手动开启自动同步，再以一条获准的测试记录核对实际写权限、时区和字段。不要直接批量写入。开关关闭时停止发送，保留已排队记录，暂停期间的全新记录可稍后补传。已经发出的请求可能仍会完成。

### 历史补传与故障处理

- 「立即增量同步」排入尚未入队的已结束记录。旧 iOS App 可在备份设置导出 JSON，选择「从旧 App 的 JSON 补传」，预览后确认。浏览器只提取时间块，不上传备份原件，不改写网页主库。旧版新的本地记录须再次导出补传。
- 队列按 web:UUID 和 ios:UUID 分别去重。写入前按编号和开始时间查询。编号唯一匹配时更新映射的列。遇到同开始时间但编号不匹配、编号重复或查询结果过多时，保留原页面并标记失败，核对后再重试。删除网页记录不会清理 Notion 页面。这里不从 Notion 回写网页，不替代旧版的关联任务累计分钟数功能。
- 网络错误自动延迟重试，限流遵循 Retry-After。连续失败会转为待人工重试。网页端可刷新状态和重试失败项。跨设备对同一 Notion 库只运行一个写入服务。字段映射或数据源变化后重新检查，原队列不会投递到新目标。
- 可选 SQLite 表 notion_jobs 和 notion_settings 位于主库内，随在线备份保存。恢复副本更换 store ID，默认不发送原队列，需重新授权并核对历史补传。启用过可选表的数据库不能直接交给不认识这些表的旧镜像。回滚前停止写入并保留完整快照，在独立目录验证恢复，防止丢失升级后的新记录。

计划未单独指定分类列时，写回沿用 inbound 中的分类列与映射。关联列使用类别页面 ID，单选列优先复用已有选项。首次写入按分类分库。已关联计划改分类时，若新分类唯一对应另一个已启用的计划库，移动原页面并更新分类。保留兼容属性，遇到无法保留的已填字段时暂停移动，在同步设置中显示原因。自动编号、公式和汇总由目标库生成。
