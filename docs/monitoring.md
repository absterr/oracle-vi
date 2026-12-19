# Monitoring

Alerts and reports go to a Telegram bot. The token stays on the VM and in n8n credentials only. For failed-run alerts from n8n see [n8n](n8n.md#4-failed-run-alerts-error-workflow).

## Telegram bot

1. Create a bot with @BotFather (`/newbot`) and send it any message.
2. Get your chat ID (the prompt hides the token):

    ```bash
    read -rsp 'Bot token: ' T; echo
    curl -s "https://api.telegram.org/bot$T/getUpdates"
    ```

    Look for `"chat":{"id":...`. An empty result means the bot hasn't seen a message yet.

3. Store both for the VM scripts (`chmod 600`, no quotes):

    ```bash
    mkdir -p ~/ops/monitor && cd ~/ops/monitor && touch .env && chmod 600 .env
    ```

    `~/ops/monitor/.env`:

    ```
    TELEGRAM_TOKEN=
    TELEGRAM_CHAT_ID=
    ```

    Test:

    ```bash
    (set -a; . ~/ops/monitor/.env; curl -s "https://api.telegram.org/bot$TELEGRAM_TOKEN/sendMessage" -d chat_id="$TELEGRAM_CHAT_ID" -d text="test from enz-lab")
    ```

## Daily report

Copy [`report.sh`](../report/report.sh) and [`bot.py`](../report/bot.py) from this repository into `~/ops/monitor/` on the VM.

```
~/ops/monitor/
├── .env
├── report.sh
└── bot.py
```

`report.sh` sends a Telegram message with:

- System: load average (1/5/15 min) against core count, memory, disk.
- Containers: status of every container.
- n8n: failed runs in the last 24 hours (status `error` or `crashed` in `execution_entity`).
- Database sizes.
- Per-container CPU and memory.

It runs outside n8n, so it works when n8n is broken. It reads the database through `docker exec pg-main`, so it needs the [Postgres](postgres.md) container running under that name.

```bash
chmod 700 ~/ops/monitor/report.sh
chmod 600 ~/ops/monitor/bot.py
~/ops/monitor/report.sh      # test run
```

Schedule it daily at 06:00 UTC (the VM runs UTC, so this is 07:00 in Nigeria), in the `ubuntu` crontab (`crontab -e`):

```
0 6 * * * /home/ubuntu/ops/monitor/report.sh
```

## `/report` command

`bot.py` listens for `/report` from your chat (long polling) and runs `report.sh`, which it finds next to itself. It ignores other chats and discards commands sent while it was down. Long polling does not work while a webhook is set on the bot (check with `getWebhookInfo`, the `url` should be empty):

```bash
(set -a; . ~/ops/monitor/.env; curl -s "https://api.telegram.org/bot$TELEGRAM_TOKEN/getWebhookInfo")
```

Run it as a service. `/etc/systemd/system/report-bot.service` (edit with `sudoedit`):

```ini
[Unit]
Description=Telegram report bot
After=network-online.target docker.service
Wants=network-online.target

[Service]
User=ubuntu
EnvironmentFile=/home/ubuntu/ops/monitor/.env
ExecStart=/usr/bin/python3 /home/ubuntu/ops/monitor/bot.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload && sudo systemctl enable --now report-bot
systemctl status report-bot --no-pager
journalctl -u report-bot -n 20 --no-pager    # logs
```

Send `/report` to the bot to test. If you restart the service while a command is pending, that command is dropped and you resend it.
