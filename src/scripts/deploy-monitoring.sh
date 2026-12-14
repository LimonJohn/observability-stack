#!/usr/bin/env bash
#
# Развёртывание стека мониторинга: Prometheus, Loki, promtail, node_exporter,
# cAdvisor, blackbox_exporter. Запускается ХОСТЕ с доступом к vagrant.
#
# Предусловие: стек приложения поднят (сеть do7_default существует).
# Заливает конфиги в /vagrant/monitoring и вызывает:
#   docker stack deploy -c docker-compose.monitoring.yml monitoring

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

STACK_NAME="${STACK_NAME:-monitoring}"

log() {
    printf '\n==> %s\n' "$*"
}

log "Проверка: manager01 доступен"
vagrant status manager01 | grep -q "running" || {
    echo "manager01 не запущен. Выполни vagrant up" >&2
    exit 1
}

log "Подготовка конфигов (подстановка секретов Alertmanager)"
# Секреты Alertmanager (SMTP-пароль, Telegram bot-token) лежат вне git в
# alertmanager.env. Копируем дерево во временный каталог и подставляем значения
# в шаблон alertmanager.yml, чтобы в репозитории оставался только шаблон с
# плейсхолдерами, а реальные креды уезжали на manager01 и никуда больше.
ENV_FILE="src/monitoring/alertmanager/alertmanager.env"
if [[ ! -f "${ENV_FILE}" ]]; then
    echo "Не найден ${ENV_FILE}: скопируй alertmanager.env.example и заполни." >&2
    exit 1
fi
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT
cp -r src/monitoring "${STAGE_DIR}/monitoring"

set -a
# shellcheck disable=SC1090
source "${ENV_FILE}"
set +a
envsubst < "${STAGE_DIR}/monitoring/alertmanager/alertmanager.yml" \
    > "${STAGE_DIR}/monitoring/alertmanager/alertmanager.yml.rendered"
mv "${STAGE_DIR}/monitoring/alertmanager/alertmanager.yml.rendered" \
    "${STAGE_DIR}/monitoring/alertmanager/alertmanager.yml"
rm -f "${STAGE_DIR}/monitoring/alertmanager/alertmanager.env"

log "Загрузка каталога мониторинга на manager01"
# Заливаем всё дерево одном командой, а не пофайлово. vagrant upload для
# каталога добавляет к источнику "/.", то есть уезжает именно содержимое, без
# лишней вложенности. Любой новый файл в src/monitoring (например, правила
# алертов или провижининг Grafana) попадает на manager01 сам - не нужно
# дописывать очередную строку загрузки и не забывать про это.
vagrant ssh manager01 -c "rm -rf /vagrant/monitoring && mkdir -p /vagrant/monitoring"
vagrant upload "${STAGE_DIR}/monitoring" /vagrant/monitoring manager01

log "Удаление старого стека ${STACK_NAME} (Docker Config неизменяемы)"
vagrant ssh manager01 -c "docker stack rm ${STACK_NAME} 2>/dev/null || true"

log "Ожидание удаления configs стека"
for attempt in $(seq 1 60); do
    remaining=$(vagrant ssh manager01 -c \
        "docker config ls --format '{{.Name}}'" 2>/dev/null | tr -d '\r' | grep -c "^${STACK_NAME}_" || true)
    [[ "${remaining}" == "0" ]] && break
    sleep 2
done

log "docker stack deploy ${STACK_NAME}"
vagrant ssh manager01 -c "cd /vagrant/monitoring && docker stack deploy -c docker-compose.monitoring.yml ${STACK_NAME}"

log "Готово. Состояние стека:"
vagrant ssh manager01 -c "docker service ls | grep ${STACK_NAME}"