package middleware

import (
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"log"
	"math/big"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/golang-jwt/jwt/v5"
)

type jwkKey struct {
	Kty string `json:"kty"`
	Kid string `json:"kid"`
	Use string `json:"use"`
	Alg string `json:"alg"`
	N   string `json:"n"`
	E   string `json:"e"`
}

type jwksResponse struct {
	Keys []jwkKey `json:"keys"`
}

type jwksCache struct {
	mu        sync.RWMutex
	keys      map[string]*rsa.PublicKey
	fetchedAt time.Time
	jwksURI   string
	client    *http.Client
}

func newJWKSCache(jwksURI string) *jwksCache {
	return &jwksCache{
		keys:    make(map[string]*rsa.PublicKey),
		jwksURI: jwksURI,
		client:  &http.Client{Timeout: 5 * time.Second},
	}
}

func (c *jwksCache) getKey(kid string) (*rsa.PublicKey, error) {
	c.mu.RLock()
	cachedKey, hasCached := c.keys[kid]
	fresh := time.Since(c.fetchedAt) < 5*time.Minute
	withinGrace := time.Since(c.fetchedAt) < 24*time.Hour
	c.mu.RUnlock()

	if fresh && hasCached {
		return cachedKey, nil
	}

	if err := c.refresh(); err != nil {
		if hasCached && withinGrace {
			log.Printf("WARN: JWKS refresh failed (%v); serving cached signing key for kid=%s within grace window", err, kid)
			return cachedKey, nil
		}
		return nil, err
	}

	c.mu.RLock()
	defer c.mu.RUnlock()
	if k, ok := c.keys[kid]; ok {
		return k, nil
	}
	return nil, errors.New("matching signing key not found in JWKS")
}

func (c *jwksCache) refresh() error {
	resp, err := c.client.Get(c.jwksURI)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return errors.New("JWKS endpoint returned non-200 status")
	}

	var parsed jwksResponse
	if err := json.NewDecoder(resp.Body).Decode(&parsed); err != nil {
		return err
	}

	next := make(map[string]*rsa.PublicKey)
	for _, k := range parsed.Keys {
		if k.Kty != "RSA" || k.N == "" || k.E == "" || (k.Use != "" && k.Use != "sig") || (k.Alg != "" && k.Alg != jwt.SigningMethodRS256.Alg()) {
			continue
		}
		pub, err := parseRSAPublicKey(k.N, k.E)
		if err == nil && k.Kid != "" {
			next[k.Kid] = pub
		}
	}

	c.mu.Lock()
	c.keys = next
	c.fetchedAt = time.Now()
	c.mu.Unlock()
	return nil
}

func parseRSAPublicKey(nStr, eStr string) (*rsa.PublicKey, error) {
	nBytes, err := base64.RawURLEncoding.DecodeString(nStr)
	if err != nil {
		return nil, err
	}
	eBytes, err := base64.RawURLEncoding.DecodeString(eStr)
	if err != nil {
		return nil, err
	}
	if len(eBytes) == 0 || len(eBytes) > 4 {
		return nil, errors.New("invalid RSA public exponent")
	}
	var eInt uint64
	for _, b := range eBytes {
		eInt = eInt<<8 | uint64(b)
	}
	modulus := new(big.Int).SetBytes(nBytes)
	if modulus.BitLen() < 2048 || eInt < 3 || eInt%2 == 0 {
		return nil, errors.New("RSA signing key does not meet minimum strength requirements")
	}
	return &rsa.PublicKey{
		N: modulus,
		E: int(eInt),
	}, nil
}

// KeycloakAuth validates RS256 Bearer JWTs against Keycloak JWKS using Go stdlib.
func KeycloakAuth() gin.HandlerFunc {
	if strings.EqualFold(os.Getenv("SECURITY_ENABLED"), "false") {
		return func(c *gin.Context) { c.Next() }
	}

	jwksURI := os.Getenv("KEYCLOAK_JWT_URI")
	if jwksURI == "" {
		jwksURI = "http://keycloak:8181/realms/microservices-realm/protocol/openid-connect/certs"
	}
	expectedIssuer := strings.TrimRight(os.Getenv("KEYCLOAK_ISSUER_URI"), "/")
	cache := newJWKSCache(jwksURI)

	return func(c *gin.Context) {
		authHeader := c.GetHeader("Authorization")
		if !strings.HasPrefix(authHeader, "Bearer ") {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "missing or invalid Authorization header"})
			return
		}
		token := strings.TrimPrefix(authHeader, "Bearer ")
		claims, err := verifyRS256JWT(token, cache, expectedIssuer)
		if err != nil {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "invalid or expired token"})
			return
		}
		if sub, ok := claims["sub"].(string); ok {
			c.Set("user_id", sub)
		}
		c.Next()
	}
}

func verifyRS256JWT(token string, cache *jwksCache, expectedIssuer string) (map[string]any, error) {
	claims := jwt.MapClaims{}
	parsedToken, err := jwt.ParseWithClaims(token, claims, func(parsedToken *jwt.Token) (any, error) {
		if parsedToken.Method != jwt.SigningMethodRS256 {
			return nil, errors.New("unsupported JWT signing method")
		}
		kid, ok := parsedToken.Header["kid"].(string)
		if !ok || kid == "" {
			return nil, errors.New("missing JWT key ID")
		}
		return cache.getKey(kid)
	}, jwt.WithValidMethods([]string{jwt.SigningMethodRS256.Alg()}), jwt.WithExpirationRequired())
	if err != nil {
		return nil, err
	}
	if !parsedToken.Valid {
		return nil, errors.New("invalid JWT")
	}
	validatedClaims, ok := parsedToken.Claims.(jwt.MapClaims)
	if !ok {
		return nil, errors.New("invalid JWT claims")
	}
	iss, _ := validatedClaims["iss"].(string)
	if expectedIssuer != "" {
		if strings.TrimRight(iss, "/") != expectedIssuer {
			return nil, errors.New("invalid token issuer")
		}
	} else if !strings.HasSuffix(strings.TrimRight(iss, "/"), "/realms/microservices-realm") {
		return nil, errors.New("invalid token realm")
	}

	return map[string]any(validatedClaims), nil
}
