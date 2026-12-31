#!/usr/bin/env bash
set -euo pipefail

# Usage: verify-release-pricing-key.sh [--allow-sandbox]
#
# --allow-sandbox is for the rolling "Latest build" pre-release during the
# free beta only (owner decision, 2026-12-18): it permits the Stripe sandbox
# key and checkout link, so anyone can unlock Uttr Pro with a Stripe test card
# and no real payment is possible. Versioned (v*) releases never pass it.
# test_ keys and an empty checkout link are rejected in every mode.

allow_sandbox=false
if [ "${1:-}" = "--allow-sandbox" ]; then
    allow_sandbox=true
elif [ $# -gt 0 ]; then
    echo "Unknown argument: $1" >&2
    exit 2
fi

config_file="Uttr/Resources/PricingConfig.json"

if ! [ -f "$config_file" ]; then
    echo "Pricing configuration is missing: $config_file" >&2
    exit 1
fi

if /usr/bin/grep -Eq '"revenueCatAPIKey"[[:space:]]*:[[:space:]]*"test_' "$config_file"; then
    echo "Release builds cannot use a RevenueCat test_ API key." >&2
    exit 1
fi

if /usr/bin/grep -Eq '"webPurchaseLink"[[:space:]]*:[[:space:]]*""' "$config_file"; then
    echo "Release builds require a non-empty webPurchaseLink in ${config_file}." >&2
    exit 1
fi

if $allow_sandbox; then
    echo "WARNING: free beta: sandbox billing allowed. Uttr Pro can be unlocked with Stripe test cards" >&2
    echo "WARNING: and no real payment is possible. Never use --allow-sandbox for a versioned release." >&2
    exit 0
fi

# Sandbox credentials and sandbox checkout links are non-empty and look valid,
# so nothing else would catch them. These checks are the only thing between
# a sandbox configuration and a signed DMG in a customer's hands.
if /usr/bin/grep -Eq '"revenueCatAPIKey"[[:space:]]*:[[:space:]]*"[^"]*_sb_' "$config_file"; then
    echo "Release builds cannot use a RevenueCat sandbox API key (contains _sb_)." >&2
    exit 1
fi

if /usr/bin/grep -Eq '"webPurchaseLink"[[:space:]]*:[[:space:]]*"[^"]*pay\.rev\.cat/sandbox/' "$config_file"; then
    echo "Release builds cannot use a sandbox Web Purchase Link (pay.rev.cat/sandbox/)." >&2
    exit 1
fi

if /usr/bin/grep -Eq '"customerPortalLink"[[:space:]]*:[[:space:]]*"[^"]*billing\.stripe\.com/p/login/test_' "$config_file"; then
    echo "Release builds cannot use a Stripe test customer portal link (/p/login/test_)." >&2
    exit 1
fi

# Web Billing checkout is inert without these. A release build that ships them
# empty would show a paywall whose buttons cannot open checkout.
for key in webPurchaseLink customerPortalLink; do
    if /usr/bin/grep -Eq "\"${key}\"[[:space:]]*:[[:space:]]*\"\"" "$config_file"; then
        echo "Release builds require a non-empty ${key} in ${config_file}." >&2
        exit 1
    fi
done
