#!/usr/bin/env bash
# =============================================================================
# Clawbot VPS Security Verification Script
# Run this after setup to confirm everything is locked down.
#
# Usage: sudo bash verify.sh
# =============================================================================

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

PASS=0
FAIL=0
WARN=0

pass() { echo -e "  ${GREEN}✅ PASS${NC}: $1"; ((PASS++)); }
fail() { echo -e "  ${RED}❌ FAIL${NC}: $1"; ((FAIL++)); }
warn() { echo -e "  ${YELLOW}⚠️  WARN${NC}: $1"; ((WARN++)); }

echo "========================================"
echo " Clawbot VPS Security Audit"
echo " $(date)"
echo "========================================"
echo ""

# ─── SSH checks ──────────────────────────────────────────────────────────────
echo "── SSH Configuration ──"

if grep -q "^PasswordAuthentication no" /etc/ssh/sshd_config; then
    pass "Password authentication disabled"
else
    fail "Password authentication is NOT disabled"
fi

if grep -q "^PermitRootLogin no" /etc/ssh/sshd_config; then
    pass "Root login disabled"
else
    fail "Root login is NOT disabled"
fi

# ─── Firewall checks ────────────────────────────────────────────────────────
echo ""
echo "── Firewall ──"

if ufw status | grep -q "Status: active"; then
    pass "UFW is active"
else
    fail "UFW is NOT active"
fi

if ufw status | grep -q "22/tcp.*ALLOW.*100.64.0.0/10"; then
    pass "SSH restricted to Tailscale subnet"
else
    fail "SSH may be publicly accessible"
fi

# Check no wide-open SSH rule exists
if ufw status | grep -q "22/tcp.*ALLOW.*Anywhere"; then
    fail "SSH is open to Anywhere — should be Tailscale only"
else
    pass "No public SSH rule found"
fi

# Check web ports restricted
if ufw status | grep -q "443/tcp.*ALLOW.*100.64.0.0/10"; then
    pass "HTTPS restricted to Tailscale subnet"
else
    warn "Port 443 may not be restricted to Tailscale"
fi

if ufw status | grep -q "80/tcp.*ALLOW.*100.64.0.0/10"; then
    pass "HTTP restricted to Tailscale subnet"
else
    warn "Port 80 may not be restricted to Tailscale"
fi

# ─── Tailscale checks ───────────────────────────────────────────────────────
echo ""
echo "── Tailscale ──"

if command -v tailscale &> /dev/null; then
    pass "Tailscale is installed"
else
    fail "Tailscale is NOT installed"
fi

if tailscale status &> /dev/null 2>&1; then
    pass "Tailscale is connected"
else
    fail "Tailscale is NOT connected"
fi

# ─── fail2ban checks ────────────────────────────────────────────────────────
echo ""
echo "── Brute-force Protection ──"

if systemctl is-active --quiet fail2ban; then
    pass "fail2ban is running"
else
    fail "fail2ban is NOT running"
fi

# ─── Clawdbot checks ────────────────────────────────────────────────────────
echo ""
echo "── Clawdbot ──"

if command -v clawdbot &> /dev/null; then
    pass "clawdbot is installed"
else
    fail "clawdbot is NOT installed"
fi

CLAWDBOT_HOME="${HOME}/.clawdbot"
if [[ -d "$CLAWDBOT_HOME/credentials" ]]; then
    CRED_PERMS=$(stat -c "%a" "$CLAWDBOT_HOME/credentials")
    if [[ "$CRED_PERMS" == "700" ]]; then
        pass "Credentials directory permissions: 700"
    else
        fail "Credentials directory permissions: $CRED_PERMS (should be 700)"
    fi
else
    warn "Credentials directory not found (run clawdbot first)"
fi

if [[ -f ".env" ]]; then
    ENV_PERMS=$(stat -c "%a" .env)
    if [[ "$ENV_PERMS" == "600" ]]; then
        pass ".env permissions: 600"
    else
        fail ".env permissions: $ENV_PERMS (should be 600)"
    fi
else
    warn "No .env file found in current directory"
fi

# Check clawdbot config for allowlist
if [[ -f "$CLAWDBOT_HOME/config.json" ]]; then
    if grep -q '"dmPolicy".*"allowlist"' "$CLAWDBOT_HOME/config.json"; then
        pass "DM policy set to allowlist"
    else
        fail "DM policy is NOT set to allowlist — bot may respond to strangers"
    fi

    if grep -q "REPLACE_WITH_YOUR_TELEGRAM_ID" "$CLAWDBOT_HOME/config.json"; then
        fail "Telegram ID placeholder not replaced in config"
    else
        pass "Telegram ID configured"
    fi
else
    warn "Clawdbot config not found at $CLAWDBOT_HOME/config.json"
fi

# ─── Listening ports check ───────────────────────────────────────────────────
echo ""
echo "── Exposed Ports ──"

PUBLIC_LISTENERS=$(ss -tulnp | grep -v "127.0.0.1\|::1\|100.64" | grep "LISTEN" || true)
if [[ -z "$PUBLIC_LISTENERS" ]]; then
    pass "No unexpected public listeners"
else
    warn "Found public listeners — review manually:"
    echo "$PUBLIC_LISTENERS"
fi

# ─── IPv6 check ─────────────────────────────────────────────────────────────
echo ""
echo "── IPv6 ──"

if [[ "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6 2>/dev/null)" == "1" ]]; then
    pass "IPv6 disabled"
else
    warn "IPv6 is still enabled (optional hardening)"
fi

# ─── Summary ─────────────────────────────────────────────────────────────────
echo ""
echo "========================================"
echo " Results: ${GREEN}$PASS passed${NC}, ${RED}$FAIL failed${NC}, ${YELLOW}$WARN warnings${NC}"
echo "========================================"

if [[ $FAIL -gt 0 ]]; then
    echo ""
    echo -e "${RED}Fix the failures above before running clawdbot in production.${NC}"
    exit 1
fi

if [[ $WARN -gt 0 ]]; then
    echo ""
    echo -e "${YELLOW}Review the warnings above.${NC}"
fi

echo ""
echo "Server is locked down. You're good to go."
