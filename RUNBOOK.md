# RUNBOOK — довести VPN до продакшена

Это инструкция **для Claude Code**, не для чтения вслух. Ты (Claude) подключаешься к серверу по SSH и проходишь шаги по порядку. После каждого шага — короткий отчёт человеку: что сделал, что проверил.

## Контекст

На сервере уже стоит рабочий AmneziaWG (его поставило приложение AmneziaVPN). VPN работает, клиент подключается. Приложение НЕ настроило: фаервол, защиту от брутфорса SSH, авто-восстановление сети, бэкап ключей. Этот раннбук закрывает дыры.

## Перед началом

1. Спроси у человека доступ к серверу: либо `ssh root@IP` с паролем, либо алиас в `~/.ssh/config`.
2. Определи вариант установки:
   ```bash
   ssh СЕРВЕР 'docker ps --filter name=amnezia-awg --format "{{.Names}}" 2>/dev/null && echo "---" && systemctl is-active awg-quick@awg0 2>/dev/null'
   ```
   Если виден контейнер `amnezia-awg` → **Docker-вариант**. Если активен `awg-quick@awg0` → **native**. Это влияет на Шаг 5.
3. Определи выходной сетевой интерфейс (нужен для NAT):
   ```bash
   ssh СЕРВЕР 'ip -br link show'
   ```
   Обычно `eth0`, но бывает `ens3` / `enp1s0`. Запомни — будешь подставлять в конфиги вместо `eth0`.

⚠️ **Не отключай вход по паролю до Шага 8.** Если сделаешь раньше и SSH-ключ не настроен — потеряешь доступ к серверу.

---

## Шаг 1 — обновить систему и поставить пакеты

```bash
sudo apt update && sudo apt upgrade -y
sudo apt install -y curl wget gnupg ca-certificates ufw fail2ban iptables-persistent
```
Если обновилось ядро — `sudo reboot` (предупреди человека, что сессия оборвётся на минуту).

## Шаг 2 — включить IP forwarding

Без этого VPN-трафик не выходит в интернет (handshake проходит, но сайты не грузятся).

```bash
sudo tee /etc/sysctl.d/99-vpn-forward.conf <<'EOF'
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
EOF
sudo sysctl --system
sudo sysctl net.ipv4.ip_forward    # проверка: должно быть = 1
```

## Шаг 3 — fail2ban (защита SSH от брутфорса)

```bash
sudo tee /etc/fail2ban/jail.local <<'EOF'
[DEFAULT]
banaction = nftables
banaction_allports = nftables[type=allports]
backend = systemd

[sshd]
enabled = true
port = ssh
maxretry = 3
bantime = 3600
findtime = 600
EOF
sudo systemctl enable --now fail2ban
sudo fail2ban-client status sshd
```

## Шаг 4 — UFW (фаервол: запретить всё, открыть только нужное)

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 22/tcp comment 'SSH'
sudo ufw allow 49705/udp comment 'AmneziaWG'
# Если на сервере есть веб — раскомментируй:
# sudo ufw allow 80/tcp comment 'HTTP'
# sudo ufw allow 443/tcp comment 'HTTPS'
sudo ufw enable
sudo ufw status verbose
```

⚠️ **Docker-вариант:** Docker умеет открывать порты в обход UFW через свою iptables-цепочку. Проверь `sudo iptables -L DOCKER-USER -nv`, что наружу не торчит лишнего. Если торчит — решение: https://github.com/chaifeng/ufw-docker

## Шаг 5 — recovery-cron (ТОЛЬКО для Docker-варианта)

Native-вариант этот шаг **пропускает** — там NAT/MSS в PostUp конфига, восстанавливаются сами.

Для Docker: скопируй `configs/fix-vpn-all.sh` на сервер (подставив верный интерфейс вместо `eth0`):
```bash
# скопировать файл из этого репо на сервер как /usr/local/bin/fix-vpn-all.sh
sudo chmod +x /usr/local/bin/fix-vpn-all.sh
sudo /usr/local/bin/fix-vpn-all.sh          # прогнать руками
( sudo crontab -l 2>/dev/null; echo "*/5 * * * * /usr/local/bin/fix-vpn-all.sh" ) | sudo crontab -
```

## Шаг 6 — бэкап ключей (без него потеря сервера = потеря всех клиентов)

```bash
sudo tar czf /root/awg-backup-$(date +%F).tar.gz /etc/amnezia/amneziawg/    # native
# или: /opt/amnezia/awg/ для Docker
```
Скачай архив с сервера и отдай человеку, чтобы он положил его в надёжное место (вне сервера). **Внутри — приватный ключ, обращайся как с паролем.**

## Шаг 7 — health-check

Скопируй `configs/awg-healthcheck.sh` на сервер и запусти:
```bash
sudo chmod +x /usr/local/bin/awg-healthcheck.sh
sudo /usr/local/bin/awg-healthcheck.sh
```
Должно быть: интерфейс `awg0` живой, порт `49705/udp` слушается, NAT MASQUERADE есть, MSS clamp есть, `ip_forward = 1`, UFW active, fail2ban работает. Отчитайся человеку по каждому пункту.

---

## Шаг 8 — SSH-ключ вместо пароля (опционально, для повышенной безопасности)

**Зачем.** Сейчас на сервер можно зайти по паролю root. Пароль перебирают боты — для слабого пароля это часы. SSH-ключ это убирает: вход только с твоего устройства, перебрать невозможно.

**Цена.** После отключения пароля кнопка «Поделиться» в приложении AmneziaVPN перестанет работать (она логинится по паролю). Новых клиентов нужно будет добавлять командой (см. ниже). Если человеку удобнее добавлять клиентов кнопкой — **этот шаг можно не делать**, спроси его.

Если человек согласен:
```bash
# 1. На устройстве человека (локально) — создать ключ, если нет:
ls ~/.ssh/id_ed25519.pub 2>/dev/null || ssh-keygen -t ed25519

# 2. Скопировать публичный ключ на сервер:
ssh-copy-id root@IP           # или вставить содержимое id_ed25519.pub в authorized_keys

# 3. ОБЯЗАТЕЛЬНО: проверь в НОВОЙ сессии, что заходишь по ключу БЕЗ пароля,
#    не закрывая текущую. Только убедившись — отключай пароль:
sudo tee /etc/ssh/sshd_config.d/99-hardening.conf <<'EOF'
PermitRootLogin prohibit-password
PasswordAuthentication no
PubkeyAuthentication yes
MaxAuthTries 3
EOF
sudo sshd -t                    # проверка синтаксиса
sudo systemctl restart ssh      # на Ubuntu сервис называется ssh, не sshd
```

⚠️ Если ключ не сработает после рестарта — попадёшь в kick-out и придётся восстанавливать через консоль провайдера. Поэтому проверка в новой сессии — не пропускать.

---

## Добавление нового клиента (если отключил пароль на Шаге 8)

Если пароль НЕ трогали — добавляй клиентов через «Поделиться» в приложении, эти команды не нужны.

```bash
# 1. Сгенерировать ключи клиента:
PRIV=$(wg genkey); PUB=$(echo "$PRIV" | wg pubkey); PSK=$(wg genpsk)
echo "Client private: $PRIV"; echo "Client public: $PUB"; echo "PSK: $PSK"

# 2. Добавить peer на сервер (выбери свободный IP: 10.8.1.3, .4, ...):
sudo awg set awg0 peer $PUB preshared-key <(echo "$PSK") allowed-ips 10.8.1.3/32   # native
# Docker: sudo docker exec amnezia-awg awg set awg0 peer ...

# 3. Дописать [Peer]-блок в awg0.conf (чтобы пережил рестарт) — см. configs/awg0.conf.example

# 4. Собрать клиентский конфиг (PrivateKey клиента, server_public, PSK, Endpoint IP:49705,
#    те же Jc/S1-S4/H1-H4 что на сервере) и передать клиенту .conf-файлом в зашифрованном чате.
```

Полный клиентский конфиг и шпаргалка команд — в исходном мануале (`AMNEZIA_VPS_SETUP.md`).
