#!/usr/bin/env bash
# =============================================================================
# Clawbot VPS Setup Script
# From fresh Ubuntu VPS → hardened private AI server
#
# Usage: sudo bash setup-vps.sh
# =============================================================================

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log()  { echo -e "${GREEN}[+]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
err()  { echo -e "${RED}[✗]${NC} $1"; }

if [[ $EUID -ne 0 ]]; then
    err "This script must be run as root (or with sudo)."
    exit 1
fi

# ─── Step 1: Lock down SSH ───────────────────────────────────────────────────
log "Step 1: Hardening SSH configuration..."

SSHD_CONFIG="/etc/ssh/sshd_config"

sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' "$SSHD_CONFIG"
sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin no/' "$SSHD_CONFIG"
sed -i 's/^#\?ChallengeResponseAuthentication.*/ChallengeResponseAuthentication no/' "$SSHD_CONFIG"
sed -i 's/^#\?UsePAM.*/UsePAM no/' "$SSHD_CONFIG"

sshd -t && systemctl reload ssh
log "SSH hardened: keys only, no passwords, no root login."

# ─── Step 2: Default-deny firewall ───────────────────────────────────────────
log "Step 2: Setting up UFW firewall..."

apt-get update -qq
apt-get install -y -qq ufw > /dev/null

ufw default deny incoming
ufw default allow outgoing

# Temporarily allow SSH so we don't get locked out before Tailscale is up
ufw allow OpenSSH

ufw --force enable
log "Firewall enabled: default deny incoming, allow outgoing."

# ─── Step 3: Brute-force protection ─────────────────────────────────────────
log "Step 3: Installing fail2ban..."

apt-get install -y -qq fail2ban > /dev/null
systemctl enable --now fail2ban
log "fail2ban active: auto-bans IPs after failed login attempts."

# ─── Step 4: Install Tailscale ───────────────────────────────────────────────
log "Step 4: Installing Tailscale..."

if ! command -v tailscale &> /dev/null; then
    curl -fsSL https://tailscale.com/install.sh | sh
fi

warn "Run 'sudo tailscale up' manually and authenticate."
warn "Do NOT proceed to step 5 until Tailscale is connected."
echo ""
echo "  After authenticating, verify with: tailscale status"
echo ""

read -r -p "Press Enter once Tailscale is connected (or Ctrl+C to abort)..."

# Verify Tailscale is actually connected
if ! tailscale status &> /dev/null; then
    err "Tailscale does not appear to be connected. Aborting."
    exit 1
fi
log "Tailscale is connected."

# ─── Step 5: SSH only via Tailscale ──────────────────────────────────────────
log "Step 5: Restricting SSH to Tailscale network only..."

ufw allow from 100.64.0.0/10 to any port 22 proto tcp
ufw delete allow OpenSSH 2>/dev/null || true
log "SSH now only accessible via Tailscale (100.64.0.0/10)."

# ─── Step 6: Web ports private too ──────────────────────────────────────────
log "Step 6: Restricting web ports to Tailscale..."

ufw allow from 100.64.0.0/10 to any port 443 proto tcp
ufw allow from 100.64.0.0/10 to any port 80 proto tcp
log "Ports 80/443 only accessible via Tailscale."

# ─── Step 7: Disable IPv6 (optional) ────────────────────────────────────────
log "Step 7: Disabling IPv6..."

sed -i 's/IPV6=yes/IPV6=no/' /etc/default/ufw

if ! grep -q "net.ipv6.conf.all.disable_ipv6" /etc/sysctl.conf; then
    echo "net.ipv6.conf.all.disable_ipv6 = 1" >> /etc/sysctl.conf
    echo "net.ipv6.conf.default.disable_ipv6 = 1" >> /etc/sysctl.conf
fi

sysctl -p
ufw reload
log "IPv6 disabled."

# ─── Step 8: Install clawdbot ────────────────────────────────────────────────
log "Step 8: Installing clawdbot..."

if ! command -v node &> /dev/null; then
    warn "Node.js not found. Installing via NodeSource..."
    curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
    apt-get install -y -qq nodejs > /dev/null
fi

npm install -g clawdbot
clawdbot doctor
log "clawdbot installed and verified."

# ─── Step 9: Fix credential permissions ─────────────────────────────────────
log "Step 9: Fixing credential permissions..."

CLAWDBOT_HOME="${HOME}/.clawdbot"
if [[ -d "$CLAWDBOT_HOME" ]]; then
    chmod 700 "$CLAWDBOT_HOME"
    [[ -d "$CLAWDBOT_HOME/credentials" ]] && chmod 700 "$CLAWDBOT_HOME/credentials"
fi

if [[ -f ".env" ]]; then
    chmod 600 .env
fi

log "Credential permissions secured."

# ─── Final verification ─────────────────────────────────────────────────────
echo ""
echo "==========================================="
log "Setup complete. Running verification..."
echo "==========================================="
echo ""

echo "--- UFW Status ---"
ufw status verbose

echo ""
echo "--- Listening Ports ---"
ss -tulnp

echo ""
echo "--- Tailscale Status ---"
tailscale status

echo ""
echo "--- Clawdbot Doctor ---"
clawdbot doctor

echo ""
log "Checklist:"
echo "  ✅ No public SSH"
echo "  ✅ No public web ports"
echo "  ✅ Server only reachable via Tailscale"
echo "  ✅ Credential permissions locked down"
echo ""
warn "NEXT STEPS:"
echo "  1. Copy clawbot/clawdbot.config.json to ~/.clawdbot/config.json"
echo "  2. Edit it with your Telegram user ID"
echo "  3. Run: clawdbot security audit --deep"
echo "  4. Start the bot: clawdbot start"
echo ""
echo "Buckle your seatbelts before you step on the gas. 🔒"
