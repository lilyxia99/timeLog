# TimeLog Next · 自托管试运行版

这是单用户测试发布包。app/RELEASE 标识版本，app/server、app/web 和 app/contracts/v1 随包提供。运行环境是 Node 24、SQLite、外部 Docker 网络 homelab。iOS 正式库、老版 JSON、Notion 和 APNs 均未接入。

## 首次安装边界

只在明确授权的 Ubuntu 服务器上执行。项目名、服务名均为 timelog-next。新根目录固定为 /srv/homelab/timelog-next，解压后直接包含 app 和 deploy。先核对 /srv/homelab 的真实路径、网络、可用磁盘、端口策略、Docker 用户映射、Compose 项目和 DNS 别名冲突。若目标已存在或是软链接，停止首次安装，改走版本升级流程。不得改动中央 Compose、Legacy 目录或现有门户。

先在独立暂存区对照发布人另发的 SHA-256，检查归档仅含 app/ 和 deploy/，无符号链接、上级路径或绝对路径。获准后新建项目根目录，限制权限。用 tar --no-same-owner 解包。不要从整个 Mac 仓库构建。以下命令假定管理员从新建的干净项目目录操作，Docker 使用普通 rootful 的 UID 映射，容器用户为 1000:1000。其他映射需先换算，不要扩大读写权限。

```sh
cd /srv/homelab/timelog-next
umask 077
install -d -m 0700 -o 1000 -g 1000 data backups
install -d -m 0700 deploy/secrets
cd deploy
cp -n .env.example .env
# 只替换 .env 中 APP_ORIGIN 的占位值，填实际 HTTPS 来源，不带末尾斜线或路径。
# 使用发布包中生成的 RELEASE_ID。以下密钥只在首次安装生成，禁止回显。
( set -C; openssl rand -hex 32 > secrets/timelog_key )
chown 1000:1000 secrets/timelog_key
chmod 0400 secrets/timelog_key
docker compose config --quiet
docker compose build timelog-next
docker compose up -d --no-deps --no-build --pull never --wait timelog-next
docker compose exec -T timelog-next node server/smoke.mjs
```

以上命令应逐步检查，任一步失败立即停止。不要用 docker compose config 打印配置，也不要读取已有其他服务的凭据。应用使用单个独立随机密钥。管理员通过已有私密渠道在可信设备使用密钥，不要在聊天、命令行参数或网址传递它。需要轮换时先安全替换密钥文件，再重新创建容器，原会话随进程结束而失效。

服务仅在容器内监听 4317，没有宿主机端口。自动健康检查读取 GET /timelog-next/health，只返回 ok。容器内 smoke.mjs 检查公开页面、拒绝未认证的 API 和 WebSocket、允许合法请求及重连，不写记录。构建时会运行合成数据测试。SQLite 主文件为 data/timelog.sqlite，启动时启用 WAL。空库和早期未标版本的 TimeLog SQLite 库在事务内初始化为 user_version=1，遇到更高版本则拒绝启动。单实例运行，禁止挂载任何旧应用的目录。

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
| 认证、状态、命令 | /timelog-next/api/v1/login、logout、state、commands |
| WebSocket | /timelog-next/api/v1/events |
| PWA | /timelog-next/manifest.webmanifest 和 /timelog-next/sw.js |

确认未登录请求被拒、两个浏览器互相切换计时、断线补拉、手机触摸和 PWA 可用。确认旧版 /timelog/ 仍可访问。之后另加 Homarr HTTPS 应用入口，不覆盖原卡片。Homarr 健康检查异常另案处理，不在本次修复。

Cookie 限定在 /timelog-next/，浏览器缓存也按路径命名。路径不能隔离同源脚本，参见 [MDN Cookie Path](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Set-Cookie#pathpath-value)。同一站点下的其他应用须可信。若无法满足，应在导入个人记录前改用独立 HTTPS 来源。初次打开私有页面需联网验证，会话期间可离线排队。浏览器会保存本地副本，只在可信设备登录。

## 升级及回滚

保留上个发布包、镜像标签和备份目录。升级前做一次 create、verify 和 restore 演练。保存上版非秘密部署文件，停写后只更新 app 与 deploy 的发布文件，保留 secrets 与 .env 的站点设置。更新 RELEASE_ID 后构建并启动，重复内部验证。不要对已有目录直接覆盖解包。

- 首次试运行失败时在新的 deploy 内执行 `docker compose stop timelog-next`。保留新目录供诊断。无须改动其他服务。
- 同一 schema 回滚时恢复上一版发布文件及 RELEASE_ID，核对镜像存在，再执行 `docker compose up -d --no-deps --no-build --pull never --wait timelog-next`。
- 若 schema 不兼容，先停止新服务和写入。获得恢复授权后将整个原 data 目录改名保留，把已校验的 restored-UUID 目录作为全新 data，核对其映射权限后启动匹配版本。不要覆盖单个数据库文件或混用 WAL。恢复点之后的新增记录需要单独核对。不得删除原库或对其他 Compose 项目执行 down。
