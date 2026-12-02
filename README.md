# steam-cdn-boost

Steam 下载速度极慢/卡死（几 KB/s）时的免费加速方案：测速 Steam 下载 CDN（Akamai / Cloudflare / Level3）边缘节点，把最快的 IP 写入 Windows hosts 文件。

Free Steam download accelerator: probes Steam CDN edge IPs, benchmarks them and pins the fastest ones into the Windows hosts file. No third-party booster client needed.

## Install (as an agent skill)

```bash
npx skills add https://github.com/kelegele/steam-cdn-boost -g
```

## Usage

详细说明见 [skills/steam-cdn-boost/SKILL.md](skills/steam-cdn-boost/SKILL.md)。

```powershell
# 只测速 + 打印推荐条目（无需管理员）
powershell -NoProfile -ExecutionPolicy Bypass -File skills/steam-cdn-boost/scripts/boost.ps1 -List

# 测速 + 自动写 hosts（UAC 提权，一条龙）
powershell -NoProfile -ExecutionPolicy Bypass -File skills/steam-cdn-boost/scripts/boost.ps1

# 还原 hosts 备份
powershell -NoProfile -ExecutionPolicy Bypass -File skills/steam-cdn-boost/scripts/boost.ps1 -Restore
```

## How it works

1. 用 5 个公共 DNS 解析 6 个 Steam 下载域名，收集候选 IP
2. TCP 443 延迟测试（3 次取平均，800ms 超时）
3. 对延迟最优的 IP 用 `curl --resolve` 实测下载吞吐
4. 每个域名最快的 IP 写入 hosts（标记块，自动备份，可一键还原）

## License

MIT
