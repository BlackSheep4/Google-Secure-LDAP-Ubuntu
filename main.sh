#!/bin/bash

# ==============================================================================
# Google Workspace LDAP — Linux Bridge & 2FA Setup (v1.0)
# Contact: hello@alvaroblanco.dev
# Open Source — MIT License
# ==============================================================================

# --- CONFIGURATION ---
LDAP_URI="ldaps://ldap.google.com"
CERT_DIR="/etc/sssd/certs"
GA_DIR="/etc/google-authenticator"
PAM_FILE="/etc/pam.d/common-auth"
NSS_FILE="/etc/nsswitch.conf"

# Detect current user
ADMIN_USER=${SUDO_USER:-$(whoami)}

# Colors
GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
NC='\033[0m'

if [[ $EUID -ne 0 ]]; then
   echo -e "${RED}Run as ROOT (sudo).${NC}"
   exit 1
fi

# --- DOMAIN SETUP ---
echo ""
read -rp "Enter your Google Workspace domain (e.g. example.com): " DOMAIN
if [[ -z "$DOMAIN" ]]; then
    echo -e "${RED}[ERROR] Domain cannot be empty.${NC}"
    exit 1
fi
SEARCH_BASE=$(echo "$DOMAIN" | awk -F'.' '{for(i=1;i<=NF;i++) printf "dc="$i(i<NF?",":""); print ""}')

# --- CREDENTIALS ---
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CREDS_DIR="$SCRIPT_DIR/credentials"
CRT_FILE=$(find "$CREDS_DIR" -maxdepth 1 -name "*.crt" 2>/dev/null | head -1)
KEY_FILE=$(find "$CREDS_DIR" -maxdepth 1 -name "*.key" 2>/dev/null | head -1)

pause() {
    echo ""
    read -rp "Press [Enter] to continue..."
}

# ==============================================================================
# FUNCTIONS
# ==============================================================================

function update_system() {
    echo -e "${BLUE}[INFO] System Update & Chrony...${NC}"
    apt update && apt upgrade -y
    apt install -y chrony
    systemctl enable chrony
    systemctl start chrony
    echo -e "${GREEN}[OK] Done.${NC}"
    pause
}

function enable_ssh() {
    echo -e "${BLUE}[INFO] OpenSSH...${NC}"
    apt install openssh-server -y
    systemctl start ssh
    sed -i 's/^#KbdInteractiveAuthentication yes/KbdInteractiveAuthentication yes/' /etc/ssh/sshd_config
    sed -i 's/^KbdInteractiveAuthentication no/KbdInteractiveAuthentication yes/' /etc/ssh/sshd_config
    systemctl restart ssh
    if command -v ufw > /dev/null; then ufw allow ssh; fi
    echo -e "${GREEN}[OK] Done.${NC}"
    pause
}

function configure_ldap_max_speed() {
    echo -e "${BLUE}[INFO] Configuring SSSD (Ultra Speed Mode)...${NC}"

    if [[ -z "$CRT_FILE" ]] || [[ -z "$KEY_FILE" ]]; then
        echo -e "${RED}[ERROR] Certificate files not found in credentials/.${NC}"
        echo -e "${YELLOW}Place your Google LDAP .crt and .key files inside the credentials/ folder next to this script.${NC}"
        pause; return
    fi

    # 1. Install packages
    apt install -y sssd sssd-tools sssd-ldap libpam-sss libnss-sss \
    policycoreutils apparmor-utils network-manager-openconnect-gnome

    # 2. Copy certificates
    mkdir -p "$CERT_DIR"
    CRT_DEST="$CERT_DIR/ldap-client.crt"
    KEY_DEST="$CERT_DIR/ldap-client.key"
    cp "$CRT_FILE" "$CRT_DEST"
    cp "$KEY_FILE" "$KEY_DEST"
    chown root:root "$CRT_DEST" "$KEY_DEST"
    chmod 644 "$CRT_DEST"
    chmod 600 "$KEY_DEST"

    if command -v aa-complain &> /dev/null; then aa-complain /usr/sbin/sssd; fi

    # 3. SSSD configuration
    echo -e "${YELLOW}Applying low-latency SSSD configuration...${NC}"

    cat > /etc/sssd/conf.d/sssd.conf <<EOF
[sssd]
services = nss, pam
domains = $DOMAIN

[nss]
filter_users = root,named,avahi,haldaemon,dbus,radiusd,news,nscd,$ADMIN_USER
filter_groups = root,wheel,adm,systemd-journal,cdrom,$ADMIN_USER

[domain/$DOMAIN]
id_provider = ldap
auth_provider = ldap
ldap_uri = $LDAP_URI
ldap_search_base = $SEARCH_BASE

ldap_tls_cert = $CRT_DEST
ldap_tls_key = $KEY_DEST
ldap_tls_cacert = /etc/ssl/certs/ca-certificates.crt
ldap_tls_reqcert = demand

ldap_schema = rfc2307bis
ldap_user_uuid = entryUUID
ldap_id_use_start_tls = false

ignore_group_members = True
ldap_groups_use_matching_rule_in_chain = False
sudo_provider = none
offline_credentials_expiration = 0

enumerate = false
create_homedir = True
cache_credentials = True
ldap_network_timeout = 3
EOF

    chmod 600 /etc/sssd/conf.d/sssd.conf
    chown root:root /etc/sssd/conf.d/sssd.conf
    pam-auth-update --enable mkhomedir

    # 4. Clean up nsswitch.conf
    echo -e "${YELLOW}Cleaning up /etc/nsswitch.conf...${NC}"

    sed -i 's/^hosts:.*/hosts:          files dns/' "$NSS_FILE"

    if grep -q "sudoers:" "$NSS_FILE"; then
        sed -i 's/^sudoers:.*/sudoers:        files/' "$NSS_FILE"
    else
        echo "sudoers:        files" >> "$NSS_FILE"
    fi

    sed -i 's/^services:.*/services:       db files/' "$NSS_FILE"
    sed -i 's/^netgroup:.*/netgroup:       files/' "$NSS_FILE"
    sed -i 's/^automount:.*/automount:      files/' "$NSS_FILE"
    sed -i 's/^protocols:.*/protocols:      db files/' "$NSS_FILE"
    sed -i 's/^ethers:.*/ethers:         db files/' "$NSS_FILE"
    sed -i 's/^rpc:.*/rpc:            db files/' "$NSS_FILE"

    # 5. Fix /etc/hosts FQDN
    HOSTNAME=$(hostname)
    if grep -q "127.0.1.1" /etc/hosts; then
        sed -i "s/^127.0.1.1.*/127.0.1.1       $HOSTNAME.$DOMAIN $HOSTNAME/" /etc/hosts
    fi

    # 6. Restart SSSD
    systemctl stop sssd
    rm -f /var/lib/sss/db/* 2>/dev/null
    rm -f /var/lib/sss/mc/* 2>/dev/null
    systemctl daemon-reload
    systemctl restart sssd
    systemctl enable sssd

    echo -e "${GREEN}[OK] SSSD configured at maximum speed.${NC}"
    pause
}

function configure_2fa_pam() {
    echo -e "${BLUE}[INFO] Configuring PAM (Anti-Lockout + 2FA Injection)...${NC}"

    apt install -y libpam-google-authenticator
    mkdir -p "$GA_DIR"
    chmod 711 "$GA_DIR"
    chown root:root "$GA_DIR"

    cp "$PAM_FILE" "${PAM_FILE}.bak.$(date +%s)"

    # Clean previous injections
    sed -i '/pam_google_authenticator.so/d' "$PAM_FILE"
    sed -i '/pam_succeed_if.so user =/d' "$PAM_FILE"
    sed -i '/# --- GOOGLE 2FA/d' "$PAM_FILE"
    sed -i '/# --- END 2FA/d' "$PAM_FILE"

    # Confirm admin user
    echo -e "${YELLOW}Detected local admin user: $ADMIN_USER${NC}"
    read -rp "Is this correct? (y/n): " confirm
    if [[ $confirm != "y" && $confirm != "Y" ]]; then
        read -rp "Enter the exact local username to exclude from 2FA: " ADMIN_USER
    fi

    # Inject after pam_deny.so
    local TARGET_LINE="pam_deny.so"
    local INJECTION="# --- GOOGLE 2FA BLOCK ---\nauth    [success=1 default=ignore]      pam_succeed_if.so user = $ADMIN_USER\nauth    required      pam_google_authenticator.so secret=/etc/google-authenticator/\${USER} nullok user=root\n# --- END 2FA BLOCK ---"

    if grep -q "$TARGET_LINE" "$PAM_FILE"; then
        sed -i "/$TARGET_LINE/a $INJECTION" "$PAM_FILE"
        echo -e "${GREEN}[OK] 2FA rules applied.${NC}"
    else
        echo -e "${RED}[ERROR] pam_deny.so not found in common-auth.${NC}"
    fi
    pause
}

function generate_token() {
    echo -e "${BLUE}[INFO] Generate User Token${NC}"
    echo -e "${YELLOW}NOTE: Enter only the username (e.g. jdoe). The domain part will be stripped automatically.${NC}"
    read -rp "LDAP username: " TARGET_USER

    if [ -z "$TARGET_USER" ]; then return; fi

    # Strip domain if provided
    if [[ "$TARGET_USER" == *"@"* ]]; then
        TARGET_USER=$(echo "$TARGET_USER" | cut -d'@' -f1)
    fi

    echo "Generating token for $TARGET_USER..."
    google-authenticator -t -d -f -r 3 -R 30 -w 17 -s "$GA_DIR/$TARGET_USER"
    chown root:root "$GA_DIR/$TARGET_USER"
    chmod 600 "$GA_DIR/$TARGET_USER"

    echo -e "${GREEN}[OK] Token created for $TARGET_USER${NC}"
    pause
}

# ==============================================================================
# MENU
# ==============================================================================

while true; do
    clear
    echo "========================================================"
    echo "   Google Workspace LDAP Bridge (v4.0)"
    echo "   Domain: $DOMAIN"
    echo "========================================================"
    echo "1. Update System & Chrony"
    echo "2. Enable OpenSSH"
    echo "3. Configure LDAP (All optimizations)"
    echo "4. Configure PAM (2FA Security)"
    echo "5. Generate User Token"
    echo "6. Exit"
    echo "========================================================"
    read -rp "Select an option: " option

    case $option in
        1) update_system ;;
        2) enable_ssh ;;
        3) configure_ldap_max_speed ;;
        4) configure_2fa_pam ;;
        5) generate_token ;;
        6) exit 0 ;;
        *) echo "Invalid option"; sleep 1 ;;
    esac
done
