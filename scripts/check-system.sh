#!/usr/bin/env bash
# =============================================================================
# check-system.sh — проверка готовности системы к проекту devops-final.
#
# Идемпотентный: проверяет каждый компонент и устанавливает только то,
# чего не хватает. Повторный запуск на готовой системе ничего не меняет.
#
# Использование:
#   ./scripts/check-system.sh              проверить и доустановить недостающее
#   ./scripts/check-system.sh --check-only только проверить, ничего не ставить
#   ./scripts/check-system.sh --help
#
# Поддерживаются Debian/Ubuntu (apt). На других системах скрипт сообщит,
# что именно нужно поставить вручную.
# =============================================================================
set -uo pipefail

CHECK_ONLY=0
case "${1:-}" in
  --check-only) CHECK_ONLY=1 ;;
  -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
  "") ;;
  *) echo "Неизвестный аргумент: $1"; exit 2 ;;
esac

NODE_MAJOR=20
REQUIRED_PORTS=(3000 3001 9090)
MIN_DISK_GB=5

# ---------- вывод ----------
if [ -t 1 ]; then
  GREEN=$'\033[32m'; RED=$'\033[31m'; YELLOW=$'\033[33m'; RESET=$'\033[0m'
else
  GREEN=""; RED=""; YELLOW=""; RESET=""
fi
OK_COUNT=0; INSTALLED_COUNT=0; FAIL_COUNT=0; WARN_COUNT=0

ok()        { echo "${GREEN}[ OK ]${RESET} $*"; OK_COUNT=$((OK_COUNT+1)); }
installed() { echo "${GREEN}[ +  ]${RESET} $*"; INSTALLED_COUNT=$((INSTALLED_COUNT+1)); }
warn()      { echo "${YELLOW}[WARN]${RESET} $*"; WARN_COUNT=$((WARN_COUNT+1)); }
fail()      { echo "${RED}[FAIL]${RESET} $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }
info()      { echo "       $*"; }

have() { command -v "$1" >/dev/null 2>&1; }

# ---------- привилегии ----------
if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
elif have sudo; then
  SUDO="sudo"
else
  SUDO=""
fi

can_install() {
  [ "$CHECK_ONLY" -eq 0 ] && { [ "$(id -u)" -eq 0 ] || [ -n "$SUDO" ]; }
}

APT_UPDATED=0
apt_install() {
  if [ "$APT_UPDATED" -eq 0 ]; then
    $SUDO apt-get update -qq >/dev/null 2>&1 && APT_UPDATED=1
  fi
  DEBIAN_FRONTEND=noninteractive $SUDO apt-get install -y -qq "$@" >/dev/null 2>&1
}

IS_APT=0
have apt-get && IS_APT=1

# Универсальная схема: проверить -> (если нет) установить -> перепроверить
# ensure <название> <команда-проверки> <функция-установки> [подсказка]
ensure() {
  local name="$1" check="$2" installer="$3" hint="${4:-}"
  if eval "$check" >/dev/null 2>&1; then
    ok "$name"
    return 0
  fi
  if ! can_install; then
    fail "$name — не найден${hint:+ ($hint)}"
    return 1
  fi
  if [ "$IS_APT" -eq 0 ]; then
    fail "$name — не найден; автоустановка поддерживается только для apt, установите вручную"
    return 1
  fi
  info "$name не найден — устанавливаю..."
  $installer
  if eval "$check" >/dev/null 2>&1; then
    installed "$name — установлен"
  else
    fail "$name — не удалось установить"
    return 1
  fi
}

# ---------- установщики ----------
install_basic()  { apt_install ca-certificates curl git jq gnupg; }
install_curl()   { apt_install curl; }
install_git()    { apt_install git; }
install_jq()     { apt_install jq; }

install_docker() {
  apt_install ca-certificates curl
  local tmp; tmp="$(mktemp)"
  if curl -fsSL https://get.docker.com -o "$tmp"; then
    $SUDO sh "$tmp" >/dev/null 2>&1
  fi
  rm -f "$tmp"
}

install_compose() { apt_install docker-compose-plugin; }

install_node() {
  apt_install ca-certificates curl gnupg
  local tmp; tmp="$(mktemp)"
  if curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" -o "$tmp"; then
    $SUDO bash "$tmp" >/dev/null 2>&1
    apt_install nodejs
  fi
  rm -f "$tmp"
}

install_ansible() { apt_install ansible; }

install_gh() {
  # gh есть в репозиториях новых Ubuntu/Debian; иначе — официальный репозиторий GitHub
  apt_install gh && return 0
  local keyring=/etc/apt/keyrings/githubcli-archive-keyring.gpg
  $SUDO mkdir -p -m 755 /etc/apt/keyrings
  curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    | $SUDO tee "$keyring" >/dev/null
  $SUDO chmod go+r "$keyring"
  echo "deb [arch=$(dpkg --print-architecture) signed-by=$keyring] https://cli.github.com/packages stable main" \
    | $SUDO tee /etc/apt/sources.list.d/github-cli.list >/dev/null
  APT_UPDATED=0
  apt_install gh
}

# ---------- проверки ----------
node_ok() {
  have node && [ "$(node -p 'process.versions.node.split(".")[0]')" -ge "$NODE_MAJOR" ]
}

docker_running() { docker info >/dev/null 2>&1 || $SUDO docker info >/dev/null 2>&1; }

start_docker() {
  if have systemctl && [ -d /run/systemd/system ]; then
    $SUDO systemctl enable --now docker >/dev/null 2>&1
  else
    $SUDO service docker start >/dev/null 2>&1
  fi
  # дать демону время подняться
  for _ in 1 2 3 4 5 6 7 8 9 10; do docker_running && return 0; sleep 1; done
  return 1
}

port_in_use() {
  local p="$1"
  if have ss; then
    ss -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "[:.]${p}$"
  elif have lsof; then
    lsof -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1
  else
    return 2
  fi
}

# =============================================================================
echo "== Проверка готовности системы (devops-final) =="
[ "$CHECK_ONLY" -eq 1 ] && echo "Режим: только проверка (--check-only)"
echo

echo "-- Система --"
OS_NAME="$(. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-unknown}" || uname -s)"
ok "ОС: $OS_NAME"
if [ "$(uname -s)" != "Linux" ]; then
  warn "Скрипт рассчитан на Linux; на другой ОС установите компоненты вручную"
fi
if [ "$(id -u)" -ne 0 ] && [ -z "$SUDO" ] && [ "$CHECK_ONLY" -eq 0 ]; then
  warn "Нет root и sudo — автоустановка недоступна, работает только проверка"
fi

# место на диске
avail_gb=$(df -Pk / | awk 'NR==2 {printf "%d", $4/1024/1024}')
if [ "${avail_gb:-0}" -ge "$MIN_DISK_GB" ]; then
  ok "Свободное место на /: ${avail_gb} ГБ"
else
  warn "Мало места на /: ${avail_gb} ГБ (рекомендуется >= ${MIN_DISK_GB} ГБ)"
fi

# сеть
if have curl; then
  if curl -fsS --max-time 8 -o /dev/null https://registry-1.docker.io/v2/ 2>/dev/null \
     || curl -sS --max-time 8 -o /dev/null -w '%{http_code}' https://registry-1.docker.io/v2/ 2>/dev/null | grep -q 401; then
    ok "Доступ к Docker Hub"
  else
    warn "Нет доступа к Docker Hub — образы не скачаются"
  fi
fi

echo
echo "-- Базовые утилиты --"
ensure "curl" "have curl" install_curl
ensure "git"  "have git"  install_git
ensure "jq"   "have jq"   install_jq

echo
echo "-- Docker --"
ensure "Docker" "have docker" install_docker
if have docker; then
  ensure "Docker Compose plugin" "docker compose version" install_compose
  if docker_running; then
    ok "Демон Docker запущен"
  elif can_install; then
    info "Демон Docker не запущен — запускаю..."
    if start_docker; then installed "Демон Docker запущен"; else fail "Не удалось запустить демон Docker"; fi
  else
    fail "Демон Docker не запущен"
  fi

  # доступ без sudo
  if [ "$(id -u)" -ne 0 ]; then
    if docker info >/dev/null 2>&1; then
      ok "Пользователь $USER работает с Docker без sudo"
    elif can_install && [ -n "$SUDO" ]; then
      $SUDO usermod -aG docker "$USER" 2>/dev/null \
        && installed "Пользователь $USER добавлен в группу docker (перелогиньтесь или выполните: newgrp docker)" \
        || warn "Не удалось добавить $USER в группу docker"
    else
      warn "Нет доступа к Docker без sudo (добавьте пользователя в группу docker)"
    fi
  fi
fi

echo
echo "-- Node.js --"
ensure "Node.js >= ${NODE_MAJOR}" "node_ok" install_node
if have node; then info "node $(node -v), npm $(have npm && npm -v || echo '-')"; fi
ensure "npm" "have npm" install_node

echo
echo "-- Ansible --"
ensure "Ansible" "have ansible-playbook" install_ansible
if have ansible-playbook; then info "$(ansible-playbook --version | head -1)"; fi

echo
echo "-- GitHub CLI (для scripts/setup-github.sh) --"
ensure "GitHub CLI (gh)" "have gh" install_gh
if have gh; then
  if gh auth status >/dev/null 2>&1; then
    ok "gh авторизован"
  else
    warn "gh не авторизован — выполните: gh auth login"
  fi
fi

echo
echo "-- Порты --"
for p in "${REQUIRED_PORTS[@]}"; do
  port_in_use "$p"; rc=$?
  if [ "$rc" -eq 2 ]; then
    warn "Не могу проверить порт $p (нет ss/lsof)"
  elif [ "$rc" -eq 0 ]; then
    # занятый порт — не ошибка, если его держит наш стек
    if have docker && docker ps --format '{{.Names}} {{.Ports}}' 2>/dev/null | grep -q "devops-final.*:${p}->"; then
      ok "Порт $p занят стеком devops-final"
    else
      warn "Порт $p занят другим процессом"
    fi
  else
    ok "Порт $p свободен"
  fi
done

echo
echo "-- Файлы проекта --"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
for f in package.json Dockerfile docker-compose.yml prometheus.yml .github/workflows/ci-cd.yml ansible/deploy.yml; do
  if [ -f "$ROOT/$f" ]; then ok "$f"; else warn "нет файла $f"; fi
done

# ---------- итог ----------
echo
echo "== Итог: OK=$OK_COUNT, установлено=$INSTALLED_COUNT, предупреждений=$WARN_COUNT, ошибок=$FAIL_COUNT =="
if [ "$FAIL_COUNT" -gt 0 ]; then
  echo "Система НЕ готова."
  exit 1
fi
echo "Система готова."
exit 0
