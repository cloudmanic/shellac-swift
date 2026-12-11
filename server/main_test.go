//
// main_test.go
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"regexp"
	"strings"
	"testing"
)

// testConfig makes a config with a fresh signing key that talks to the given stand-in.
func testConfig(t *testing.T, apiBase string) (Config, ed25519.PublicKey) {
	t.Helper()
	public, private, err := ed25519.GenerateKey(nil)
	if err != nil {
		t.Fatal(err)
	}
	return Config{StripeSecretKey: "sk_test_x", StripeAPIBase: apiBase, PaymentLinkURL: "https://buy.example/test", PaymentLinkID: "plink_ours", SigningKey: private}, public
}

// fakeStripe stands in for Stripe's API. It serves the given sessions and refuses a wrong key.
func fakeStripe(t *testing.T, sessions map[string]session) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if user, _, ok := r.BasicAuth(); !ok || user != "sk_test_x" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		s, found := sessions[strings.TrimPrefix(r.URL.Path, "/v1/checkout/sessions/")]
		if !found {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		json.NewEncoder(w).Encode(s)
	}))
}

// paid builds a paid session for a buyer on a payment link.
func paid(id, link, email string) session {
	s := session{ID: id, PaymentStatus: "paid", PaymentLink: link, Created: 1796970000}
	s.CustomerDetails.Email = email
	return s
}

// verify checks a key the way the app does and returns the email inside it.
func verify(t *testing.T, public ed25519.PublicKey, key string) string {
	t.Helper()
	parts := strings.Split(key, ".")
	if len(parts) != 3 || parts[0] != "HP1" {
		t.Fatalf("bad key shape: %q", key)
	}
	body, err1 := base64.RawURLEncoding.DecodeString(parts[1])
	sig, err2 := base64.RawURLEncoding.DecodeString(parts[2])
	if err1 != nil || err2 != nil || !ed25519.Verify(public, body, sig) {
		t.Fatal("signature does not verify")
	}
	var payload licensePayload
	if err := json.Unmarshal(body, &payload); err != nil || payload.Product != "herdr-plus" {
		t.Fatalf("bad payload: %s", body)
	}
	return payload.Email
}

// get fetches a path from the handler and returns the status and the page.
func get(t *testing.T, h http.Handler, path string) (int, string, http.Header) {
	t.Helper()
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
	body, _ := io.ReadAll(rec.Body)
	return rec.Code, string(body), rec.Header()
}

// A paid session of our product gives a page with a key that verifies for the buyer.
func TestPaidSessionGivesLicense(t *testing.T) {
	stripe := fakeStripe(t, map[string]session{"cs_test_paid1234": paid("cs_test_paid1234", "plink_ours", "buyer@example.com")})
	defer stripe.Close()
	cfg, public := testConfig(t, stripe.URL)
	status, page, header := get(t, newHandler(cfg, stripe.Client()), "/buy/thanks?session_id=cs_test_paid1234")
	if status != http.StatusOK {
		t.Fatalf("status %d: %s", status, page)
	}
	key := regexp.MustCompile(`HP1\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+`).FindString(page)
	if email := verify(t, public, key); email != "buyer@example.com" {
		t.Fatalf("email %q", email)
	}
	if header.Get("Cache-Control") != "no-store" {
		t.Fatal("the key page must not be cached")
	}
}

// No key is given for an unpaid session, another product's session, an unknown session, or a bad id.
func TestNoLicenseWithoutOurPayment(t *testing.T) {
	unpaid := paid("cs_test_unpaid123", "plink_ours", "buyer@example.com")
	unpaid.PaymentStatus = "unpaid"
	stripe := fakeStripe(t, map[string]session{
		"cs_test_unpaid123": unpaid,
		"cs_test_other1234": paid("cs_test_other1234", "plink_another_product", "buyer@example.com"),
	})
	defer stripe.Close()
	cfg, _ := testConfig(t, stripe.URL)
	h := newHandler(cfg, stripe.Client())
	cases := map[string]int{
		"/buy/thanks?session_id=cs_test_unpaid123": http.StatusPaymentRequired,
		"/buy/thanks?session_id=cs_test_other1234": http.StatusPaymentRequired,
		"/buy/thanks?session_id=cs_test_missing12": http.StatusBadGateway,
		"/buy/thanks?session_id=../../v1/charges":  http.StatusBadRequest,
		"/buy/thanks": http.StatusBadRequest,
	}
	for path, want := range cases {
		status, page, _ := get(t, h, path)
		if status != want {
			t.Errorf("%s: status %d, want %d", path, status, want)
		}
		if strings.Contains(page, "HP1.") {
			t.Errorf("%s: a key leaked", path)
		}
	}
}

// /buy sends the buyer to the payment page, and the health check answers.
func TestBuyRedirectAndHealth(t *testing.T) {
	cfg, _ := testConfig(t, "http://unused")
	h := newHandler(cfg, http.DefaultClient)
	status, _, header := get(t, h, "/buy")
	if status != http.StatusFound || header.Get("Location") != "https://buy.example/test" {
		t.Fatalf("redirect: %d %q", status, header.Get("Location"))
	}
	if status, body, _ := get(t, h, "/healthz"); status != http.StatusOK || strings.TrimSpace(body) != "ok" {
		t.Fatalf("health: %d %q", status, body)
	}
}

// The config refuses to load without every value, and accepts the key file's format.
func TestLoadConfig(t *testing.T) {
	seed := base64.StdEncoding.EncodeToString(make([]byte, ed25519.SeedSize))
	env := map[string]string{"STRIPE_SECRET_KEY": "sk", "STRIPE_PAYMENT_LINK_URL": "https://buy", "STRIPE_PAYMENT_LINK_ID": "plink", "LICENSE_SIGNING_KEY": seed + "\n"}
	cfg, err := loadConfig(func(k string) string { return env[k] })
	if err != nil || cfg.StripeAPIBase != "https://api.stripe.com" {
		t.Fatalf("good config refused: %v", err)
	}
	for _, missing := range []string{"STRIPE_SECRET_KEY", "STRIPE_PAYMENT_LINK_URL", "STRIPE_PAYMENT_LINK_ID", "LICENSE_SIGNING_KEY"} {
		if _, err := loadConfig(func(k string) string {
			if k == missing {
				return ""
			}
			return env[k]
		}); err == nil {
			t.Errorf("config loaded without %s", missing)
		}
	}
}

// With REAL_KEY_FILE and TEST_KEY_OUT set, writes a key made by the server code with the
// real signing key, so a script can check that the real app accepts it.
func TestRealKeyForApp(t *testing.T) {
	keyFile, out := os.Getenv("REAL_KEY_FILE"), os.Getenv("TEST_KEY_OUT")
	if keyFile == "" || out == "" {
		t.Skip("REAL_KEY_FILE and TEST_KEY_OUT are not set")
	}
	raw, err := os.ReadFile(keyFile)
	if err != nil {
		t.Fatal(err)
	}
	env := map[string]string{"STRIPE_SECRET_KEY": "sk", "STRIPE_PAYMENT_LINK_URL": "https://buy", "STRIPE_PAYMENT_LINK_ID": "plink_ours", "LICENSE_SIGNING_KEY": string(raw)}
	cfg, err := loadConfig(func(k string) string { return env[k] })
	if err != nil {
		t.Fatal(err)
	}
	key, _, err := licenseForSession(cfg, paid("cs_test_real12345", "plink_ours", "server-buyer@example.com"))
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(out, []byte(key), 0o600); err != nil {
		t.Fatal(err)
	}
}
