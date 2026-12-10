# lazycat-vuetorrent

VueTorrent 是这个 LPK 的网页界面，qBittorrent 负责下载和做种。`make update` 检查 qBittorrent 的 LinuxServer 镜像、VueTorrent 前端和 vuetorrent-backend 的稳定发行版。

每位懒猫用户有独立的任务、配置和下载文件。登录懒猫后点开 VueTorrent 即可管理自己的任务。部署时可以留空 WebUI 管理密码，懒猫会为该实例生成稳定的独立密码。需要从微服本机以 `admin` 直连时，可在部署设置中指定至少 12 个字符的密码。升级会沿用已设置的密码、原有任务、续传数据及 `/home/Downloads` 路径。GitHub 令牌可选。

qBittorrent 使用宿主网络接受 BT 的 TCP 和 UDP 连接。BT 入站端口留空时，首次启动在 49152–65535 中选取空闲端口，此后优先复用。可以在 VueTorrent 的连接设置中查看实际端口。路由器已有转发规则时，在懒猫部署设置中指定同一 BT 端口，例如旧版使用的 6881，并将 TCP、UDP 都转发到微服。手动指定的端口冲突时，实例停止启动并在日志中提示。

WebUI 的管理端口绑定微服本机的 `127.0.0.1`。已有配置按原值使用，包括旧版留下的免密网段。可在 VueTorrent 的「设置 → WebUI → 身份验证」中启用、修改或关闭免密网段，设置会跨重启和升级保留。网段匹配使用 qBittorrent 实际看到的连接来源。经 VueTorrent 后端转发时，该来源是本机回环地址。

从懒猫点开应用时，入口会核对登录用户与实例所有者。VueTorrent 首次查询 qBittorrent 版本时，入口在服务端为请求附上实例凭据，浏览器取得 qBittorrent 签发的会话 Cookie。这个登录流程独立于免密网段设置。路由器只需转发 BT 端口。

懒猫应用也可以通过网关代表实例所有者访问 VueTorrent 的完整接口。使用官方「懒猫电影搜索」技能时，在 Hermes 调用环境设置 `VUETORRENT_PKG_ID=com.github.moonfruit.vuetorrent`，代理凭据沿用 Hermes 工作区配置。要让技能免密调用，在 VueTorrent 的「设置 → WebUI → 身份验证」启用本机免密。此选项在重启和升级后保留，打开后微服本机上能连接 WebUI 端口的其他进程也可免密访问。

LPK 的前三段跟随镜像内的 qBittorrent 版本。同一 qBittorrent 版本下，前端、后端或 LinuxServer 镜像更新时，第四段修订号加一。同批更新只加一次。例如 `5.3.1 → 5.3.1.1 → 5.3.2`。后端按包中指定的 VueTorrent 标签下载前端。
