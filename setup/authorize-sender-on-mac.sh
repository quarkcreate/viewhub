#!/bin/sh
# 在接收端 Mac 的「终端」里运行一次（不需要管理员权限）：授权发送端免密登录
# 用法：sh authorize-sender-on-mac.sh "ssh-ed25519 AAAA... sender"
# 也可以先用 App 的「配置帮助」生成（会自动填入发送端公钥）。
mkdir -p ~/.ssh && chmod 700 ~/.ssh
KEY="${1:-__PUBKEY__}"
if [ "$KEY" = "__PUBKEY__" ] || [ -z "$KEY" ]; then
  echo "请传入发送端公钥：sh $0 '<ssh-ed25519 ...>'" >&2
  exit 1
fi
touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys
grep -qF "$KEY" ~/.ssh/authorized_keys || echo "$KEY" >> ~/.ssh/authorized_keys
echo "已授权免密登录本机（authorized_keys）"
