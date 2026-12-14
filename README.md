# Observability stack for a Docker Swarm application

[Русская версия](README.ru.md)

Prometheus, Loki, Promtail, Grafana, Alertmanager, node-exporter, cAdvisor and blackbox-exporter for a seven-service Java application running on a three-node Docker Swarm.

This repository contains the Swarm lab setup, the application deployment manifests and the monitoring stack. The Java application source is not included; the stack uses prebuilt images. See [NOTICE](NOTICE).

## What it is

A three-node Docker Swarm lab with two stacks:

- `do7` — the application: seven Java services, PostgreSQL, RabbitMQ, nginx and Portainer;
- `monitoring` — Prometheus, Loki, Promtail, Grafana, Alertmanager, node-exporter, cAdvisor and blackbox-exporter.

The monitoring stack attaches to the external `do7_default` overlay network, scrapes the application over `/actuator/prometheus`, collects container logs through Promtail, and sends alerts to email and Telegram.

## Architecture

```mermaid
flowchart LR
    subgraph SW[3-node Docker Swarm]
        APP[do7 application stack<br/>7 Java services, PostgreSQL, RabbitMQ]
        PROM[Prometheus]
        LOKI[Loki]
        GRAF[Grafana]
        AM[Alertmanager]
        PT[Promtail<br/>global]
        NE[node-exporter<br/>global]
        CAD[cAdvisor<br/>global]
        BB[blackbox-exporter]
    end

    APP -->|/actuator/prometheus| PROM
    PT -->|container logs| LOKI
    PROM --> GRAF
    LOKI --> GRAF
    PROM --> AM
    AM -->|email + Telegram| R[Recipient]
    NE --> PROM
    CAD --> PROM
    BB --> PROM
```

The nodes are `manager01`, `worker01` and `worker02`. Prometheus, Loki, Grafana, Alertmanager and blackbox-exporter are pinned to `worker01`; Promtail, node-exporter and cAdvisor run globally on every node.

## Stack

| Layer | Components |
|---|---|
| Virtualization | Vagrant, libvirt/QEMU, three Debian VMs |
| Orchestration | Docker Swarm, three nodes |
| Metrics | Prometheus v2.49.1, node-exporter v1.7.0, cAdvisor v0.47.2 |
| Logs | Loki 2.9.6, Promtail 2.9.6 |
| Visualization | Grafana 10.4.3 |
| Alerting | Alertmanager v0.27.0, email and Telegram |
| Blackbox checks | blackbox-exporter v0.25.0 |
| Application | 7 Java services, PostgreSQL, RabbitMQ, nginx, Portainer |

## Results

- All Prometheus targets are `UP`: four of the seven application services (booking, report, gateway and session), node-exporter, cAdvisor, blackbox and Prometheus itself.
- Loki receives container logs labelled with `container`, `service` and `stack`.
- Grafana dashboard `DO9 Monitoring - App & Nodes` contains 15 panels covering nodes, containers, CPU, memory, RabbitMQ, bookings, gateway and auth requests, and application logs.
- Alertmanager delivers a `ServiceCpuUsageHigh` alert for RabbitMQ to both email and Telegram.
- Five application counters are visible in Prometheus.
- The report includes a `node_filesystem_device_error` check with an expected value of zero.

## Repository layout

```text
.
├── Vagrantfile
├── LICENSE
├── NOTICE
└── src
    ├── database
    │   └── init.sql
    ├── monitoring
    │   ├── alertmanager
    │   ├── blackbox
    │   ├── grafana
    │   ├── loki
    │   ├── prometheus
    │   ├── promtail
    │   └── docker-compose.monitoring.yml
    ├── nginx
    │   └── nginx.conf
    ├── scripts
    │   ├── deploy-app.sh
    │   ├── deploy-monitoring.sh
    │   ├── install-docker.sh
    │   ├── swarm-init.sh
    │   └── swarm-join.sh
    ├── screenshots
    ├── DEPLOY.md
    ├── REPORT.MD
    └── docker-compose.swarm.yml
```

## Prerequisites

- Linux host with hardware virtualization and access to `/dev/kvm`.
- At least 6 CPU threads, 12 GB RAM and about 30 GB disk.
- sudo and internet access for the Vagrant box, images and packages.
- Vagrant and `vagrant-libvirt`.
- `gettext-base` for `envsubst`.
- Gmail app password and a Telegram bot token for Alertmanager.

The lab uses three VMs with 2 vCPU and 3 GB RAM each. Nested virtualization is required if the host is itself a VM.

## Quick start

### Start the cluster

```bash
vagrant up --no-parallel
vagrant status
vagrant ssh manager01 -c 'docker node ls'
```

Vagrant creates the `do7-cluster` network, installs Docker CE, initializes Swarm on `manager01` and joins both workers.

### Configure Alertmanager secrets

```bash
cp src/monitoring/alertmanager/alertmanager.env.example \
   src/monitoring/alertmanager/alertmanager.env
```

Fill in `EMAIL`, `APP_PASSWORD`, `BOT_TOKEN` and `CHAT_ID`. The real `alertmanager.env` is ignored by Git and is rendered into `alertmanager.yml` by `deploy-monitoring.sh`.

### Deploy the stacks

```bash
./src/scripts/deploy-app.sh
./src/scripts/deploy-monitoring.sh
```

The application uses prebuilt `elinorco/*` images from Docker Hub. The monitoring stack uses the external `do7_default` network created by the application stack.

### Access

The ports are forwarded to `127.0.0.1` on the host:

| Address | Service |
|---|---|
| http://localhost:8000 | nginx public API |
| http://localhost:8001 | Portainer |
| http://localhost:9090 | Prometheus |
| http://localhost:3100 | Loki |
| http://localhost:3000 | Grafana, `admin` / `admin` |
| http://localhost:9093 | Alertmanager |

### Verify

```bash
curl -s http://localhost:9090/api/v1/targets?state=any
curl -s http://localhost:3100/ready
curl -s http://localhost:3000/api/health
curl -s http://localhost:9090/api/v1/rules
curl -s http://localhost:9090/api/v1/alertmanagers
curl -s http://localhost:9093/api/v2/alerts
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8000/api/v1/gateway/hotels
```

## What was implemented

- `Vagrantfile` with three Debian VMs, static cluster addresses and libvirt resources.
- `install-docker.sh`, `swarm-init.sh` and `swarm-join.sh` for an idempotent Swarm setup.
- `docker-compose.swarm.yml` for the application, PostgreSQL, RabbitMQ, nginx and Portainer.
- `docker-compose.monitoring.yml` for Prometheus, Loki, Promtail, node-exporter, cAdvisor, blackbox-exporter, Grafana and Alertmanager.
- Prometheus scrape configuration for four application services, three node-exporters, three cAdvisor endpoints, blackbox and itself.
- Three alert rules: low node memory, high service memory and high service CPU.
- Loki and Promtail configuration for Docker container logs.
- Grafana provisioning with Prometheus and Loki datasources and a 15-panel dashboard.
- Alertmanager configuration with one `default` receiver and email and Telegram configs; secrets are injected from a local env file.
- Deployment scripts for both stacks.

## Problems and solutions

| Problem | Cause | Fix |
|---|---|---|
| `manager01` became unresponsive during stack startup | 2 GB RAM caused memory reclaim, high load and SSH banner timeouts | Raised memory to 3 GB per VM and documented live/ permanent `virsh setmem` |
| Memory reverted after reboot | `vagrant-libvirt` skips memory synchronization when `config.memory` equals `max_memory` | Set `currentMemory` in the persistent libvirt domain config |
| Monitoring redeploy failed on changed Docker configs | Swarm configs are immutable | `deploy-monitoring.sh` removes the old stack before deploying the new one |
| Alertmanager secrets could leak into Git | SMTP password and Telegram token are required in the config | Keep `alertmanager.env` local and render `alertmanager.yml` with `envsubst` from `gettext-base` |
| Filesystem metrics reported device errors | node-exporter needs the host root mounted inside the container | Mount `/` as `/rootfs` and pass `--path.rootfs=/rootfs` |

## Screenshots

| | |
|---|---|
| ![Prometheus targets](src/screenshots/Pt1_prom_targets.png) | ![Application counters](src/screenshots/Pt1_prom_counters.png) |
| ![Prometheus actuator](src/screenshots/Pt1_prom_actuator.png) | ![Loki logs](src/screenshots/Pt1_loki_logs.png) |
| ![Grafana dashboard](src/screenshots/Pt2_grafana_dashboard.png) | ![Alertmanager](src/screenshots/Pt3_alertmanager.png) |
| ![Telegram alert](src/screenshots/Pt3_telegram.png) | |

## Limitations

- Lab environment, not a production monitoring platform.
- Application images are prebuilt from School 21 starter code; the Java source is not in this repository.
- The monitoring stack depends on the `do7_default` network created by the application stack.
- Prometheus, Loki, Grafana, Alertmanager and blackbox-exporter are pinned to `worker01`; there is no HA for the monitoring stack.
- Prometheus retention is 168 hours; Loki and Alertmanager use local volumes.
- Alertmanager requires a local secrets file that is not committed.
- Grafana uses the default `admin` / `admin` credentials.
- The application stack does not publish the RabbitMQ management UI.
- Ports are bound to `127.0.0.1` through Vagrant port forwarding.

## Documentation

- Step-by-step deployment: [`src/DEPLOY.md`](src/DEPLOY.md).
- Detailed build log with commands, checks and fixes: [`src/REPORT.MD`](src/REPORT.MD) (Russian).

## License

MIT for the original infrastructure and monitoring configuration. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
