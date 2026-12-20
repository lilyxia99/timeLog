# TimeLog 同步协议 v1 · 本机与自托管联调

下文列出相对于应用根目录的路径。本机开发时根目录为 /，服务器为 /timelog-next/，例如 wss://站点/timelog-next/api/v1/events。

单用户、单服务实例。所有 HTTP 写请求使用 application/json，最大 65536 字节。时间戳是 UTC 毫秒，日界线由浏览器所在时区决定。日期型待办暂用当地零点表示，旅行跨时区尚需决策。所有 ID 用小写 UUID 字符串。现有 iOS 分类 ID 与服务器的初始 ID 不相同，不得依名称自动合并历史记录。

- GET /api/v1/state 返回 {snapshot, private}。snapshot 包含 store、version、categories、entries、todos、goals、allocations、summaries。
- GET /api/v1/state?store=UUID&since=版本 返回 {patches, private}，按版本顺序覆盖同 ID 记录并删除 deleted 中的 ID。跨库、未来版本、超过 100 条补丁则返回完整 snapshot。
- WebSocket /api/v1/events 在连接成功及提交后发送 {version}。重连必须补拉。连接仅传版本号，不传计时秒数。
- POST /api/v1/commands 每次提交一个命令，返回 {version, patch}。相同 operationId 与相同请求重试会返回首次补丁以及 repeated=true，不得以旧补丁覆盖更新版本。版本或目标不符返回 409。400 表示数据有误，401 需要登录，403 来源被拒。失败需保留原始操作，禁止自动把旧停止命令改成新 ID。
- 部署模式使用精确的 HTTPS 来源和保留前缀的代理。默认 Compose 仅用于受信任的私网，TIMELOG_ACCESS=private-network 时直接访问，private 为 false，无需登录。保留的独立密钥模式中，浏览器 POST /api/v1/login 提交 {token} 并获取 HttpOnly 会话，POST /api/v1/logout 提交 {} 注销。非浏览器可用 Bearer 密钥。模拟器联调客户端只使用回环开发模式的 X-TimeLog-Client 请求头，不接收真实密钥。

## 请求样例

以下为结构示例，store、category、version 按首次读取替换。新操作生成新的 operationId，重试必须原样复用。首次开始 target 为 null，切换时填正在运行的记录 ID。

```json
{
  "type": "start",
  "store": "3f656e30-361e-4b5e-846e-d8f8f2cf43cc",
  "version": 0,
  "deviceId": "35568a53-5d4e-44b5-bc59-d9814ce4485b",
  "operationId": "4c7e6a66-82d6-47df-8925-681e7fd24582",
  "id": "542a19d0-1f49-468d-b7ea-767752f1a632",
  "category": "4cae37e9-4307-4a7c-b2b9-5008d4da4c83",
  "target": null,
  "at": 1767225600000
}
```

| type | 除 store、version、deviceId、operationId、type 外的字段 |
| --- | --- |
| start | id、category、target、at、可选 notes。事务内先结束旧计时 |
| stop | target、at |
| note | id、notes |
| add / edit | id、category、startTs、endTs、notes。此版拒绝重叠 |
| paint / paintPlan | id、splitId、category、startTs、endTs。分别覆盖实际或计划中的半开区间，切分保留两端，splitId 用于新增的另一段。覆盖运行计时时，右段保留原 ID 并继续计时 |
| undoPaint | target 为上一次拖选的 operationId，仅在没有后续写入时有效。快照和增量中的 undo 保存单次逆操作，下一次写入即失效 |
| move / movePlan | id、startTs、endTs、splitId、可选 overwrite。移动或调整已结束的记录或已排期的计划，保留 ID 和元数据。仅显式选择 overwrite=true 时允许裁切其他时段。仅用空白时提交选定的连续空白区间。可用 undoPaint 撤销 |
| category / editCategory | id、name、colorHex。编辑沿用原分类 ID，历史引用保持不变 |
| todo / retodo | id、date、text、可选 category。retodo 可将计划移回普通待办，replan 可将普通待办排入时间轴，均保留完成状态 |
| goal | id、category、text、kind、amount。指定日用 mask 表示周一至周日的位掩码，完成次数使用 period 指定 day / week / month |
| allocate | id、category、startMin、endMin，按每日 0 到 1440 分钟、不重叠的半开区间分配 |
| summary | id、date、kind（morning 或 evening）、notes |
| plan / replan | id、category、startTs、endTs、text。创建或编辑带时段的待办，date 取开始时间。可安排未来时段，计划之间不能重叠，编辑保留完成状态。计划不计入实际用时 |
| check | id、done |
| delete | id，仅限已结束记录、待办、目标、时间分配或早晚总结 |

## 回归入口

- server/store.test.mjs 覆盖 SQLite 重启、重试、过期停止、并发、跨日和删除。
- tests/browser.cjs 在临时端口以两个独立 Chrome 会话联调，使用内存库。
- tests/NativeSmoke.swift 与 tests/native-smoke.mjs 使用临时端口，验证 Swift 收发。

## 可选 Notion 出站队列

GET /api/v1/notion 返回配置状态、开关、排队数、失败数、完成数和上次成功时间，不返回凭据。未配置时 configured 为 false。POST /api/v1/notion 复用现有访问控制和来源校验。action 可为 discover、schema、save、disconnect、check、enable、disable、backfill、retry、legacy。check 仅检查映射字段，enable 需先检查。legacy 的 rows 包含旧 iOS 记录的 id、category 名、startTs、endTs 和 notes，客户端按 64 KiB 以下分批提交。队列与网页记录共用 SQLite 事务，投递在提交后进行。同步状态独立于业务版本号。

网页可通过 discover 的 query 和 cursor 搜索数据源或解析链接，通过 schema 的 dataSourceId 读取可映射的字段。save 传入 timeZone 和 routes 数组，每项包含 dataSourceId、fields 和 categories。categories 为分类 UUID 数组，或 null 表示所有分类。fields 包含 id、title、start，可选 end、category、minutes、notes。这三类操作可传 token，省略时复用服务器密钥。仅 save 持久化设置。disconnect 清除本机网页保存的连接。更改前须暂停发送。GET /api/v1/notion?entry=<UUID> 返回 links，包含可用页面的 name 和 url。状态中的 daily 按本地当天统计，计数单位为投递到一个数据源的一条记录。

## iOS 快捷指令和小组件

以设置页复制的地址为准，保留站点的 /timelog-next/ 前缀。GET api/v1/shortcut 返回 version、categories、running。running 为 null 或包含 id、category、name、startTs、notes 的活动记录。

在「快捷指令」添加「获取 URL 内容」，选 POST 和 JSON 请求体，设置 X-TimeLog-Client 请求头为 shortcut。密钥模式额外使用 Authorization 请求头，值为 Bearer 加空格和 TimeLog 访问密钥。不要使用 Notion 令牌。私网模式依赖服务器的访问边界，标记请求头不提供身份认证。

```json
{"action":"start","category":"创作"}
```

- start 也支持分类 UUID 和可选 notes。已在计时相同分类时保持原记录，切换分类自动结束上一条。
- stop 结束当前计时，note 用 notes 替换当前备注。三个操作均可传 target 作为当前计时 ID 的前置条件，计时已变化会返回 409。
- 响应与 GET 相同。由服务器取当前时间并广播版本。把指令加入系统快捷指令小组件即可点按。自制 WidgetKit 可通过 App Intent 使用 URLSession 调用同一接口，交互后刷新时间线。接口需要联网，正式 iOS App 的本地库与灵动岛没有自动切换到此接口。

## TimeLog Link

私网伴侣使用 GET api/v1/widget，传 day、until、week、month 四个本地时间边界的毫秒时间戳，依次为今日零点、明日零点、本周及本月起点。返回版本号、分类、当前计时、日内计划与实际区间及目标进度。响应排除时间备注。前台通过 api/v1/events 监听版本，私网原生连接发送 X-TimeLog-Client 为 widget。写入复用 shortcut 接口。网页首页支持 ?view=home、?view=overlay 和 ?view=goals。
