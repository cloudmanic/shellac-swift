//
// main.go
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

// The license server. It sends a buyer to the Stripe payment page, and when Stripe sends
// them back it checks with Stripe that the payment went through and shows their license key.
// It keeps no database: a key is made again from the paid session each time the page loads.
package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"html/template"
	"log"
	"net/http"
	"os"
	"regexp"
	"strings"
	"time"
)

// Config holds everything the server needs, all read from the environment.
type Config struct {
	StripeSecretKey string
	StripeAPIBase   string
	PaymentLinkURL  string
	PaymentLinkID   string
	SigningKey      ed25519.PrivateKey
}

// session is the part of a Stripe Checkout Session this server reads.
type session struct {
	ID              string `json:"id"`
	PaymentStatus   string `json:"payment_status"`
	PaymentLink     string `json:"payment_link"`
	Created         int64  `json:"created"`
	CustomerDetails struct {
		Email string `json:"email"`
	} `json:"customer_details"`
}

// licensePayload is what a key says. The app checks the product and shows the email.
type licensePayload struct {
	Email   string `json:"email"`
	Issued  int64  `json:"issued"`
	Product string `json:"product"`
}

var sessionIDPattern = regexp.MustCompile(`^cs_[A-Za-z0-9_]{8,200}$`)

var errNotPaid = errors.New("the payment is not complete")
var errWrongProduct = errors.New("the payment is for a different product")

// loadConfig reads the environment and fails with a clear message when a value is missing,
// so a bad deploy stops at start and not at the first sale.
func loadConfig(getenv func(string) string) (Config, error) {
	cfg := Config{
		StripeSecretKey: getenv("STRIPE_SECRET_KEY"),
		StripeAPIBase:   strings.TrimRight(getenv("STRIPE_API_BASE"), "/"),
		PaymentLinkURL:  getenv("STRIPE_PAYMENT_LINK_URL"),
		PaymentLinkID:   getenv("STRIPE_PAYMENT_LINK_ID"),
	}
	if cfg.StripeAPIBase == "" {
		cfg.StripeAPIBase = "https://api.stripe.com"
	}
	for name, value := range map[string]string{
		"STRIPE_SECRET_KEY": cfg.StripeSecretKey, "STRIPE_PAYMENT_LINK_URL": cfg.PaymentLinkURL, "STRIPE_PAYMENT_LINK_ID": cfg.PaymentLinkID,
	} {
		if value == "" {
			return cfg, fmt.Errorf("%s is not set", name)
		}
	}
	seed, err := base64.StdEncoding.DecodeString(strings.TrimSpace(getenv("LICENSE_SIGNING_KEY")))
	if err != nil || len(seed) != ed25519.SeedSize {
		return cfg, errors.New("LICENSE_SIGNING_KEY must be the base64 text of the 32-byte signing key")
	}
	cfg.SigningKey = ed25519.NewKeyFromSeed(seed)
	return cfg, nil
}

// makeLicense builds a key in the form the app checks: HP1.<payload>.<signature>.
func makeLicense(key ed25519.PrivateKey, email string, issued int64) (string, error) {
	body, err := json.Marshal(licensePayload{Email: email, Issued: issued, Product: "herdr-plus"})
	if err != nil {
		return "", err
	}
	enc := base64.RawURLEncoding
	return "HP1." + enc.EncodeToString(body) + "." + enc.EncodeToString(ed25519.Sign(key, body)), nil
}

// fetchSession asks Stripe for a Checkout Session. The buyer only brings the id; whether
// they paid is always taken from Stripe.
func fetchSession(client *http.Client, cfg Config, id string) (session, error) {
	var s session
	req, err := http.NewRequest(http.MethodGet, cfg.StripeAPIBase+"/v1/checkout/sessions/"+id, nil)
	if err != nil {
		return s, err
	}
	req.SetBasicAuth(cfg.StripeSecretKey, "")
	res, err := client.Do(req)
	if err != nil {
		return s, err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return s, fmt.Errorf("stripe answered %d", res.StatusCode)
	}
	return s, json.NewDecoder(res.Body).Decode(&s)
}

// licenseForSession returns the key for a paid session of this product. The payment link
// is checked because one Stripe account can sell other products too.
func licenseForSession(cfg Config, s session) (string, string, error) {
	if s.PaymentLink != cfg.PaymentLinkID {
		return "", "", errWrongProduct
	}
	if s.PaymentStatus != "paid" || s.CustomerDetails.Email == "" {
		return "", "", errNotPaid
	}
	key, err := makeLicense(cfg.SigningKey, s.CustomerDetails.Email, s.Created)
	return key, s.CustomerDetails.Email, err
}

var thanksPage = template.Must(template.New("thanks").Parse(`<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{.Title}} — Herdr Plus</title>
<style>
body{margin:0;font:17px/1.5 -apple-system,BlinkMacSystemFont,"Helvetica Neue",sans-serif;background:#fff;color:#1d1d1f}
@media (prefers-color-scheme:dark){body{background:#111214;color:#f5f5f7}textarea{background:#1b1c1f;color:#f5f5f7;border-color:#2a2b2f}}
main{max-width:640px;margin:0 auto;padding:72px 24px}h1{font-size:36px;letter-spacing:-.02em;margin:0 0 12px}
p{color:#6e6e73}textarea{width:100%;height:120px;font:14px ui-monospace,Menlo,monospace;padding:14px;border:1px solid #e5e5ea;border-radius:12px;resize:none}
ol{padding-left:20px}
</style></head><body><main>
<h1>{{.Title}}</h1>
{{if .Key}}
<p>This license is for {{.Email}}. Keep this page or copy the key somewhere safe.</p>
<textarea readonly onclick="this.select()">{{.Key}}</textarea>
<ol><li>Open Herdr Plus.</li><li>Choose Herdr Plus → Settings → License.</li><li>Paste the key and click Activate.</li></ol>
{{else}}
<p>{{.Message}}</p>
{{end}}
</main></body></html>`))

// thanksData fills the page a buyer lands on.
type thanksData struct {
	Title, Email, Key, Message string
}

// newHandler wires the routes. The client is passed in so tests can point it at a stand-in.
func newHandler(cfg Config, client *http.Client) http.Handler {
	mux := http.NewServeMux()

	// A stable address for the app and the website, so the payment link can change later.
	mux.HandleFunc("GET /buy", func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, cfg.PaymentLinkURL, http.StatusFound)
	})

	// Where Stripe sends the buyer after payment, with the session id in the address.
	mux.HandleFunc("GET /buy/thanks", func(w http.ResponseWriter, r *http.Request) {
		// The key must not be kept by a shared cache or shown to the next visitor.
		w.Header().Set("Cache-Control", "no-store")
		id := r.URL.Query().Get("session_id")
		if !sessionIDPattern.MatchString(id) {
			renderThanks(w, http.StatusBadRequest, thanksData{Title: "That link is not complete", Message: "Open the link from your Stripe receipt again."})
			return
		}
		s, err := fetchSession(client, cfg, id)
		if err != nil {
			log.Printf("stripe lookup failed: %v", err)
			renderThanks(w, http.StatusBadGateway, thanksData{Title: "We could not check your payment", Message: "Nothing is lost. Reload this page in a minute."})
			return
		}
		key, email, err := licenseForSession(cfg, s)
		if err != nil {
			renderThanks(w, http.StatusPaymentRequired, thanksData{Title: "No license yet", Message: "This payment is not complete. If you paid, reload this page in a minute."})
			return
		}
		renderThanks(w, http.StatusOK, thanksData{Title: "Thank you. Here is your license.", Email: email, Key: key})
	})

	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintln(w, "ok")
	})
	return mux
}

// renderThanks writes the page with the given status.
func renderThanks(w http.ResponseWriter, status int, data thanksData) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(status)
	if err := thanksPage.Execute(w, data); err != nil {
		log.Printf("render failed: %v", err)
	}
}

// main starts the server on PORT (8080 when not set).
func main() {
	cfg, err := loadConfig(os.Getenv)
	if err != nil {
		log.Fatal(err)
	}
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	server := &http.Server{
		Addr:              ":" + port,
		Handler:           newHandler(cfg, &http.Client{Timeout: 10 * time.Second}),
		ReadHeaderTimeout: 10 * time.Second,
	}
	log.Printf("license server listening on :%s", port)
	log.Fatal(server.ListenAndServe())
}
