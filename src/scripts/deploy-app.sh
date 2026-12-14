#!/usr/bin/env bash
#
# Развёртывание стека приложения (Docker Swarm).
# Запускается ХОСТЕ с доступом к vagrant (проект DO9_Monitoring).
#
# Заливает compose-файл, nginx.conf и init.sql на manager01 в /vagrant и
# вызывает docker stack deploy. Имя стека можно переопределить:
#   STACK_NAME=myapp ./deploy-app.sh
# По умолчанию do7 — сеть do7_default создаётся именно этим стеком.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

STACK_NAME="${STACK_NAME:-do7}"

log() {
    printf '\n==> %s\n' "$*"
}

log "Проверка: manager01 доступен"
vagrant status manager01 | grep -q "running" || {
    echo "manager01 не запущен. Выполни vagrant up" >&2
    exit 1
}

log "Загрузка compose-файла и зависимостей на manager01"
vagrant upload src/docker-compose.swarm.yml /vagrant/docker-compose.swarm.yml manager01
vagrant ssh manager01 -c "mkdir -p /vagrant/nginx /vagrant/database"
vagrant upload src/nginx/nginx.conf /vagrant/nginx/nginx.conf manager01
vagrant upload src/database/init.sql /vagrant/database/init.sql manager01

log "docker stack deploy ${STACK_NAME}"
vagrant ssh manager01 -c "cd /vagrant && docker stack deploy -c docker-compose.swarm.yml ${STACK_NAME}"

log "Готово. Состояние стека:"
vagrant ssh manager01 -c "docker service ls | grep ${STACK_NAME}"