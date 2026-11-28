# Seq

Seq 接收和查询结构化日志。LPK 使用 Datalust 的 Seq 和 GELF 输入镜像，日志与账号保存在实例的 `/lzcapp/var/data`。

## 首次登录

使用 Seq 的那位懒猫管理员应首先打开应用，通过懒猫 OIDC 登录。新装的 Individual 实例会将唯一的 Seq 管理员席位分配给这个身份。其他懒猫管理员拥有打开入口的权限，多人查看日志需要相应的 Seq 多用户许可。日志发送端不占用网页用户席位。[Seq 许可说明](https://datalust.co/pricing)

升级时继续使用同一懒猫账号。LPK 会在 Seq 对外提供服务前更新变更的 OIDC 客户端密钥。配置失败时可在 Seq 服务日志中查看 `[lzc-setup]` 消息。

## 写入日志

| 来源 | 微服端口 | 用法 |
| --- | --- | --- |
| HTTP | TCP 5341 | 向 `/ingest/clef` 发送 CLEF 事件。启用写入密钥后，发送端在 `X-Seq-ApiKey` 请求头中携带具有 Ingest 权限的密钥。 |
| GELF | UDP 12201 | 将应用的 GELF 输出指向微服的 UDP 端口。收集器通过内部网络转发给 Seq。 |

默认接收来自能访问这两个入站端口的日志发送端。网页管理员权限适用于查询和管理操作。包内 GELF 收集器使用 Seq 默认的内网写入配置。[HTTP 写入](https://datalust.co/docs/posting-raw-events) · [GELF 输入](https://datalust.co/docs/using-gelf)

## 版本

LPK 主版本跟随 `datalust/seq` 的稳定镜像标签。仅 `datalust/seq-input-gelf` 更新时递增第四段修订号，两者同时更新时使用新的 Seq 主版本。发布工作流用待发布的 LPK 在 `linux/amd64` 上验证首次登录、日志写入，以及升级并轮换 OIDC 密钥后的账号和数据。
