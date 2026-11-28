package middleware

import (
	"crypto/rand"
	"crypto/rsa"
	"encoding/base64"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (roundTrip roundTripFunc) RoundTrip(request *http.Request) (*http.Response, error) {
	return roundTrip(request)
}

func newTestJWKSCache(key *rsa.PrivateKey) *jwksCache {
	return &jwksCache{
		keys:      map[string]*rsa.PublicKey{"keycloak-test-key": &key.PublicKey},
		fetchedAt: time.Now(),
	}
}

func signTestToken(t *testing.T, method jwt.SigningMethod, claims jwt.MapClaims, key any) string {
	t.Helper()
	token := jwt.NewWithClaims(method, claims)
	token.Header["kid"] = "keycloak-test-key"
	signed, err := token.SignedString(key)
	if err != nil {
		t.Fatalf("sign JWT: %v", err)
	}
	return signed
}

func TestVerifyRS256JWT(t *testing.T) {
	privateKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate test key: %v", err)
	}
	cache := newTestJWKSCache(privateKey)
	validClaims := func() jwt.MapClaims {
		return jwt.MapClaims{
			"iss": "http://keycloak/realms/microservices-realm",
			"sub": "user-123",
			"exp": time.Now().Add(time.Minute).Unix(),
		}
	}

	t.Run("accepts valid RS256 claims", func(t *testing.T) {
		claims, err := verifyRS256JWT(signTestToken(t, jwt.SigningMethodRS256, validClaims(), privateKey), cache, "")
		if err != nil {
			t.Fatalf("expected valid JWT, got %v", err)
		}
		if claims["sub"] != "user-123" {
			t.Fatalf("unexpected subject: %v", claims["sub"])
		}
	})

	t.Run("rejects a different signing algorithm", func(t *testing.T) {
		token := signTestToken(t, jwt.SigningMethodHS256, validClaims(), []byte("test-secret"))
		if _, err := verifyRS256JWT(token, cache, ""); err == nil {
			t.Fatal("expected unsupported signing algorithm to be rejected")
		}
	})

	t.Run("requires expiration", func(t *testing.T) {
		claims := validClaims()
		delete(claims, "exp")
		if _, err := verifyRS256JWT(signTestToken(t, jwt.SigningMethodRS256, claims, privateKey), cache, ""); err == nil {
			t.Fatal("expected JWT without expiration to be rejected")
		}
	})

	t.Run("rejects expired tokens", func(t *testing.T) {
		claims := validClaims()
		claims["exp"] = time.Now().Add(-time.Minute).Unix()
		if _, err := verifyRS256JWT(signTestToken(t, jwt.SigningMethodRS256, claims, privateKey), cache, ""); err == nil {
			t.Fatal("expected expired JWT to be rejected")
		}
	})

	t.Run("rejects an unexpected issuer", func(t *testing.T) {
		if _, err := verifyRS256JWT(signTestToken(t, jwt.SigningMethodRS256, validClaims(), privateKey), cache, "https://issuer.example/realm"); err == nil {
			t.Fatal("expected issuer mismatch to be rejected")
		}
	})

	t.Run("rejects a tampered signature", func(t *testing.T) {
		parts := strings.Split(signTestToken(t, jwt.SigningMethodRS256, validClaims(), privateKey), ".")
		parts[2] = strings.Repeat("A", len(parts[2]))
		if _, err := verifyRS256JWT(strings.Join(parts, "."), cache, ""); err == nil {
			t.Fatal("expected tampered JWT to be rejected")
		}
	})
}

func TestParseRSAPublicKeyEnforcesKeyStrength(t *testing.T) {
	weakKey, err := rsa.GenerateKey(rand.Reader, 1024)
	if err != nil {
		t.Fatalf("generate weak test key: %v", err)
	}
	encode := base64.RawURLEncoding.EncodeToString

	if _, err := parseRSAPublicKey(encode(weakKey.N.Bytes()), encode([]byte{1, 0, 1})); err == nil {
		t.Fatal("expected RSA modulus below 2048 bits to be rejected")
	}

	strongKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate strong test key: %v", err)
	}
	if _, err := parseRSAPublicKey(encode(strongKey.N.Bytes()), encode([]byte{2})); err == nil {
		t.Fatal("expected an even RSA exponent to be rejected")
	}
	if _, err := parseRSAPublicKey(encode(strongKey.N.Bytes()), encode([]byte{1, 0, 1})); err != nil {
		t.Fatalf("expected valid 2048-bit RSA key to be accepted: %v", err)
	}
}

func TestJWKSCacheRefreshFiltersKeysAndCachesResults(t *testing.T) {
	privateKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate test key: %v", err)
	}
	encode := base64.RawURLEncoding.EncodeToString
	exponent := encode([]byte{1, 0, 1})
	responseBody := fmt.Sprintf(`{"keys":[{"kty":"RSA","kid":"signing-key","use":"sig","alg":"RS256","n":"%s","e":"%s"},{"kty":"RSA","kid":"encryption-key","use":"enc","alg":"RSA-OAEP","n":"%s","e":"%s"}]}`,
		encode(privateKey.N.Bytes()), exponent, encode(privateKey.N.Bytes()), exponent)
	cache := newJWKSCache("https://keycloak.example.test/jwks")
	cache.client = &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(strings.NewReader(responseBody)), Header: make(http.Header), Request: request}, nil
	})}
	key, err := cache.getKey("signing-key")
	if err != nil {
		t.Fatalf("load signing key: %v", err)
	}
	if key.N.Cmp(privateKey.N) != 0 {
		t.Fatal("loaded JWKS key does not match expected RSA modulus")
	}
	if _, err := cache.getKey("encryption-key"); err == nil {
		t.Fatal("encryption-only key must not be used to validate signatures")
	}
}

func TestJWKSCacheRefreshRejectsNonSuccessfulResponse(t *testing.T) {
	cache := newJWKSCache("https://keycloak.example.test/jwks")
	cache.client = &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		return &http.Response{StatusCode: http.StatusServiceUnavailable, Body: io.NopCloser(strings.NewReader("unavailable")), Header: make(http.Header), Request: request}, nil
	})}
	if err := cache.refresh(); err == nil {
		t.Fatal("expected non-200 JWKS response to fail")
	}
}
