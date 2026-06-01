# Google Workspace LDAP — Linux Bridge & 2FA

Automates the integration of Linux systems (Debian/Ubuntu) with **Google Cloud Directory (LDAP)**, with high-performance SSSD tuning and mandatory Two-Factor Authentication (2FA/TOTP) via Google Authenticator.

Works with **any Google Workspace domain** — the domain is entered interactively when the script runs.

---

## Key Features

- **Ultra-Low Latency** — SSSD tuned to skip slow recursive group lookups in Google LDAP.
- **Anti-Lockout Logic** — PAM injection excludes the local admin from 2FA to prevent accidental lockouts.
- **NSS Cleanup** — Sanitizes `/etc/nsswitch.conf` to prioritize local files and DNS.
- **Centralized TOTP** — User tokens stored securely under `/etc/google-authenticator/`.
- **Time Sync** — Installs `chrony` to keep TOTP tokens and LDAP TLS handshakes valid.

---

## Prerequisites

### 1. Google LDAP Certificates
Generate a client certificate from your **Google Admin Console**:
`Apps → LDAP → your client → Download certificate`

Place both files inside the `credentials/` folder (create it if it doesn't exist):

```
credentials/
├── ldap-client.crt
└── ldap-client.key
```

> The script auto-detects any `.crt` and `.key` file inside that folder.

### 2. Run as root
```bash
sudo bash main.sh
```

---

## Usage

The script is interactive and presents a menu with 5 steps:

### 1 — Update System & Chrony
Updates packages and installs `chrony`. Accurate time sync is critical for TOTP and LDAP TLS.

### 2 — Enable OpenSSH
Enables `KbdInteractiveAuthentication` in `sshd_config`. Required to prompt for the 2FA code on remote logins.

### 3 — Configure LDAP
Installs and configures SSSD with performance optimizations:

| Setting | Effect |
|---|---|
| `ignore_group_members = True` | Skips downloading large member lists — eliminates login lag |
| `enumerate = false` | Prevents listing all Google users |
| `cache_credentials = True` | Allows offline logins |
| `ldap_network_timeout = 3` | Fails fast if LDAP is unreachable |

### 4 — Configure PAM & 2FA
Installs `libpam-google-authenticator` and injects the 2FA rule into `/etc/pam.d/common-auth`.

> The script prompts for the local admin username and **excludes it from 2FA**, so you can always recover access locally.

### 5 — Generate User Token
Creates the TOTP secret (QR code + key) for an LDAP user. Stored in `/etc/google-authenticator/<username>`.

---

## File Structure

| Path | Description |
|---|---|
| `credentials/` | Your Google LDAP `.crt` and `.key` files |
| `/etc/sssd/conf.d/sssd.conf` | SSSD LDAP & performance config |
| `/etc/google-authenticator/` | Per-user TOTP secret keys |
| `/etc/nsswitch.conf` | Optimized Name Service Switch config |
| `/etc/pam.d/common-auth` | Auth pipeline (LDAP + 2FA injection) |

---

## License

MIT
