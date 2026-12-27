# Cowbird 自动部署

适用于已有的单文件 Compose 部署。目标机需要 Linux x86_64、Docker Compose v2、OpenSSH、Python 3 和可直连的 SSH 端口。使用当前管理 Docker 的普通用户。配置前先备份数据，确认工作目录的 .env、端口、挂载和环境变量能复现线上设置。脚本只会核对 /data 绑定目录和容器名，不会复制启动时临时传入的环境变量。

先合并浏览器镜像修复 #1 和本部署工作流。在目标机的最新 main 检出目录运行：

```sh
bash deploy/setup.sh
```

输入 SSH 直连域名或 IPv4 和端口。普通 Cloudflare 代理域名不适用。脚本会列出运行中的容器。输入 Cowbird 的实际容器名，脚本按 Compose 标签读取服务名并核对容器 ID，必要时安装 gh 并提示 GitHub 授权。仓库管理员用于配置 cowbird-production 环境（仅 main）、写入四项环境密钥、打开仓库变量 COWBIRD_DEPLOY 并触发首次 CI。临时私钥在退出时删除。重复运行会轮换专用密钥。若配置过程失败，确认变量状态后重试。

## 发布

main 推送或手动触发 main CI 时，测试通过后构建 full 镜像，在隔离网络中启动一次 Chromium。Runner 核对 SSH 主机公钥，使用专用密钥上传压缩包（上限 1 GiB）。目标机使用 restrict 和固定接收脚本，拒绝交互 shell 和端口转发。持有部署权限的人可以替换应用代码并读取应用数据，须保护 main 和工作流变更权限。

接收脚本校验摘要和版本，复用现有 Compose 文件并加载 ~/.local/share/cowbird-deploy/image.yml，强制启用 init。重建会短暂中断服务。Compose 就绪和容器内 /health 检查失败时尝试恢复 previous 镜像，CI 仍标为失败。断电、磁盘耗尽以及数据格式变更不保证能回滚。旧镜像可能占用磁盘，请留意 docker system df。

## 维护

- 暂停自动部署：将仓库变量 COWBIRD_DEPLOY 改为 disabled。撤销权限还需从 authorized_keys 删除带 cowbird-ci 注释的专用行并删除环境密钥。
- 查看运行记录：GitHub Actions → CI → deploy。服务日志用 docker logs <容器名>。
- 仅重启当前版本用 docker restart <容器名>。单独运行原始 compose up 可能覆盖 CI 选择的镜像。
- 接收脚本更新后，审核新版本并重新运行安装脚本。测试入口为 bash test/deploy.sh，以模拟 Docker 验证上线、回滚、重复发布和拒绝路径。
