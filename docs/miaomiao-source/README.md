# 喵喵私有商店静态软件源调研

2026-11-27 使用喵喵商店客户端 0.1.75 验证：自建只读 LPK 软件源无需安装喵喵商店服务端。普通 HTTP 文件服务提供一份完整的 v2 JSON 索引和里面引用的 LPK，客户端即可同步目录、查看版本，并将包的直链交给懒猫安装流程。需要订阅密码、按用户分组展示应用或通过网页管理版本时，可以使用喵喵服务端。[官方项目说明](https://github.com/lazycat-contrib/lazycat-community-appstore#readme)

## 默认源怎样提供应用

默认源的订阅路径是 `/source/v2/index.json`。本次取得的 JSON 声明 `schema` 为 `lazycat.appstore.source.v2`，生成于 2026-11-27 09:46:08 UTC，含 118 个分类和 896 个应用。新版客户端优先请求 Protobuf 轻量目录，并支持读取完整 JSON。静态源可以采用本次验证过的完整 JSON 形式，把版本信息放入索引。[默认源](https://apps.pushcat.eu.org/source/v2/index.json) · [客户端 0.1.75 发布说明](https://github.com/lazycat-contrib/lazycat-community-appstore/releases/tag/client-v0.1.75) · [服务端 0.1.81 发布说明](https://github.com/lazycat-contrib/lazycat-community-appstore/releases/tag/server-v0.1.81)

以快照中的 Levelrail 1.5.13 为例，版本记录的 `downloadUrl` 指向商店的 `/api/v1/apps/933/versions/5597/download`，`upstreamDownloadUrl` 指向 GitHub Release 的 LPK。自建静态源可以直接把 `downloadUrl` 填成自己托管的 LPK 绝对地址。下面的样例只提供这一个下载地址。

## 静态源样例

[index.example.json](index.example.json) 是隔离测试中实际返回给客户端的完整文件。部署时把它发布到 `/source/v2/index.json`，并将文件中的 `http://127.0.0.1:8091` 统一换成微服可以访问的源地址。用 Caddy 等静态文件服务即可提供这两个路径：

```text
/source/v2/index.json
/packages/httpbin-0.9.2.lpk
```

| 索引字段 | 本仓库生成索引时如何取值 |
| --- | --- |
| `schema`、`baseUrl`、`site.sourceUrl` | 使用上面的 v2 标识、源站地址和完整订阅地址。样例使用空的 `categories`。 |
| `apps[].id`、`slug`、`packageId`、`name` | 为每个应用分配稳定的数值 ID 和 slug，包 ID 和名称取自打包元数据。HttpBin 的包 ID 为 `com.github.moonfruit.httpbin`。 |
| `apps[].createdAt`、`updatedAt` | 样例使用带时区的 RFC 3339 时间。生成索引时可保留首次收录时间，在应用内容发生变化时更新 `updatedAt`。 |
| `latestVersion`、`versions[]` | 前者放当前版本对象，后者放版本列表。单版本应用的两处记录相同。 |
| `version`、`sourceType`、`downloadUrl`、`sha256`、`size` | 自托管包的样例使用 `LOCAL` 和 LPK 绝对直链。版本取自包元数据，SHA-256 和字节数取自最终分发的 LPK。 |

仓库内的元数据有两种现成例子：HttpBin 在 `lzc-manifest.yml` 中声明包 ID 和版本，HAOS 在 `package.yml` 中声明。若要批量生成索引，应按各应用实际打包的元数据取值。若只供家庭或内网使用，索引和包下载地址都应处于预期的访问范围内。[HttpBin 清单](../../httpbin/lzc-manifest.yml) · [HAOS 包元数据](../../haos/package.yml)

## 实测结果与真机验证边界

测试使用官方客户端 0.1.75、BusyBox 的静态 HTTP 服务和仓库当时构建的 `httpbin/app.lpk`。两者运行在同一隔离容器中，未连接微服。测试包为 HttpBin 0.9.2，共 9,107 字节，完整 SHA-256 见样例。

| 操作 | 观测结果 |
| --- | --- |
| 同步静态源 | 客户端返回 `lastAppCount: 1` 和 `lastInstallableCount: 1`。 |
| 打开应用详情与版本列表 | 两处均返回 `com.github.moonfruit.httpbin` 对应的 0.9.2 版本信息，版本记录包含静态 LPK 直链。 |
| 调用客户端安装入口 | 客户端安装历史记录了样例中的 `downloadUrl` 和 SHA-256。进入懒猫安装流程后，因隔离容器缺少 `/lzcapp/run/certs/app.crt`，返回 `INSTALL_FAILED`。另行从静态地址下载的文件与样例 SHA-256 一致。 |

时间字段会影响 0.1.75 的安装入口。测试中同时省略应用的 `createdAt` 和 `updatedAt` 时，同步和浏览仍然成功，但安装返回 `APP_LOAD_FAILED`。在同一份简化索引中仅补上 `createdAt`，请求就能进入懒猫安装流程。随文样例保留了两个字段。

后续改造的真机验收项是：微服订阅实际部署的源地址后，由喵喵客户端发起安装，确认系统能从该直链取得 LPK，并在已安装列表中看到对应包 ID 和版本。若要支持升级，再用同一包 ID 发布第二个版本，验证客户端能识别并完成更新。
