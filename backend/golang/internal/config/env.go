package config

import (
	"log"
	"os"
	"strconv"
	"strings"

	"github.com/joho/godotenv"
)

func Load() {
	// Priority 1: If ENV_FILE is provided, try to load it (useful for local testing)
	if envPath := os.Getenv("ENV_FILE"); envPath != "" {
		if err := godotenv.Load(envPath); err != nil {
			log.Printf("Warning: failed to load env file %s: %v", envPath, err)
		} else {
			log.Printf("Loaded env file: %s", envPath)
		}
		return
	}

	// Default: try to load backend/.env relative to project root (convenience for local dev)
	if err := godotenv.Load("../../.env"); err == nil {
		log.Println("Loaded .env from backend/.env")
	} else {
		log.Println("No .env file loaded; using system environment variables.")
	}
}

func GetEnv(key, fallback string) string {
	value := os.Getenv(key)
	if value == "" {
		return fallback
	}
	return value
}

// GetEnvInt lee un entero de entorno acotado entre minVal y maxVal, o devuelve fallback.
func GetEnvInt(key string, fallback, minVal, maxVal int) int {
	raw := strings.TrimSpace(os.Getenv(key))
	if raw == "" {
		return fallback
	}
	v, err := strconv.Atoi(raw)
	if err != nil || v < minVal || (maxVal >= minVal && v > maxVal) {
		return fallback
	}
	return v
}

// GetEnvBool lee un booleano de entorno ("1", "true", "yes", "on"), o devuelve fallback.
func GetEnvBool(key string, fallback bool) bool {
	raw := strings.ToLower(strings.TrimSpace(os.Getenv(key)))
	switch raw {
	case "1", "true", "yes", "on":
		return true
	case "0", "false", "no", "off":
		return false
	default:
		return fallback
	}
}

// IsProduction indica si el servicio corre en modo producción.
func IsProduction() bool {
	return strings.EqualFold(strings.TrimSpace(os.Getenv("ENV")), "production")
}

// ValidateRequired will fatal in production if required variables are missing.
func ValidateRequired(keys ...string) {
	if !IsProduction() {
		return
	}
	for _, k := range keys {
		if strings.TrimSpace(os.Getenv(k)) == "" {
			log.Fatalf("Required env var %s is not set", k)
		}
	}
}
