#!/usr/bin/env bash
#
# Установка Docker CE внутрь гостевой машины.
# Запускается provisioner'ом Vagrant от пользователя vagrant через sudo.
# Скрипт идемпотентен: повторный прогон ничего не ломает.

set -euo pipefail

DOCKER_PKG_VERSION="5:26.1.4-1~debian.12~bookworm"

log() {
    printf '\n==> %s\n' "$*"
}

# Docker Engine официально не собирается под WSL-гостем, поэтому ставим
# тем же путём, что и на обычной Debian: официальный репозиторий + GPG-ключ.
if docker --version >/dev/null 2>&1; then
    log "Docker уже установлен: $(docker --version)"
else
    log "Установка Docker CE"

    sudo apt-get update
    sudo apt-get install -y ca-certificates curl gnupg

    sudo install -m 0755 -d /etc/apt/keyrings
    sudo curl -fsSL https://download.docker.com/linux/debian/gpg \
        -o /etc/apt/keyrings/docker.asc
    sudo chmod a+r /etc/apt/keyrings/docker.asc

    echo \
        "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
        | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null

    sudo apt-get update
    sudo apt-get install -y \
        "docker-ce=${DOCKER_PKG_VERSION}" \
        "docker-ce-cli=${DOCKER_PKG_VERSION}" \
        containerd.io \
        docker-buildx-plugin \
        docker-compose-plugin

    sudo systemctl enable --now docker
fi

# Каталог для скриптов и compose-файлов. Mount отключён, поэтому provisioner
# кладёт сюда файлы сам, а каталог нужно заранее создать и отдать пользователю.
sudo mkdir -p /vagrant
sudo chown vagrant:vagrant /vagrant

# vagrant в группу docker, чтобы работать с docker без sudo из-под ssh
sudo usermod -aG docker vagrant

log "Проверка установки"
docker --version
docker compose version
sudo systemctl is-active docker

log "Готово"