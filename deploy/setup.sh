#!/usr/bin/env bash
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
source "$here/receive.sh"
repo=yanshiqwq/cowbird
envname=cowbird-production
[[ $EUID != 0 && "$HOME" =~ ^/home/[a-zA-Z0-9_.-]+$ ]] || die '请用管理该容器的普通 SSH 用户执行'
for bin in docker ssh-keygen flock python3 curl; do command -v "$bin" >/dev/null || die "缺少 $bin"; done
[[ $(uname -m) == x86_64 ]] || die '仅支持 x86_64'
docker compose up --help | grep -q -- '--wait-timeout' || die '需要支持 --wait-timeout 的 Compose v2'
docker ps --format 'table {{.Names}}\t{{.Image}}'
read -rp 'Cowbird 容器名 [cowbird-daemon]: ' container
check_stack
echo "Compose 文件 $file，数据目录 $data"
read -rp '直连 SSH 主机名或 IPv4（不经过普通 Cloudflare 代理）: ' host
read -rp '公网 SSH 端口 [22]: ' port
port=${port:-22}
[[ "$host" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ && "$port" =~ ^[1-9][0-9]{0,4}$ && $port -le 65535 ]] || die '地址或端口无效'
python3 - "$host" <<'PY'
import ipaddress,socket,sys
for info in socket.getaddrinfo(sys.argv[1],None):
    ip=ipaddress.ip_address(info[4][0])
    if not ip.is_global or ip in ipaddress.ip_network("172.64.0.0/13"):
        sys.exit("地址指向内网或已知 Cloudflare 网段，请使用直连地址")
PY
hostkey=$(awk 'NR==1 && $1=="ssh-ed25519"{print $1,$2}' /etc/ssh/ssh_host_ed25519_key.pub)
[[ -n "$hostkey" ]] || die '未找到 Ed25519 主机公钥'
if ! command -v gh >/dev/null; then sudo apt-get update && sudo apt-get install -y gh; fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if ! gh auth status --hostname github.com >/dev/null 2>&1; then
  export GH_CONFIG_DIR="$tmp/gh"
  gh auth login --hostname github.com --git-protocol https --web
fi
api="repos/$repo"
[[ $(gh api "$api" --jq .permissions.admin) == true ]] || die '需要仓库管理员权限'
envapi="$api/environments/$envname"
if ! gh api "$envapi" >/dev/null 2>&1; then
  printf '%s' '{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}' |
    gh api -X PUT "$envapi" --input - >/dev/null
fi
[[ $(gh api "$envapi" --jq .deployment_branch_policy.custom_branch_policies) == true ]] || die '请将 cowbird-production 环境设为仅允许 main 分支'
policies="$envapi/deployment-branch-policies"
if [[ $(gh api "$policies" --jq .total_count) == 0 ]]; then
  gh api -X POST "$policies" -f name=main -f type=branch >/dev/null
fi
[[ $(gh api "$policies" --jq '.total_count==1 and .branch_policies[0].name=="main" and .branch_policies[0].type=="branch"') == true ]] || die '生产环境需要仅允许 main 分支'
ssh-keygen -q -t ed25519 -N '' -C cowbird-ci -f "$tmp/key"
mkdir -p "$state" "$HOME/.ssh"
chmod 700 "$state" "$HOME/.ssh"
printf '%s\n' "$container" > "$state/container"
install -m 700 "$here/receive.sh" "$state/receive.sh"
auth="$HOME/.ssh/authorized_keys"
touch "$auth"
chmod 600 "$auth"
[[ ! -L "$auth" ]] || die '请手动检查 authorized_keys 软链接'
gh variable set COWBIRD_DEPLOY -R "$repo" --body disabled
secret() { gh secret set "$1" -R "$repo" --env "$envname"; }
printf '%s' "$(id -un)@$host" | secret COWBIRD_TARGET
printf '%s' "$port" | secret COWBIRD_PORT
printf '%s' "$hostkey" | secret COWBIRD_HOST_KEY
secret COWBIRD_KEY < "$tmp/key"
python3 - "$auth" "$state/receive.sh" "$tmp/key.pub" <<'PY'
import pathlib,sys,os,tempfile
p,cmd,key=map(pathlib.Path,sys.argv[1:])
prefix=f'restrict,command="{cmd}" '
lines=[s for s in p.read_text().splitlines() if not (s.startswith(prefix) and s.endswith(' cowbird-ci'))]
with tempfile.NamedTemporaryFile('w',dir=p.parent,delete=False) as out:
    out.write('\n'.join(lines+[prefix+key.read_text().strip()])+'\n')
os.replace(out.name,p)
PY
gh variable set COWBIRD_DEPLOY -R "$repo" --body enabled
gh workflow run ci.yml -R "$repo" --ref main
echo "已触发 main CI，请查看 https://github.com/$repo/actions/workflows/ci.yml"
