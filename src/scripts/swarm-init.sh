#!/usr/bin/env bash
#
# Инициализация Docker Swarm на менеджере.
# Запускается provisioner'ом Vagrant на manager01 от пользователя vagrant.
#
# Скрипт идемпотентен: если нода уже в кластере, повторный прогон ничего не ломает.
# Токен воркеры забирают сами по ssh, см. swarm-join.sh.

set -euo pipefail

log() {
    printf '\n==> %s\n' "$*"
}

if docker info --format '{{.Swarm.LocalNodeState}}' 2>/dev/null | grep -qx active; then
    log "Swarm уже инициализирован, пропускаю"
    # Метку ставим всегда: provisioner могло прерваться до её установки.
    # Имя ноды, а не self: на этой версии Docker self в node update не резолвится.
    docker node update --label-add role=manager "$(hostname)"
    docker node ls
    exit 0
fi

# Advertise-addr приходит статикой от Vagrantfile - как и SWARM_MANAGER_ADDR
# у воркеров. Динамику (route get / DHCP) не используем: у менеджера два
# интерфейса в одной подсети, дефолтный маршрут уходит на eth0, и после ребута
# адрес ноды в кластере перестаёт совпадать с реальным.
ADVERTISE_ADDR="${SWARM_ADVERTISE_ADDR:-}"

if [[ -z "${ADVERTISE_ADDR}" ]]; then
    echo "Не передана переменная SWARM_ADVERTISE_ADDR" >&2
    exit 1
fi

log "Инициализация Swarm на ${ADVERTISE_ADDR}"
docker swarm init --advertise-addr "${ADVERTISE_ADDR}"

# Метка role нужна для placement.constraints в compose-файлах: nginx и Portainer
# закреплены на менеджере, потому что конфиг nginx приходит биндом с его файловой
# системы, а именованный том Portainer локален для узла. Без метки constraint
# со значением role не совпадёт ни с одной нодой и стек не поднимется.
log "Проставляю метки нодам"
docker node update --label-add role=manager "$(hostname)"

log "Swarm инициализирован"
docker node ls
docker swarm join-token worker