# Google Workspace LDAP — Linux Bridge & 2FA

Ansible role that automates the integration of Linux systems with **Google Cloud Directory (LDAP)**, with high-performance SSSD tuning and mandatory Two-Factor Authentication (2FA/TOTP) via Google Authenticator.

Works with **any Google Workspace domain** — passed as a variable at runtime.

> **Tested on:** Ubuntu 24.04 LTS. Behavior on other distributions or versions is unknown.

---

## Key Features

- **Idempotent** — safe to run multiple times; skips anything already correctly configured.
- **Dry-run mode** — preview every change before touching the system (`--check --diff`).
- **Ultra-Low Latency** — SSSD tuned to skip slow recursive group lookups in Google LDAP.
- **Anti-Lockout Logic** — PAM injection excludes the local admin from 2FA to prevent accidental lockouts.
- **NSS Cleanup** — Sanitizes `/etc/nsswitch.conf` to prioritize local files and DNS.
- **Centralized TOTP** — User tokens stored securely under `/etc/google-authenticator/`.
- **Time Sync** — Installs and configures `chrony` to keep TOTP tokens and LDAP TLS handshakes valid.

---

## Prerequisites

### 1. Ansible
```bash
pip install ansible
# or
brew install ansible
```

### 2. Google LDAP Certificates
Generate a client certificate from your **Google Admin Console**:
`Apps → LDAP → your client → Download certificate`

> See the official guide: [About the Secure LDAP service](https://knowledge.workspace.google.com/admin/apps/about-the-secure-ldap-service?hl=es-419)

Place both files inside `roles/gauth_ldap/credentials/`:

```
roles/gauth_ldap/credentials/
├── ldap-client.crt
└── ldap-client.key
```

> The playbook auto-detects any `.crt` and `.key` file in that folder.

### 3. SSH access to the target server
Ansible connects over SSH. The user must have `sudo` privileges on the target machine.

---

## Usage

### Step 1 — Add your servers to the inventory

Edit `inventory.ini`:
```ini
[linux_servers]
192.168.1.50  ansible_user=ubuntu
server.example.com ansible_user=admin
```

### Step 2 — Preview what will change (dry-run)
```bash
ansible-playbook playbook.yml -i inventory.ini \
  -e "domain=example.com admin_user=youruser" \
  --check --diff
```

### Step 3 — Apply the configuration
```bash
ansible-playbook playbook.yml -i inventory.ini \
  -e "domain=example.com admin_user=youruser"
```

### Run only a specific step
```bash
# Tags: system | ssh | sssd | pam | tokens
ansible-playbook playbook.yml -i inventory.ini \
  -e "domain=example.com admin_user=youruser" \
  --tags sssd
```

### Generate a 2FA token for a user
```bash
ansible-playbook playbook.yml -i inventory.ini \
  -e "domain=example.com admin_user=youruser generate_token_for=jdoe" \
  --tags tokens
```

---

## Project Structure

```
gauth-ldap-bridge/
├── playbook.yml                        # Entry point
├── inventory.ini                       # Target server list
└── roles/
    └── gauth_ldap/
        ├── defaults/main.yml           # Configurable variables
        ├── handlers/main.yml           # Service restart logic
        ├── templates/sssd.conf.j2      # SSSD config template (Jinja2)
        ├── credentials/                # Place your .crt and .key here (gitignored)
        └── tasks/
            ├── main.yml                # Orchestrator + validation
            ├── system.yml              # System update + chrony
            ├── ssh.yml                 # OpenSSH configuration
            ├── sssd.yml                # Google LDAP + SSSD
            ├── pam.yml                 # PAM + 2FA injection
            └── tokens.yml              # TOTP token generation
```

---

## Files Created on the Target System

| Path | Description |
|---|---|
| `/etc/sssd/conf.d/sssd.conf` | SSSD LDAP & performance config |
| `/etc/sssd/certs/` | Deployed TLS client certificates |
| `/etc/google-authenticator/` | Per-user TOTP secret keys |
| `/etc/nsswitch.conf` | Optimized Name Service Switch config |
| `/etc/pam.d/common-auth` | Auth pipeline (LDAP + 2FA injection) |

---

## License

MIT
