# TimeLog Link

轻量的 iPhone 伴侣，使用现有私网 TimeLog Next 服务器。旧 TimeLog、它的数据库和小组件可以继续保留。两个 App 各自计时，不会自动导入旧数据。

## 安装

1. 先更新服务器，手机连接可信私网，在 Safari 打开 TimeLog Next 的 HTTPS 首页。地址应以 /timelog-next/ 结尾，使用私网免登录模式。不要输入快捷指令的 API 地址、Notion 密钥或 Mac 的 127.0.0.1。
2. 在 Mac 打开 Companion/TimeLogLink.xcodeproj。保留仓库中的 App/Resources/Assets.xcassets，工程复用了其中的图标。无需重新生成旧工程。
3. 在 TimeLogLink 和 LinkWidgets 的 Signing & Capabilities 选同一开发团队并启用自动签名。两个目标都要注册并勾选 group.com.homarr.timelog.link。若更换 App Group，需要同时更新 Link.entitlements 和 Link.swift。需要支持 App Groups 的签名配置。
4. 选择 TimeLogLink 和 iOS 18 或更新的 iPhone，运行。填入完整网址，选择与网页一致的周起始日，点「连接并刷新」。允许实时活动。
5. 在桌面添加计时与分类、计划与变化、一个小目标。在锁屏编辑界面可添加锁屏计时。实时活动由伴侣启动，灵动岛需要支持的设备。

## 验收

- 在隔离测试库中点分类，核对网页同步、系统计时增长和停止。中号计时组件取前 10 个分类，大号取前 18 个。过期的按钮带有旧计时 ID，冲突时会刷新状态。
- 点组件背景通过伴侣打开浏览器的首页、待办对照或小目标。浏览器可能单独开页。
- 目标显示当日适用的前 3 或 7 项，按服务器已记录的分钟或任务完成数显示。计划和实际并排显示，完成的计划变浅。
- 伴侣在前台通过 WebSocket 跟踪版本。后台使用缓存和系统时间线，申请约 15 分钟后刷新，系统决定实际调度。时长使用系统动态计时。其他设备的改动可能延迟，点刷新或打开伴侣可立即核对。没有配置 APNs 推送，远端启动不保证在后台唤起灵动岛。离线时不会排队执行按钮操作。
