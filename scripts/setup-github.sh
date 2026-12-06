#!/usr/bin/env bash
# =============================================================================
# setup-github.sh — создание репозитория на GitHub, ветки develop,
# branch protection для main и PR develop -> main.
# Идемпотентный: повторный запуск пропускает уже сделанное.
#
# Требуется: git, gh (gh auth login). Запускать из корня репозитория.
#   ./scripts/setup-github.sh [имя-репозитория]
# =============================================================================
set -euo pipefail

REPO_NAME="${1:-devops-final}"

command -v gh  >/dev/null || { echo "Нужен gh: ./scripts/check-system.sh"; exit 1; }
command -v git >/dev/null || { echo "Нужен git"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Выполните: gh auth login"; exit 1; }

OWNER="$(gh api user --jq .login)"
OWNER_LC="$(echo "$OWNER" | tr '[:upper:]' '[:lower:]')"
FULL="$OWNER/$REPO_NAME"

# --- git ---
[ -d .git ] || git init -b main >/dev/null
git checkout -B main >/dev/null 2>&1 || true

# подставляем владельца образа в docker-compose.yml
if grep -q 'ghcr.io/OWNER/' docker-compose.yml; then
  sed -i "s#ghcr.io/OWNER/#ghcr.io/${OWNER_LC}/#" docker-compose.yml
  echo "docker-compose.yml: образ ghcr.io/${OWNER_LC}/devops-final:latest"
fi

git add -A
git diff --cached --quiet || git commit -m "Initial commit: devops-final" >/dev/null

# --- репозиторий (публичный: branch protection и ghcr доступны бесплатно) ---
if gh repo view "$FULL" >/dev/null 2>&1; then
  echo "Репозиторий $FULL уже существует"
  git remote get-url origin >/dev/null 2>&1 || git remote add origin "https://github.com/$FULL.git"
else
  gh repo create "$FULL" --public --source=. --remote=origin
fi

# --- первый пуш main и ветка develop ---
git push -u origin main
git checkout -B develop >/dev/null 2>&1
git push -u origin develop

# --- branch protection для main ---
# Нужны зелёные проверки lint и test и PR перед мержем.
# Проверки появятся в списке после первого запуска workflow (он запускается пушем выше).
echo "Настраиваю branch protection для main..."
gh api -X PUT "repos/$FULL/branches/main/protection" --input - >/dev/null <<'JSON'
{
  "required_status_checks": { "strict": true, "contexts": ["lint", "test"] },
  "enforce_admins": false,
  "required_pull_request_reviews": {
    "required_approving_review_count": 0
  },
  "restrictions": null
}
JSON
echo "Branch protection включён"

# --- пакет ghcr.io должен быть публичным, чтобы Ansible мог сделать docker pull ---
echo "После первого пуша в main откройте Packages -> devops-final -> Package settings"
echo "и сделайте пакет Public (иначе docker pull на другой машине потребует логин)."

# --- PR develop -> main ---
if [ -z "$(gh pr list --head develop --base main --json number --jq '.[0].number')" ]; then
  # для PR нужен хотя бы один коммит отличия
  if [ "$(git rev-list --count main..develop)" -eq 0 ]; then
    git commit --allow-empty -m "Open PR develop -> main" >/dev/null
    git push origin develop
  fi
  gh pr create --base main --head develop \
    --title "Release: develop -> main" \
    --body "Проверка CI/CD: lint -> test, затем после мержа build-and-push."
else
  echo "PR develop -> main уже открыт"
fi

echo
echo "Готово. Дождитесь зелёных проверок и смержите PR:"
echo "  gh pr checks --watch"
echo "  gh pr merge --merge"
