#!/usr/bin/env bash
set -euo pipefail
umask 077
state="$HOME/.local/share/cowbird-deploy"
die() { echo "$*" >&2; exit 1; }

check_stack() {
  container=${container:-cowbird-daemon}
  [[ "$container" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || die '容器名无效'
  service=$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.service" }}' "$container")
  [[ "$service" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ ]] || die '未检测到 Compose 服务标签，请先核对启动方式'
  project=$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project" }}' "$container")
  local files
  files=$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project.config_files" }}' "$container")
  file=${files%%,*}
  [[ "$file" == /* && -f "$file" && -n "$project" ]] || die '需要已有 Compose 部署'
  [[ "$files" == "$file" || "$files" == "$file,$state/image.yml" ]] || die '检测到自定义 Compose 覆盖，请先核对'
  cd "$(dirname "$file")"
  compose=(docker compose -p "$project" -f "$file")
  data=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Source}}{{end}}{{end}}' "$container")
  [[ -d "$data" ]] || die '找不到原 /data'
  "${compose[@]}" config --format json | python3 -c '
import json, os, sys
s=json.load(sys.stdin)["services"][sys.argv[2]]
v=[v for v in s["volumes"] if v["target"]=="/data"]
if len(v)!=1 or v[0]["type"]!="bind" or not os.path.samefile(v[0]["source"],sys.argv[1]):
    sys.exit("数据挂载变化，取消部署")
if s.get("container_name",sys.argv[3])!=sys.argv[3]: sys.exit("容器名称不匹配")
' "$data" "$service" "$container"
  local expected actual
  expected=$(docker inspect -f '{{.Id}}' "$container")
  actual=$("${compose[@]}" ps -aq --no-trunc "$service")
  [[ -n "$expected" && "$actual" == "$expected" ]] || die 'Compose 服务与容器不匹配或有多个副本'
}

activate() {
  printf 'services:\n  "%s":\n    image: %s\n    init: true\n' "$service" "$1" > "$state/image.yml.tmp" || return 1
  mv "$state/image.yml.tmp" "$state/image.yml" || return 1
  "${compose[@]}" -f "$state/image.yml" up -d --no-deps --no-build --pull never --wait --wait-timeout 90 "$service" || return 1
  [[ $(docker inspect -f '{{.Image}}' "$container") == "$2" ]] || return 1
  docker exec "$container" node -e "fetch('http://127.0.0.1:8787/health',{signal:AbortSignal.timeout(5000)}).then(r=>process.exit(r.ok?0:1))"
}

switch_image() {
  local old
  old=$(docker inspect -f '{{.Image}}' "$container")
  [[ "$old" != "$1" ]] || return 0
  docker tag "$old" cowbird-local:previous
  docker tag "$1" cowbird-local:current
  if activate cowbird-local:current "$1"; then echo "已部署 $revision"; return 0; fi
  echo '更新失败，恢复旧镜像' >&2
  activate cowbird-local:previous "$old" || die '回滚失败，请检查容器日志'
  return 1
}

receive() {
  local cmd=${SSH_ORIGINAL_COMMAND:-}
  if [[ -f "$state/container" ]]; then read -r container < "$state/container"; fi
  exec 9>"$state/lock"
  flock -w 20 9 || die '正在部署'
  if [[ "$cmd" == status ]]; then check_stack; echo ready; return; fi
  [[ "$cmd" =~ ^deploy\ ([0-9a-f]{40})\ ([0-9a-f]{64})$ ]] || die '拒绝未知命令'
  revision=${BASH_REMATCH[1]}
  local digest=${BASH_REMATCH[2]} id
  check_stack </dev/null
  tmp=$(mktemp -d "$state/upload.XXXXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  timeout 900 head -c 1073741824 > "$tmp/image.gz"
  printf '%s  %s\n' "$digest" "$tmp/image.gz" | sha256sum -c -
  id=$(docker load -i "$tmp/image.gz" | sed -n 's/^Loaded image ID: //p')
  [[ "$id" =~ ^sha256:[0-9a-f]{64}$ ]] || die '镜像 ID 无效'
  [[ $(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$id") == "$revision" ]] || die '版本不符'
  switch_image "$id"
}
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then receive; fi
