# Oracle VM

Create an Always Free Ampere A1 VM and prepare it for Docker. Limits and quotas are in the [main README](../README.md#limits-to-know).

## 1. Network (do this before the instance)

Creating the VCN inside the instance form left the public IP toggle disabled. Create it first.

1. Console: Networking > Virtual cloud networks > **Start VCN Wizard** > **Create VCN with Internet Connectivity**. Accept the defaults (public subnet 10.0.0.0/24).
2. Open the VCN > Security Lists > Default Security List > **Add Ingress Rule**, twice:
    - Source CIDR `0.0.0.0/0`, protocol TCP, destination port `80`
    - Same, destination port `443`
    - Leave source port range blank. Do not use a range like `80-443`.
    - Keep **Stateless** off (stateful rules need no matching egress rule).
    - SSH (22) is already allowed by default.

## 2. OCI CLI and API key

```bash
uv tool install oci-cli
oci --version
```

1. Console: profile menu > My profile > API keys > Add API key > generate, download the private key.
2. Move it and lock it down:
    ```bash
    mkdir -p ~/.oci
    mv ~/Downloads/<key>.pem ~/.oci/oci_api_key.pem
    chmod 600 ~/.oci/oci_api_key.pem
    ```
3. Paste Oracle's "Configuration file preview" into `~/.oci/config`, then **replace the placeholder** `key_file=<path to your private keyfile> # TODO` with `key_file=/home/<you>/.oci/oci_api_key.pem`.
4. `chmod 600 ~/.oci/config` (or `oci setup repair-file-permissions --file ~/.oci/config`).
5. Test: `oci iam availability-domain list`

## 3. Collect values for the script

```bash
# Compartment: for the root compartment this is the TENANCY OCID (not the user OCID)
grep '^tenancy' ~/.oci/config

# Availability domains
oci iam availability-domain list --query 'data[].name'

# Public subnet (pick the public one from your VCN)
oci network subnet list --compartment-id <tenancy-ocid> \
  --query 'data[].{name:"display-name",id:id}' --output table

# Image: pick Canonical Ubuntu 24.04 (aarch64, not Minimal)
oci compute image list --compartment-id <tenancy-ocid> --shape VM.Standard.A1.Flex \
  --query 'data[].{name:"display-name",id:id}' --output table
```

Generate an SSH key pair if you don't have one, and note the **public** key path:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/oci_lab.key
```

## 4. Create the instance (retry loop)

[`create-instance.sh`](../create-instance.sh) reads its settings from environment variables, so no OCIDs live in the file. The required and optional variables, with defaults, are listed in [`.env.example`](../.env.example). Export the required ones from step 3, then run it:

```bash
export COMPARTMENT_ID="<tenancy-ocid>"
export SUBNET_ID="<public-subnet-ocid>"
export IMAGE_ID="<image-ocid>"
export ADS="<ad-1-name> <ad-2-name> <ad-3-name>"   # space-separated

chmod +x create-instance.sh
./create-instance.sh 2>&1 | tee -a launch.log
```

A missing required variable stops the script immediately.

- It cycles all your ADs, waits `SLEEP_SECS` between rounds, and exits on success.
- It only retries on capacity/rate-limit/network errors. Any other error stops it and prints the response.
- Run it in `tmux` and keep the machine awake. It can take hours or days.
- On success, the public IP is on the instance page (Compute > Instances). SSH user is `ubuntu`.

## 5. DNS

1. You can sign in at [duckdns](https://www.duckdns.org/).
2. Add a subdomain, set its IP to the instance's public IP.
3. Verify: `getent hosts <name>.duckdns.org`.

## 6. SSH config

`~/.ssh/config`:

```
Host enz-lab
    HostName <public-ip>
    User ubuntu
    IdentityFile ~/.ssh/oci_lab.key
    IdentitiesOnly yes
    ServerAliveInterval 30
    ServerAliveCountMax 4
```

```bash
chmod 600 ~/.ssh/config
ssh enz-lab
```

## 7. Server setup

```bash
sudo apt update && sudo apt upgrade -y
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker ubuntu     # log out and back in
docker run --rm hello-world
```

Open 80/443 in the OS firewall. Insert **above** the REJECT rule or they have no effect:

```bash
sudo iptables -L INPUT -n --line-numbers      # note the REJECT line number (e.g. 5)
sudo iptables -I INPUT 5 -p tcp --dport 80 -j ACCEPT
sudo iptables -I INPUT 5 -p tcp --dport 443 -j ACCEPT
sudo netfilter-persistent save
```

Confirm password SSH is off: `sudo sshd -T | grep -i passwordauthentication` should say `no`.

Next: [n8n and Caddy](n8n.md).

## 8. VM maintenance

```bash
df -h / && docker system df     # disk
```

- Create a boot volume backup (Console > Boot volumes > Backups). Five are free.
- Check the instance's Monitoring graphs weekly for the idle-reclaim thresholds.
- Keep `N8N_ENCRYPTION_KEY` and all database passwords in a password manager, not only on the VM.
- If `sudo nvim` ignores your config, it is running as root with root's own config. Use `sudoedit` with `export EDITOR=nvim` in `~/.bashrc`.
