#!/bin/sh
#
# setup-stripe.sh
# Herdr Plus
#
# Created on 2026-12-11.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Makes the Stripe product, its one-time price and the payment link, and prints the two
# values the license server needs. Run it once per Stripe account (test, then live).
#
# Usage: STRIPE_SECRET_KEY=sk_... server/setup-stripe.sh [price-in-cents] [site]
# Defaults: 2900 (29.00 USD) and https://herdrplus.com

set -e
: "${STRIPE_SECRET_KEY:?set STRIPE_SECRET_KEY}"
CENTS="${1:-2900}"
SITE="${2:-https://herdrplus.com}"
API="https://api.stripe.com/v1"

PRODUCT=$(curl -sS --fail-with-body -u "$STRIPE_SECRET_KEY:" "$API/products" \
  -d name="Herdr Plus for Mac" -d description="One-time purchase. A license for one person." | jq -r .id)
PRICE=$(curl -sS --fail-with-body -u "$STRIPE_SECRET_KEY:" "$API/prices" \
  -d product="$PRODUCT" -d unit_amount="$CENTS" -d currency=usd | jq -r .id)
# Stripe replaces {CHECKOUT_SESSION_ID} itself; the license server reads it to check the payment.
LINK=$(curl -sS --fail-with-body -u "$STRIPE_SECRET_KEY:" "$API/payment_links" \
  -d "line_items[0][price]=$PRICE" -d "line_items[0][quantity]=1" \
  -d "after_completion[type]=redirect" \
  --data-urlencode "after_completion[redirect][url]=$SITE/buy/thanks?session_id={CHECKOUT_SESSION_ID}")

echo "STRIPE_PAYMENT_LINK_ID=$(echo "$LINK" | jq -r .id)"
echo "STRIPE_PAYMENT_LINK_URL=$(echo "$LINK" | jq -r .url)"
