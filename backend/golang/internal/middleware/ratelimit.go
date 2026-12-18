package middleware

import (
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

type rateLimitEntry struct {
	count     int
	resetTime time.Time
}

// RateLimiter aplica límites por IP en memoria con limpieza periódica y cierre limpio.
type RateLimiter struct {
	maxRequests int
	window      time.Duration
	mu          sync.Mutex
	entries     map[string]*rateLimitEntry
	stopCh      chan struct{}
	stopOnce    sync.Once
}

// NewRateLimiter crea un RateLimiter con limpieza periódica en segundo plano.
func NewRateLimiter(maxRequests int, window time.Duration) *RateLimiter {
	rl := &RateLimiter{
		maxRequests: maxRequests,
		window:      window,
		entries:     make(map[string]*rateLimitEntry),
		stopCh:      make(chan struct{}),
	}

	go func() {
		ticker := time.NewTicker(5 * time.Minute)
		defer ticker.Stop()
		for {
			select {
			case <-ticker.C:
				now := time.Now()
				rl.mu.Lock()
				for k, v := range rl.entries {
					if now.After(v.resetTime) {
						delete(rl.entries, k)
					}
				}
				rl.mu.Unlock()
			case <-rl.stopCh:
				return
			}
		}
	}()

	return rl
}

// Stop detiene la goroutine de limpieza del RateLimiter.
func (rl *RateLimiter) Stop() {
	rl.stopOnce.Do(func() {
		close(rl.stopCh)
	})
}

// Allow registra un intento para la clave indicada y devuelve false si excede el límite.
func (rl *RateLimiter) Allow(key string) bool {
	now := time.Now()
	rl.mu.Lock()
	defer rl.mu.Unlock()

	entry, exists := rl.entries[key]
	if !exists || now.After(entry.resetTime) {
		rl.entries[key] = &rateLimitEntry{
			count:     1,
			resetTime: now.Add(rl.window),
		}
		return true
	}
	entry.count++
	return entry.count <= rl.maxRequests
}

// Handler retorna el middleware HTTP asociado al RateLimiter.
func (rl *RateLimiter) Handler(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !rl.Allow(ExtractClientIP(r)) {
			http.Error(w, "Demasiadas solicitudes. Por favor espera un momento.", http.StatusTooManyRequests)
			return
		}
		next.ServeHTTP(w, r)
	})
}

// RateLimitByIP aplica un límite de peticiones por ventana de tiempo por IP con limpieza periódica.
func RateLimitByIP(maxRequests int, window time.Duration) func(http.Handler) http.Handler {
	return NewRateLimiter(maxRequests, window).Handler
}

// ExtractClientIP obtiene la IP del cliente desde cabeceras de proxy o RemoteAddr.
func ExtractClientIP(r *http.Request) string {
	if xff := strings.TrimSpace(r.Header.Get("X-Forwarded-For")); xff != "" {
		if idx := strings.Index(xff, ","); idx != -1 {
			return strings.TrimSpace(xff[:idx])
		}
		return xff
	}
	if xri := strings.TrimSpace(r.Header.Get("X-Real-IP")); xri != "" {
		return xri
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}
