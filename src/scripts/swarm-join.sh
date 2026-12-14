#!/usr/bin/env bash
#
# Подключение ноды к Docker Swarm.
# Запускается provisioner'ом Vagrant на worker01 и worker02.
#
# Адрес менеджера приходит переменной окружения SWARM_MANAGER_ADDR от Vagrantfile.
# Токен воркер забирает у менеджера сам по ssh: provisioner'ы Vagrant для разных
# машин выполняются параллельно, поэтому к моменту запуска этого скрипта Swarm
# на manager01 может быть ещё не инициализирован. Отсюда ожидание с повторами.
#
# Приватный ключ к менеджеру кладёт provisioner Vagrant в /home/vagrant/.ssh/cluster_key.
#
# Скрипт идемпотентен: если нода уже в кластере, повторный прогон ничего не ломает.

set -euo pipefail

log() {
    printf '\n==> %s\n' "$*"
}

MANAGER_ADDR="${SWARM_MANAGER_ADDR:-}"
ADVERTISE_ADDR="${SWARM_ADVERTISE_ADDR:-}"
MANAGER_KEY="/home/vagrant/.ssh/cluster_key"

if [[ -z "${MANAGER_ADDR}" ]]; then
    echo "Не передана переменная SWARM_MANAGER_ADDR" >&2
    exit 1
fi

# Статический адрес узла из Vagrantfile. Без него docker сам определяет адрес
# через маршрут по умолчанию, а тот уходит на eth0 с DHCP-адресом, который
# меняется при каждом включении - адрес ноды в кластере должен быть фиксированным.
if [[ -z "${ADVERTISE_ADDR}" ]]; then
    echo "Не передана переменная SWARM_ADVERTISE_ADDR" >&2
    exit 1
fi

if docker info --format '{{.Swarm.LocalNodeState}}' 2>/dev/null | grep -qx active; then
    log "Нода уже в кластере, пропускаю"
    # docker node ls доступна только с менеджера, поэтому состояние ноды
    # на воркере смотрим локально.
    docker node ls 2>/dev/null || \
        docker info --format 'Swarm: {{.Swarm.LocalNodeState}}, node: {{.Swarm.NodeID}}'
    exit 0
fi

if [[ ! -f "${MANAGER_KEY}" ]]; then
    echo "Нет ключа ${MANAGER_KEY}, provisioner его не положил" >&2
    exit 1
fi

# Ждём, пока менеджер поднимет порт 2377: provisioner'ы машин идут параллельно,
# и на момент старта этого скрипта Swarm может ещё инициализироваться.
log "Жду готовности менеджера ${MANAGER_ADDR}:2377"
for attempt in $(seq 1 30); do
    if timeout 5 bash -c "cat < /dev/null > /dev/tcp/${MANAGER_ADDR}/2377" 2>/dev/null; then
        log "Менеджер отвечает (попытка ${attempt})"
        break
    fi
    if [[ "${attempt}" == 30 ]]; then
        echo "Менеджер ${MANAGER_ADDR}:2377 так и не открылся" >&2
        exit 1
    fi
    sleep 10
done

# set -e не должен ронять скрипт на неудачном ssh, поэтому явно гасим ошибку.
# sudo на удалённой стороне: группа docker у пользователя vagrant вступает в
# силу только в новой сессии, а provisioner открывает ssh сразу после usermod.
TOKEN=$(ssh -i "${MANAGER_KEY}" \
            -o IdentitiesOnly=yes \
            -o StrictHostKeyChecking=no \
            -o UserKnownHostsFile=/dev/null \
            -o LogLevel=ERROR \
            "vagrant@${MANAGER_ADDR}" \
            'sudo docker swarm join-token -q worker' 2>/dev/null | tr -d '\r\n') || true

if [[ -z "${TOKEN}" ]]; then
    echo "Не удалось получить токен у менеджера ${MANAGER_ADDR}" >&2
    exit 1
fi

log "Подключение к Swarm на ${MANAGER_ADDR}"
docker swarm join --advertise-addr "${ADVERTISE_ADDR}" \
    --token "${TOKEN}" "${MANAGER_ADDR}:2377"

log "Нода подключена"
# Список нод доступен только с менеджера, поэтому с воркера смотрим локально.
docker node ls 2>/dev/null || \
    docker info --format 'Swarm: {{.Swarm.LocalNodeState}}, node: {{.Swarm.NodeID}}'