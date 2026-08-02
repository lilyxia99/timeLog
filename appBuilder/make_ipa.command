#!/bin/bash

# ==========================================
# 1. 设置应用名称（与 Xcode 项目/Target 名称一致）
APP_TARGET_NAME="TimeLog"

# 2. 设置额外的 IPA 拷贝目的地（改成你想要的文件夹路径）
#    示例：
#    "~/Downloads" (下载文件夹)
#    "~/Desktop/MyIPAs" (桌面的某个文件夹)
#    "~/Library/Mobile Documents/com~apple~CloudDocs/IPAs" (iCloud 云盘)
EXTRA_OUTPUT_DIR="/Users/lilyxia99_mac_mini/Library/Mobile\ Documents/iCloud\~md\~obsidian/Documents/NextCloud-digital-palace/timelog"
# ==========================================

# 切换到脚本所在的项目根目录
DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$DIR"

# 解析波浪号 ~ 为完整的绝对路径
RESOLVED_EXTRA_DIR="${EXTRA_OUTPUT_DIR/#\~/$HOME}"

echo "正在寻找 ${APP_TARGET_NAME} 最近一次 Archive 的编译产物..."

# 1. 寻找匹配 APP_TARGET_NAME 的最新 .xcarchive 包
ARCHIVE_PATH=$(find ~/Library/Developer/Xcode/Archives -name "*${APP_TARGET_NAME}*.xcarchive" -type d -print0 2>/dev/null | xargs -0 ls -td 2>/dev/null | head -n 1)

if [ -z "$ARCHIVE_PATH" ]; then
    echo "错误：未找到名为 '${APP_TARGET_NAME}' 的 Archive 记录！"
    echo "请确认 Xcode 中 Target 名称正确，且已执行 Product > Archive。"
    read -p "按回车键退出..."
    exit 1
fi

echo "找到最新的 Archive 包: $ARCHIVE_PATH"

# 2. 提取 Archive 中的 .app 文件
APP_PATH=$(find "$ARCHIVE_PATH/Products/Applications" -maxdepth 1 -name "*.app" | head -n 1)

if [ -z "$APP_PATH" ]; then
    echo "错误：在 Archive 包中未找到 .app 文件！"
    read -p "按回车键退出..."
    exit 1
fi

REAL_APP_NAME=$(basename "$APP_PATH" .app)
IPA_NAME="${REAL_APP_NAME}.ipa"

echo "正在打包生成 ${IPA_NAME} ..."

# 3. 构建 Payload 并打包 .ipa
rm -rf Payload
rm -f "$IPA_NAME"

mkdir Payload
cp -R "$APP_PATH" Payload/
zip -r -q "$IPA_NAME" Payload
rm -rf Payload

echo "----------------------------------------"
echo "[1/2] 基础打包成功！已保存在项目目录："
echo "$DIR/$IPA_NAME"

# 4. 拷贝到指定的额外输出目录
if [ -n "$RESOLVED_EXTRA_DIR" ]; then
    mkdir -p "$RESOLVED_EXTRA_DIR"
    cp "$IPA_NAME" "$RESOLVED_EXTRA_DIR/$IPA_NAME"
    echo "----------------------------------------"
    echo "[2/2] 文件已同步拷贝至目标位置："
    echo "$RESOLVED_EXTRA_DIR/$IPA_NAME"
fi

echo "----------------------------------------"
read -p "打包完成，按回车键退出..."