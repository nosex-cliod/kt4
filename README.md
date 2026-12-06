# devops-final

Node.js-приложение с полным DevOps-циклом: Docker, Prometheus + Grafana, GitHub Actions, Ansible.

## Маршруты

| Маршрут | Ответ |
|---|---|
| `GET /` | `DevOps Final Project` |
| `GET /health` | `{ "status": "ok" }` |
| `GET /metrics` | метрики Prometheus (`collectDefaultMetrics`, `http_requests_total`) |

## 0. Проверка готовности системы

```bash
chmod +x scripts/*.sh
./scripts/check-system.sh              # проверить и доустановить недостающее
./scripts/check-system.sh --check-only # только проверить
```

Скрипт идемпотентен: проверяет Docker, Compose, Node.js 20, Ansible, git, curl, jq, gh,
порты 3000/3001/9090, место на диске, и ставит только то, чего нет (Debian/Ubuntu).

## 1. Приложение и Docker

```bash
npm install            # создаст package-lock.json — закоммитьте его
npm run lint && npm test
docker compose up -d --build
```

Проверка:

```bash
curl localhost:3000/
curl localhost:3000/health
curl localhost:3000/metrics | head
curl -s localhost:9090/api/v1/targets | jq '.data.activeTargets[] | {job: .labels.job, health}'
# Grafana: http://localhost:3001  (admin / admin)
```

В Grafana добавьте источник данных Prometheus: URL `http://prometheus:9090`.

## 2. CI/CD

`.github/workflows/ci-cd.yml`: `lint` → `test` (сервис `postgres:16-alpine` с health check) →
`build-and-push` (только push в `main`, образ в `ghcr.io` с тегами `latest` и хэшем коммита).

Репозиторий, ветка `develop`, branch protection и PR создаёт скрипт:

```bash
gh auth login
./scripts/setup-github.sh
gh pr checks --watch
gh pr merge --merge
```

## 3. Ansible

```bash
ansible-playbook ansible/deploy.yml -K -e github_owner=<ваш-логин-в-нижнем-регистре>
ansible-playbook ansible/deploy.yml -K -e github_owner=<ваш-логин-в-нижнем-регистре>   # повторно: changed=0
```

Плейбук: ставит Docker (если нет), создаёт `/opt/devops-final`, копирует `docker-compose.yml`
и `prometheus.yml`, получает образ (pull из ghcr.io, при неудаче — локальная сборка) и
выполняет `docker compose up -d`. На втором запуске все задачи `ok`, `changed=0`.

Если пакет в ghcr.io приватный, сделайте его Public (Packages → devops-final → Package settings).
