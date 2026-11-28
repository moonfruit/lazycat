# Bambu Studio

在 x86-64 懒猫微服上打开应用，可通过浏览器使用 Bambu Studio。微服用户共用一个桌面、项目和打印机配置。镜像将用户配置保存在 `/config`，对应实例的 `/lzcapp/var/config`。

LPK 的四段版本取自 Bambu Studio，例如 LinuxServer 镜像 `v02.09.02.62-ls181` 对应 `2.9.2.62`。定时任务检查 LinuxServer 的稳定 Release。每个应用版本保留首次发布的完整镜像标签，同一应用版本的后续 `-ls` 重建会跳过。

发布检查在 amd64 上启动浏览器桌面，通过切片一个 10 mm 立方体验证 G-code 生成，并使用同一配置卷重新创建容器验证设置保留。
