---
name: steam-cdn-boost
description: "Use when Steam downloads crawl at a few KB/s or stall (Steam 下载速度极慢/卡死不动), or the user wants free Steam download acceleration without a paid booster / Watt Toolkit. Runs a CDN speed-test script that probes Akamai/Cloudflare/Level3 edge IPs and pins the fastest ones into the Windows hosts file. Trigger words: Steam 下载慢、下载卡住、加速 Steam、CDN 优选."
---

# Steam CDN Boost

## Overview

Steam 下载走第三方 CDN（Akamai / Cloudflare / Level3），客户端默认解析到的边缘节点可能很烂。
典型症状：峰值 20 MB/s，但现在只剩几 KB/s —— 是节点烂了，不是带宽不够。

本 skill 的脚本做的事：

1. 对 6 个 Steam CDN 域名，用 5 个 DNS（Ali/DNSPod/114/Google/Cloudflare）解析出候选 IP
2. 对全部候选 IP 做 TCP 443 延迟测试（3 次取平均，800ms 超时）
3. 对延迟最好的几个候选 IP 用 `curl --resolve` 实测下载吞吐（Range 请求拉真实文件）
4. 把每个域名最快的 IP 写入 Windows hosts（带标记块，自动备份，可一键还原）

## When to Use

- Steam 下载速度极慢（几 KB/s ~ 几百 KB/s）或忽快忽慢
- 换下载地区 / 暂停恢复无效时
- 不想装任何第三方加速客户端

## Usage

脚本位置：`scripts/boost.ps1`（纯 ASCII 输出，避免 PS5.1 编码问题）

```powershell
# 模式 1：只测速 + 打印推荐（不改 hosts，无需管理员）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/boost.ps1 -List

# 模式 2：用 -List 结果直接写 hosts（触发 UAC，需用户点"是"）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/boost.ps1 -Overrides "client-download.steampowered.com=23.x.x.x,media.steampowered.com=104.x.x.x" -Pause

# 模式 3：不带 -List 也不带 -Overrides：测速 + 自动写 hosts（一条龙，会弹 UAC）

# 模式 4：还原 hosts 备份
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/boost.ps1 -Restore
```

## Agent 调用流程

1. 先跑 `-List`（耗时 1~2 分钟，bash timeout 给 300s），拿到输出里的 "Recommended hosts entries"
2. 把推荐条目拼成 `domain=ip,domain=ip` 格式传给 `-Overrides` 再跑一次
3. **跑之前告知用户会弹 UAC 窗口，请点"是"**
4. 写完后提醒用户：**完全退出 Steam（托盘图标右键 → 退出）再重开**，Steam 自己会缓存 DNS，不重启不生效
5. 脚本已自动执行 `ipconfig /flushdns`；写入结果同时记录在 `%TEMP%\steam-cdn-boost-result.txt`

## Notes

- hosts 备份在 `C:\Windows\System32\drivers\etc\hosts.steamcdn.bak`，`-Restore` 一键还原
- 只写下载相关域名（client-download / media / cdn.*），不碰登录和社区，登录不受影响
- 写入的块有 `# BEGIN STEAM-CDN-BOOST` / `# END STEAM-CDN-BOOST` 标记，重复写入会自动替换旧块
- CDN 好 IP 会变化，过几周下载又变慢就重跑一次
- 写入失败时检查杀毒软件是否锁定了 hosts 文件
- Steam 的下载客户端遵守系统 hosts，所以该方法对 Steam 有效
