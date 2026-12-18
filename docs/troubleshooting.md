# Troubleshooting

| Symptom                                                           | Cause / fix                                                                                                                         |
| ----------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| `Out of capacity for shape VM.Standard.A1.Flex`                   | Normal. Use the retry script, try all ADs, try different times of day ([Oracle VM](oracle-vm.md#4-create-the-instance-retry-loop)). |
| `CannotParseRequest` (400)                                        | Check `--compartment-id` is the **tenancy** OCID (`ocid1.tenancy...`), not the user OCID.                                           |
| CLI `FileNotFoundError ... <path to your private keyfile> # TODO` | Replace the `key_file=` placeholder in `~/.oci/config`.                                                                             |
| "Permissions too open" warning                                    | `chmod 600 ~/.oci/config`                                                                                                           |
| Public IPv4 toggle greyed out in console                          | Create the VCN first, then select the existing public subnet ([Oracle VM](oracle-vm.md#1-network-do-this-before-the-instance)).     |
| 80/443 unreachable though security list allows them               | iptables rules inserted after the REJECT rule ([Oracle VM](oracle-vm.md#7-server-setup)).                                           |
| 502 in Caddy logs right after start                               | n8n still starting. Scanner noise (`/.env`, `/wp-admin`) is normal on a public IP.                                                  |
| `--debug` makes the script treat every error as a retry           | Debug output contains words matched by the retry pattern. Don't leave it on.                                                        |
| `pg_restore: database "n8n" does not exist`                       | The `CREATE DATABASE` statement did not run. Create it ([Postgres](postgres.md#roles-and-databases)), then restore again.           |
| Statements after `\password` in psql are ignored                  | `\password` takes the rest of the line. Run it on its own, or use separate `-c` options.                                            |
| `network db declared as external, but could not be found`         | `docker network create --subnet 172.30.0.0/24 db` ([n8n](n8n.md#1-files)).                                                          |
| Port 5432 times out from outside the VM                           | Unresolved, see [Postgres](postgres.md#known-issue-no-access-from-outside-the-vm).                                                  |
| `/report` gets no reply                                           | `systemctl status report-bot`, then `journalctl -u report-bot -n 20`. A webhook set on the bot blocks polling (`getWebhookInfo`).   |
| `sudo nvim` ignores your config                                   | It runs as root, which has its own config. Use `sudoedit` with `EDITOR=nvim` set.                                                   |
