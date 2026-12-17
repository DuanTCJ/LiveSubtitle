#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${CERT_NAME:-LiveSubtitle Local Dev}"

if security find-identity -v -p codesigning | grep -Fq "\"$CERT_NAME\""; then
  echo "[setup_cert] Found existing code signing certificate: $CERT_NAME"
  security find-identity -v -p codesigning | grep -F "\"$CERT_NAME\""
  exit 0
fi

cat <<EOF
[setup_cert] 未在钥匙串中找到本地代码签名证书 "$CERT_NAME"。

使用本地自签名证书后，每次重新编译 LiveSubtitle.app 不会重复弹出「系统音频捕获」权限弹窗。
（不创建也可直接使用 ad-hoc 签名运行。）

创建步骤（约 30 秒，完全免费）：
1. 打开「钥匙串访问」(Keychain Access)
2. 菜单栏点击：钥匙串访问 → 证书助理 → 创建证书…
3. 名称填写：$CERT_NAME
4. 身份类型：自签名根证书
5. 证书类型：代码签名
6. 点击「创建」，完成后重新运行 macos/scripts/build_app.sh 即可自动使用该证书签名。
EOF
