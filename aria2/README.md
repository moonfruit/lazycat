# AriaNg

适用于 x86-64 懒猫微服。打开应用后，AriaNg 通过当前域名的 `/jsonrpc` 连接本人的 aria2 实例。下载保存在当前用户文稿的 `Downloads` 目录。外部 RPC 客户端可在已登录的应用域名下打开 `/instance.json` 获取本实例的密钥。

包版本前三段跟随 aria2。同一 aria2 版本下，AriaNg 前端归档、aria2 或 crond 镜像版本标签的变更会递增第四段。构建按 `ariang.lock` 下载并校验 [AriaNg 官方 Release](https://github.com/mayswind/AriaNg/releases)，再使用仓库登记的两个 GHCR 镜像。
