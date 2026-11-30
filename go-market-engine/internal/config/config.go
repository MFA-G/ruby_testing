package config

import (
	"os"
	"strconv"
	"time"
)

// Config holds runtime settings for the Go market engine.
// Defaults align directly with docker-compose.yml and market_core on :3000.
type Config struct {
	RailsAPIURL     string
	RedisAddr       string
	WSAddr          string
	SniperThreshold float64
	UndercutTickMin time.Duration
	UndercutTickMax time.Duration
	HoarderTickMin  time.Duration
	HoarderTickMax  time.Duration
	RestockInterval time.Duration
}

func Load() Config {
	return Config{
		RailsAPIURL:     envString("RAILS_API_URL", "http://127.0.0.1:3000"),
		RedisAddr:       envString("REDIS_ADDR", "127.0.0.1:6379"),
		WSAddr:          envString("WS_ADDR", ":8080"),
		SniperThreshold: envFloat("SNIPER_THRESHOLD", 0.80),
		UndercutTickMin: time.Duration(envInt("UNDERCUT_TICK_MIN_MS", 2200)) * time.Millisecond,
		UndercutTickMax: time.Duration(envInt("UNDERCUT_TICK_MAX_MS", 5500)) * time.Millisecond,
		HoarderTickMin:  time.Duration(envInt("HOARDER_TICK_MIN_MS", 2500)) * time.Millisecond,
		HoarderTickMax:  time.Duration(envInt("HOARDER_TICK_MAX_MS", 6000)) * time.Millisecond,
		RestockInterval: time.Duration(envInt("RESTOCK_INTERVAL_SEC", 45)) * time.Second,
	}
}

func envString(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func envInt(key string, fallback int) int {
	if v := os.Getenv(key); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			return n
		}
	}
	return fallback
}

func envFloat(key string, fallback float64) float64 {
	if v := os.Getenv(key); v != "" {
		if f, err := strconv.ParseFloat(v, 64); err == nil {
			return f
		}
	}
	return fallback
}
