#!/bin/bash
# OpenCode 网络诊断脚本
# 用法: bash diagnose.sh

set -e

echo "=========================================="
echo "  OpenCode 网络诊断"
echo "=========================================="

echo ""
echo "[1/6] VPS 地理位置"
curl -s https://ipinfo.io | grep -E "city|country|org|ip" | sed 's/"//g'

echo ""
echo "[2/6] DNS 解析对比"
for dns in 8.8.8.8 1.1.1.1 223.5.5.5 119.29.29.29; do
  echo -n "  $dns → "
  dig opencode.ai +short @"$dns" 2>/dev/null | head -1
done

echo ""
echo "[3/6] 各 Cloudflare IP 的 TCP 延迟"
for ip in 172.65.90.20 172.65.90.21 172.65.90.22 172.65.90.23; do
  echo -n "  $ip → "
  curl -o /dev/null -s -w "TCP: %{time_connect}s\n" --connect-timeout 3 \
    --resolve "opencode.ai:443:$ip" "https://opencode.ai"
done

echo ""
echo "[4/6] IPv6 连接测试"
RESULT=$(curl -6 -v --connect-timeout 3 "https://opencode.ai" 2>&1)
if echo "$RESULT" | grep -q "timed out"; then
  echo "  IPv6 连接超时 - 建议禁用或跳过"
elif echo "$RESULT" | grep -q "Connected"; then
  echo "  IPv6 连接正常"
else
  echo "  IPv6 不可用"
fi

echo ""
echo "[5/6] API 端点延迟测试"
curl -o /dev/null -s -w "  TCP: %{time_connect}s | TLS: %{time_appconnect}s | TTFB: %{time_starttransfer}s | Total: %{time_total}s\n" \
  --connect-timeout 5 "https://opencode.ai/zen/v1/chat/completions"

echo ""
echo "[6/6] 当前 hosts 配置"
if grep -q "opencode.ai" /etc/hosts 2>/dev/null; then
  echo "  已配置: $(grep 'opencode.ai' /etc/hosts)"
else
  echo "  未配置 hosts 绑定"
fi

echo ""
echo "=========================================="
echo "  诊断完成"
echo "=========================================="
