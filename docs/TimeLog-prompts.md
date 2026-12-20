# 当前分工与本机验证

Mac 上的 Codex 维护 Web、Node.js 服务、Swift 和共同协议。Luna 负责只读勘察，环境确认后再部署独立发布包。勘察已完成。下一步使用 [内部验证提示词](../deploy/Luna.txt)。不将完整仓库推到服务器，因为其中已有个人数据备份。

## 本机运行

安装 Node.js 24 与 npm 后，在仓库根目录执行 sh deploy/preview.command 启动。服务根地址为 http://127.0.0.1:4317/ 。这里只能从本机访问。开发用数据库与 iOS 正式库相互独立。页面“已同步”只表示浏览器连接到当前测试服务。

启动 iOS Debug 模拟器，打开设置中的“网页联调（本机测试库）”。这里可以查看和切换网页计时。不会读写本地正式记录，不连接服务器 Notion，也不会把联调数据投放到正式 Widget。若重新检出仓库，用 XcodeGen 按 project.yml 生成项目。

## 自动化验证

在仓库根目录运行。浏览器测试需要可被 Node 加载的 Playwright 和本机 Chrome。Swift 测试要求 macOS 和 Xcode。

```sh
node --test server/*.test.mjs
node tests/portal.cjs
node tests/browser.cjs
swiftc App/Services/TimeLogSyncClient.swift tests/NativeSmoke.swift -o /tmp/timelog-native-test
node tests/native-smoke.mjs /tmp/timelog-native-test
sh deploy/package.sh
```

## 交付边界

- 已实现浏览器与服务的在线计时、离线排队、断线补拉、冲突导出、流水账、补录、编辑、待办、基础统计和 /mini。当前全库共用一个版本号，两个设备同时改不同内容也可能触发冲突。
- 现有原生系统组件继续使用 SwiftData。已补充实时活动停止操作，未将网页记录导入真实库。正式接入前需要明确首次分类映射与历史合并，原生端补齐离线队列、鉴权和后台推送。
- 完整功能以 [验收清单](TimeLog-handoff.md) 为准。计划拖拽、重复规则、奖牌、完整统计、订阅和 Notion 服务迁移仍在后续范围。
- 服务器报告已收到，按 [部署说明](../deploy/README.md) 单独准备受限目录和测试数据，独立验证容器后再申请路由变更。不能把本机测试结果当作服务器或真机验证。
