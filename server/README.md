# License server

Sells the one-time license. It has no database and no mail service.

1. The app or the website opens `/buy`. The server sends the buyer to the Stripe payment page.
2. After payment, Stripe sends the buyer to `/buy/thanks?session_id=…`.
3. The server asks Stripe if that session is paid and is for this product. If yes, the page
   shows the license key. The buyer can open the same link again later to see the key again.

## Set up

```sh
STRIPE_SECRET_KEY=sk_test_... server/setup-stripe.sh        # prints the two payment link values
```

Run the server with these values:

| Name | Value |
|---|---|
| `STRIPE_SECRET_KEY` | A Stripe key that can read Checkout Sessions. |
| `STRIPE_PAYMENT_LINK_ID` | From the setup script. |
| `STRIPE_PAYMENT_LINK_URL` | From the setup script. |
| `LICENSE_SIGNING_KEY` | The text of `~/.config/herdr-plus/license-signing-key`. |
| `PORT` | Optional. 8080 when not set. |

The website must send `/buy` and `/buy/thanks` to this server.

## Test

```sh
cd server && go test ./...
```

The tests use a stand-in for Stripe. `setup-stripe.sh` has not been run against a real
Stripe account yet.
