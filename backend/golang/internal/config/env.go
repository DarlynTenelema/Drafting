package config

import (
	"log"
	"os"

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

// ValidateRequired will fatal in production if required variables are missing.
func ValidateRequired(keys ...string) {
	if os.Getenv("ENV") != "production" {
		// only enforce in production
		return
	}
	for _, k := range keys {
		if os.Getenv(k) == "" {
			log.Fatalf("Required env var %s is not set", k)
		}
	}
}
