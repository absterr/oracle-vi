# Troubleshooting

| Symptom                                                           | Cause / fix                                                                                                                         |
| ----------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| `Out of capacity for shape VM.Standard.A1.Flex`                   | Normal. Use the retry script, try all ADs, try different times of day ([Oracle VM](oracle-vm.md#4-create-the-instance-retry-loop)). |
| `CannotParseRequest` (400)                                        | Check `--compartment-id` is the **tenancy** OCID (`ocid1.tenancy...`), not the user OCID.                                           |
| CLI `FileNotFoundError ... <path to your private keyfile> # TODO` | Replace the `key_file=` placeholder in `~/.oci/config`.                                                                             |
| "Permissions too open" warning                                    | `chmod 600 ~/.oci/config`                                                                                                           |
| Public IPv4 toggle greyed out in console                          | Create the VCN first, then select the existing public subnet ([Oracle VM](oracle-vm.md#1-network-do-this-before-the-instance)).     |
| 80/443 unreachable though security list allows them               | iptables rules inserted after the REJECT rule ([Oracle VM](oracle-vm.md#7-server-setup)).                                           |
| 502 in Caddy logs right after start                               | n8n still starting, or not started yet. Scanner noise (`/.env`, `/wp-admin`) is normal on a public IP.                              |
| `--debug` makes the script treat every error as a retry           | Debug output contains words matched by the retry pattern. Don't leave it on.                                                        |
| `pg_restore: database "n8n" does not exist`                       | The `CREATE DATABASE` statement did not run. Create it ([Postgres](postgres.md#roles-and-databases)), then restore again.           |
| Statements after `\password` in psql are ignored                  | `\password` takes the rest of the line. Run it on its own, or use separate `-c` options.                                            |
| `network proxy declared as external, but could not be found`      | `docker network create proxy` ([Proxy](proxy.md#1-directories-and-network)).                                                        |
| `network db declared as external, but could not be found`         | `docker network create --subnet 172.30.0.0/24 db` ([Postgres](postgres.md#files)).                                                  |
| A stack starts empty after moving its directory                   | Unpinned volumes are named after the project, see [below](#volumes-belong-to-the-name-not-the-directory).                           |
| Port 5432 times out from outside the VM                           | Unresolved, see [Postgres](postgres.md#known-issue-no-access-from-outside-the-vm).                                                  |
| `/report` gets no reply                                           | `systemctl status report-bot`, then `journalctl -u report-bot -n 20`. A webhook set on the bot blocks polling (`getWebhookInfo`).   |
| `sudo nvim` ignores your config                                   | It runs as root, which has its own config. Use `sudoedit` with `EDITOR=nvim` set.                                                   |

## Volumes belong to the name, not the directory

Data lives in Docker volumes, not in the stack directory. Compose prefixes an unpinned volume name with the project name, and the project name defaults to the directory name. Move or rename the directory and Compose creates a new, empty volume under the new name. The old volume is still there with your data, but nothing uses it.

All volumes here are pinned with an explicit `name:` and each stack sets a top-level `name:`, so moving a directory changes nothing Docker tracks (see [Docker names](../README.md#docker-names)). If a stack ever starts empty:

1. `docker volume ls` and find the old volume.
2. Pin it in the compose file with `name:`, then `docker compose up -d`.

Never run `docker volume prune` on this VM. Unused-looking volumes can be the only copy of the data.
