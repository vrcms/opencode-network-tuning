# OpenCode Network Tuning (东京 VPS → Cloudflare 优化)

## 问题

OpenCode 在日本东京 VPS 上连接 API 响应慢，首次 token 等待超过 2 分钟。

## 根因分析

### 1. IPv6 超时 + 次优 IP 选择

curl 优先尝试 IPv6 连接 `2606:4700:78::90:0:14x`，但 VPS 的 IPv6 前缀 `2403:71c0` 到 Cloudflare IPv6 路由不通。超时后回退到 IPv4，连接到次优 IP `172.65.90.22`，TCP 204ms。

### 2. Cloudflare IP 路由差异

`opencode.ai` 解析到 4 个 Cloudflare Anycast IP，但路由质量差异大：

| IP | TCP 延迟 | Cloudflare Edge |
|---|---|---|
| `172.65.90.20` | **1.4ms** | ORD |
| `172.65.90.21` | 1.7ms | DEN |
| `172.65.90.22` | 1.3ms (实际 204ms) | DEN |
| `172.65.90.23` | 1.2ms | DEN |

### 3. API 调用链路

```
东京 VPS → Cloudflare (ORD/芝加哥) → OpenCode 代理 → 小米 API (中国)
```

上游模型提供方是小米（Xiaomi），免费模型 `mimo-v2.5-free` 存在 429 限流。

## 优化方案

### 方案 A：TCP 网络参数调优

创建 `/etc/sysctl.d/99-opencode-tuning.conf`：

```ini
# TCP 缓冲区 - 增大以适应高延迟链路上的流式传输
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216

# TCP Fast Open - 客户端+服务端都启用
net.ipv4.tcp_fastopen = 3

# 连接队列
net.core.somaxconn = 4096

# MTU 探测 - 让 TCP 自动发现最佳 MTU
net.ipv4.tcp_mtu_probing = 1
```

应用：

```bash
sysctl -p /etc/sysctl.d/99-opencode-tuning.conf
```

### 方案 D：DNS / 连接路由优化

在 `/etc/hosts` 追加：

```
172.65.90.20 opencode.ai
```

效果：绕过 DNS 解析，强制使用最优 Cloudflare IP，消除 IPv6 超时。

## 优化效果

| 指标 | 优化前 | 优化后 | 改善 |
|---|---|---|---|
| TCP 连接 | 204ms | **1.6ms** | ↓ 99% |
| TLS 握手 | 398ms | **207ms** | ↓ 48% |
| TTFB | 587ms | **416ms** | ↓ 29% |

## AI 操作指南

### 自动诊断脚本

如果需要重新诊断或在其他 VPS 上复现，按以下步骤：

```bash
# 1. 检查 VPS 地理位置
curl -s https://ipinfo.io | grep -E "city|country|org"

# 2. 测试 DNS 解析
for dns in 8.8.8.8 1.1.1.1 223.5.5.5; do
  echo -n "$dns → "
  dig opencode.ai +short @"$dns" | head -1
done

# 3. 测试各 Cloudflare IP 的 TCP 延迟
for ip in 172.65.90.20 172.65.90.21 172.65.90.22 172.65.90.23; do
  echo -n "$ip → "
  curl -o /dev/null -s -w "TCP: %{time_connect}s\n" --connect-timeout 3 \
    --resolve "opencode.ai:443:$ip" "https://opencode.ai"
done

# 4. 检查 IPv6 是否有问题
curl -6 -v --connect-timeout 3 "https://opencode.ai" 2>&1 | grep -E "Trying|timed out"

# 5. 测试 API 端点延迟
curl -o /dev/null -s -w "TCP: %{time_connect}s TLS: %{time_appconnect}s TTFB: %{time_starttransfer}s\n" \
  "https://opencode.ai/zen/v1/chat/completions"
```

### 应用优化

```bash
# TCP 调优
cat > /etc/sysctl.d/99-opencode-tuning.conf << 'EOF'
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_fastopen = 3
net.core.somaxconn = 4096
net.ipv4.tcp_mtu_probing = 1
EOF
sysctl -p /etc/sysctl.d/99-opencode-tuning.conf

# DNS 优化（替换最优 IP）
BEST_IP=$(for ip in 172.65.90.20 172.65.90.21 172.65.90.22 172.65.90.23; do
  echo -n "$ip "
  curl -o /dev/null -s -w "%{time_connect}" --connect-timeout 3 \
    --resolve "opencode.ai:443:$ip" "https://opencode.ai"
done | sort -k2 -n | head -1 | awk '{print $1}')
echo "$BEST_IP opencode.ai" >> /etc/hosts
```

### 验证

```bash
# 确认 TCP 延迟降到 5ms 以下
curl -o /dev/null -s -w "TCP: %{time_connect}s\n" "https://opencode.ai"

# 确认使用正确的 IP
curl -v "https://opencode.ai" 2>&1 | grep "Connected to"
```

## 注意事项

- `/etc/hosts` 硬编码 IP，Cloudflare Anycast IP 通常很稳定，但如变更需手动更新
- `sysctl` 配置重启后自动生效（已写入 sysctl.d）
- 剩余 ~400ms TTFB 是 Cloudflare → OpenCode 服务器 → 小米 API 的固有延迟，网络层无法进一步优化
- 如需更低延迟，考虑使用 OpenCode Go 付费套餐或直接对接中国模型 API（小米/Moonshot/SiliconFlow）
