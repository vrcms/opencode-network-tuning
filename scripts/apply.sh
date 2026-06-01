#!/bin/bash
# OpenCode 网络优化应用脚本
# 用法: bash apply.sh

set -e

echo "=========================================="
echo "  OpenCode 网络优化"
echo "=========================================="

# 检查 root 权限
if [ "$EUID" -ne 0 ]; then
  echo "请使用 root 权限运行: sudo bash apply.sh"
  exit 1
fi

echo ""
echo "[1/3] 应用 TCP 调优..."
cp "$(dirname "$0")/../sysctl/99-opencode-tuning.conf" /etc/sysctl.d/99-opencode-tuning.conf
sysctl -p /etc/sysctl.d/99-opencode-tuning.conf > /dev/null
echo "  已写入 /etc/sysctl.d/99-opencode-tuning.conf"

echo ""
echo "[2/3] 查找最优 Cloudflare IP..."
BEST_IP=""
BEST_TIME=999

for ip in 172.65.90.20 172.65.90.21 172.65.90.22 172.65.90.23; do
  TIME=$(curl -o /dev/null -s -w "%{time_connect}" --connect-timeout 3 \
    --resolve "opencode.ai:443:$ip" "https://opencode.ai" 2>/dev/null || echo "999")
  if [ "$(echo "$TIME < $BEST_TIME" | bc 2>/dev/null || echo 0)" = "1" ] || [ "$BEST_IP" = "" ]; then
    BEST_IP=$ip
    BEST_TIME=$TIME
  fi
done

if [ -z "$BEST_IP" ]; then
  echo "  无法检测最优 IP，使用默认 172.65.90.20"
  BEST_IP="172.65.90.20"
fi

echo "  最优 IP: $BEST_IP (${BEST_TIME}s)"

echo ""
echo "[3/3] 配置 hosts..."
if grep -q "opencode.ai" /etc/hosts 2>/dev/null; then
  echo "  已存在，跳过"
else
  echo "" >> /etc/hosts
  echo "# OpenCode - 优先使用最优 Cloudflare PoP" >> /etc/hosts
  echo "$BEST_IP opencode.ai" >> /etc/hosts
  echo "  已添加到 /etc/hosts"
fi

echo ""
echo "=========================================="
echo "  验证结果"
echo "=========================================="
curl -o /dev/null -s -w "TCP: %{time_connect}s | TLS: %{time_appconnect}s | TTFB: %{time_starttransfer}s\n" \
  "https://opencode.ai"
echo "=========================================="
