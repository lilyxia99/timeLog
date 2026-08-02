# Xcode + LiveContainer 无线侧载与更新流程指南

这份备忘文档记录了使用 Personal Team（免费个人开发者账号）打包 App，并通过 Shell 脚本转成 `.ipa` 文件导入 LiveContainer 的完整步骤。

---

## 一、 Xcode 打包导出 `.app` 文件

由于免费个人账号无法直接通过 Xcode 的 Distribute/Export 导出 `.ipa`，我们需要提取构建生成的 `.app` 文件。

1. 在 Xcode 顶部设备栏选择 **Any iOS Device (arm64)**。
2. 点击顶部菜单 **Product > Archive**。
3. 构建完成后会自动打开 **Organizer** 窗口（若未打开，可通过 **Window > Organizer** 进入）。
4. **右键**点击刚生成的 Archive 记录，选择 **Show in Finder**。
5. 在弹出的 Finder 窗口中，**右键**点击 `.xcarchive` 文件，选择 **显示包内容 (Show Package Contents)**。
6. 进入目录：`Products > Applications`，找到里面的 `YourApp.app` 文件。

---

## 二、 使用 Shell 脚本一键生成 `.ipa`

### 1. 脚本准备（首次使用设置）

在电脑上创建一个文件并命名为 `make_ipa.command`，写入以下脚本内容：

```bash
#!/bin/bash

# 切换到脚本所在目录
DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$DIR"

# 查找当前目录下第一个 .app 文件
APP_FILE=$(find . -maxdepth 1 -name "*.app" | head -n 1)

if [ -z "$APP_FILE" ]; then
    echo "错误：没有在脚本所在目录下找到 .app 文件！"
    echo "请把编译好的 .app 文件夹和这个脚本放在同一个目录下。"
    read -p "按回车键退出..."
    exit 1
fi

APP_NAME=$(basename "$APP_FILE" .app)

echo "发现应用文件: ${APP_NAME}.app"
echo "正在打包..."

# 清理旧的临时文件和已存在的 ipa
rm -rf Payload
rm -f "${APP_NAME}.ipa"

# 创建标准的 Payload 目录并复制 .app
mkdir Payload
cp -R "$APP_FILE" Payload/

# 打包成 .ipa
zip -r -q "${APP_NAME}.ipa" Payload

# 清理临时 Payload 文件夹
rm -rf Payload

echo "----------------------------------------"
echo "打包成功！已生成: ${APP_NAME}.ipa"
echo "----------------------------------------"

read -p "按回车键完成..."

```

在终端中运行一次权限赋予命令：

```bash
chmod +x ~/Desktop/make_ipa.command

```

*(请将路径替换为文件的实际存储位置)*

### 2. 日常打包操作

1. 将导出的 `YourApp.app` 与 `make_ipa.command` 放在同一目录下。
2. 双击运行 `make_ipa.command`。
3. 脚本会自动在同级目录下生成 `YourApp.ipa`。

---

## 三、 导入手机并运行

1. 通过 **AirDrop（隔空投送）** 将生成的 `.ipa` 文件发送到手机，保存至“文件”App。
2. 打开手机上的 **LiveContainer**。
3. 点击右上角的 **`+`** 号，选择刚才保存的 `.ipa` 文件进行导入。
4. 导入完成后，在 LiveContainer 列表中点击应用图标即可运行。

> **日常无线更新：**
> 后续如果修改了代码，只需重新执行上述步骤，把新的 `.ipa` 导入 LiveContainer，即可直接实现无线覆盖更新。