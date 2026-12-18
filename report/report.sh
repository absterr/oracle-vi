#!/bin/bash
# Generate and send a system and service health report via Telegram.

# Required env: TELEGRAM_CHAT_ID TELEGRAM_TOKEN
: "${TELEGRAM_CHAT_ID:?set TELEGRAM_CHAT_ID (Chat ID for the telegram chat bot)}"
: "${TELEGRAM_TOKEN:?set TELEGRAM_TOKEN (Telegram bot HTTP API token)}"


set -eu
set -a; . /home/ubuntu/monitor/.env; set +a
pg() { docker compose -f /home/ubuntu/postgres/compose.yaml exec -T postgres psql -U postgres -d n8n -Atc "$1"; }

msg=$(
  echo "<b>enz-lab report</b> $(date '+%F %H:%M %Z')"
  echo
  echo "<b>System</b>"
  echo "• Load (1/5/15 min): $(cut -d' ' -f1-3 /proc/loadavg) on $(nproc) cores"
  free -m | awk '/Mem:/ {printf "• Memory: %.1f / %.1f GiB\n", $3/1024, $2/1024}'
  df -h --output=used,size,pcent / | awk 'NR==2 {print "• Disk: " $1 " / " $2 " (" $3 ")"}'
  echo
  echo "<b>Containers</b>"
  docker ps -a --format '• {{.Names}}: {{.Status}}'
  echo
  echo "<b>n8n</b>"
  echo "• Failed runs (24h): $(pg "select count(*) from execution_entity where status in ('error','crashed') and \"deletedAt\" is null and \"stoppedAt\" > now() - interval '24 hours'")"
  echo
  echo "<b>Database sizes</b>"
  pg "select '• ' || datname || ': ' || pg_size_pretty(pg_database_size(datname)) from pg_database where not datistemplate"
  echo
  echo "<b>Container usage</b>"
  docker stats --no-stream --format '{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}' |
    awk -F'|' '{print "• " $1; print "   – CPU: " $2; print "   – Memory: " $3}'
  echo
  echo "Send /report to get this again"
)

curl -fsS "https://api.telegram.org/bot$TELEGRAM_TOKEN/sendMessage" \
  -d chat_id="$TELEGRAM_CHAT_ID" -d parse_mode=HTML --data-urlencode text="$msg" > /dev/null
