# Развёртывание на чистой Linux-машине (Debian)

Инструкция описывает развёртывание проекта с нуля на чистом хосте Debian/Ubuntu: три
виртуальные машины под libvirt, Docker Swarm из первого проекта (`do7`) и стек
мониторинга (`monitoring`).

## Что получится

Vagrant поднимает три VM и настраивает их автоматически:

| VM | Роль | Адрес в кластере | Ресурсы |
|---|---|---|---|
| `manager01` | leader Swarm, ingress, nginx, Portainer | 192.168.200.101 | 2 vCPU / 3 ГБ |
| `worker01` | воркер, мониторинг (Prometheus, Loki, Grafana, Alertmanager) | 192.168.200.102 | 2 vCPU / 3 ГБ |
| `worker02` | воркер | 192.168.200.103 | 2 vCPU / 3 ГБ |

Поверх Swarm разворачиваются два стека: `do7` (приложение) и `monitoring`
(Prometheus, Loki, promtail, node-exporter, cAdvisor, blackbox-exporter, Grafana,
Alertmanager).

## 1. Требования

- Linux с аппаратной виртуализацией (VT-x/AMD-V) и доступом к `/dev/kvm`.
- Не менее 6 потоков CPU и 12 ГБ RAM (3 VM по 3 ГБ плюс хост), около 30 ГБ диска.
- Права sudo и доступ в интернет (box, образы, apt-пакеты).

Если хост сам является виртуальной машиной, включи вложенную виртуализацию
(nested virtualization), иначе `/dev/kvm` не появится.

## 2. Пакеты на хост

```bash
sudo apt-get update
sudo apt-get install -y qemu-kvm libvirt-daemon-system libvirt-clients \
    libvirt-dev bridge-utils dnsmasq-base ruby-dev build-essential git curl gnupg gettext-base

# пользователя в группы libvirt и kvm, затем перелогиниться (или newgrp libvirt)
sudo usermod -aG libvirt,kvm "$USER"
```

Vagrant ставится из репозитория HashiCorp (в Debian-репозитории версия старая):

```bash
wget -O- https://apt.releases.hashicorp.com/gpg \
  | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] \
https://apt.releases.hashicorp.com $(. /etc/os-release && echo "$VERSION_CODENAME") main" \
  | sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt-get update
sudo apt-get install -y vagrant
```

Плагин для libvirt (нужны `libvirt-dev`, `ruby-dev`, `build-essential` — уже выше):

```bash
vagrant plugin install vagrant-libvirt
```

Проверка окружения:

```bash
ls -l /dev/kvm                 # устройство должно существовать
virt-host-validate qemu        # все проверки KVM должны быть PASS
vagrant --version
vagrant plugin list            # в списке vagrant-libvirt
```

## 3. Код проекта

```bash
git clone <repo-url> observability-stack
cd observability-stack
```

`Vagrantfile` лежит в корне репозитория, всё остальное — в `src/`.

## 4. Секреты Alertmanager

До развёртывания мониторинга нужен файл с секретами (в git его нет, есть только пример).
Без него `deploy-monitoring.sh` останавливается с ошибкой.

```bash
cp src/monitoring/alertmanager/alertmanager.env.example \
   src/monitoring/alertmanager/alertmanager.env
```

Заполни `alertmanager.env`:
- `EMAIL` — адрес Gmail;
- `APP_PASSWORD` — **пароль приложения** Gmail (не обычный пароль аккаунта);
- `BOT_TOKEN` — токен бота от `@BotFather`;
- `CHAT_ID` — id получателя в Telegram.

Для Telegram важно заранее начать диалог с ботом (нажать **Start**), иначе доставка
падает с `chat not found (400)`.

## 5. Поднять кластер

```bash
vagrant up --no-parallel
```

Vagrant по порядку создаст сеть `do7-cluster` (192.168.200.0/24), машины, поставит внутрь
Docker CE, инициализирует Swarm на `manager01` и подключит воркеров. Первый запуск долгий:
скачивается box и ставятся пакеты. На слабом хосте можно запускать по одной машине
(`vagrant up manager01`, затем воркеры) или с флагом `--no-parallel`.

Проверка:

```bash
vagrant status
vagrant ssh manager01 -c 'docker node ls'   # 1 leader + 2 ready
```

## 6. Развернуть стеки

Приложение (образы тянутся из Docker Hub, сборка не нужна):

```bash
./src/scripts/deploy-app.sh
```

Если образы в приватном реестре, сначала войди на `manager01`:

```bash
vagrant ssh manager01 -c 'docker login'
```

Мониторинг (читает `alertmanager.env`, подставляет секреты через `envsubst` и заливает
конфиги на `manager01`):

```bash
./src/scripts/deploy-monitoring.sh
```

Проверка стеков:

```bash
vagrant ssh manager01 -c 'docker stack services do7'
vagrant ssh manager01 -c 'docker stack services monitoring'
```

Образы приложения `elinorco/*` уже опубликованы: `v4.0` у booking, gateway, report и session, `v3.0` у hotel, loyalty и payment. Исходники и сборка в этот репозиторий не входят.

## 7. Доступ к интерфейсам

Порты проброшены на `manager01` и слушают `127.0.0.1` на хосте:

| Адрес | Сервис |
|---|---|
| http://localhost:8000 | nginx (публичный API) |
| http://localhost:8001 | Portainer |
| http://localhost:9090 | Prometheus |
| http://localhost:3100 | Loki |
| http://localhost:3000 | Grafana (admin / admin) |
| http://localhost:9093 | Alertmanager |

## 8. Проверка работоспособности

```bash
# таргеты Prometheus (все UP)
curl -s http://localhost:9090/api/v1/targets?state=any | head -c 400

# готовность Loki и Grafana
curl -s http://localhost:3100/ready
curl -s http://localhost:3000/api/health

# datasource'ы Grafana
curl -s -u admin:admin http://localhost:3000/api/datasources

# правила алертов и связь с Alertmanager
curl -s http://localhost:9090/api/v1/rules
curl -s http://localhost:9090/api/v1/alertmanagers
curl -s http://localhost:9093/api/v2/alerts

# smoke-тест приложения через nginx
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8000/api/v1/gateway/hotels
```

Дашборд в Grafana — `DO9 Monitoring - App & Nodes` (uid `do9-monitoring`).
Подробные команды и разбор конфигов — в `src/REPORT.MD`.

## 9. Остановка и удаление

```bash
vagrant halt              # выключить VM (состояние сохраняется)
vagrant up --no-parallel  # включить обратно
vagrant destroy -f        # удалить VM и сеть
```

## 10. Возможные проблемы

- **Нет `/dev/kvm`** — выключена виртуализация в BIOS/UEFI или хост сам VM без nested
  virtualization. Обязательно исправить: без KVM VM стартуют медленно и нестабильно.
- **`Permission denied` к libvirt** — пользователь не в группе `libvirt`; перелогиниться.
- **Не хватает ресурсов хосту** — уменьши `lv.cpus` / `lv.memory` в `Vagrantfile`, но
  ниже 3 ГБ на `manager01` начинается reclaim памяти и `sshd` перестаёт отвечать.
- **Статические адреса** — `192.168.200.101-103` заданы в `Vagrantfile` и продублированы в
  `src/monitoring/prometheus/prometheus.yml`; при изменении сети правь оба места.
- **Telegram не доставляет** — не начат диалог с ботом (`chat not found`), либо нет доступа
  к `api.telegram.org`.
- **Память VM сбрасывается после перезагрузки** — известная особенность `vagrant-libvirt`
  (см. раздел «Ресурсы виртуальных машин» в `src/REPORT.MD`).
