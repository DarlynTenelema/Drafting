package handlers

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"backend/internal/auth"
	"backend/internal/database"
	"backend/internal/models"

	"golang.org/x/crypto/bcrypt"
	"gorm.io/gorm"
)

type ManualRegisterRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
	DeviceID string `json:"device_id"`
}

type ManualLoginRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
	DeviceID string `json:"device_id"`
}

func ManualRegister(w http.ResponseWriter, r *http.Request) {
	var req ManualRegisterRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, "Invalid request body", http.StatusBadRequest)
		return
	}

	req.Email = strings.ToLower(strings.TrimSpace(req.Email))
	req.DeviceID = strings.TrimSpace(req.DeviceID)
	if req.Email == "" || req.Password == "" {
		http.Error(w, "Email and password are required", http.StatusBadRequest)
		return
	}
	if len(req.Password) < 6 || len(req.Password) > 72 {
		http.Error(w, "Password must be between 6 and 72 characters", http.StatusBadRequest)
		return
	}

	if req.DeviceID != "" {
		var bannedUser models.User
		if err := database.DB.Where("device_id = ? AND banned = ?", req.DeviceID, true).First(&bannedUser).Error; err == nil {
			http.Error(w, "Este dispositivo ha sido bloqueado por violar las normas de la comunidad.", http.StatusForbidden)
			return
		}
	}

	// Check if user already exists
	var existingUser models.User
	if err := database.DB.Where("email = ?", req.Email).First(&existingUser).Error; err == nil {
		http.Error(w, "Email already in use", http.StatusConflict)
		return
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		http.Error(w, "Database error", http.StatusInternalServerError)
		return
	}

	// Hash password
	hashedPassword, err := bcrypt.GenerateFromPassword([]byte(req.Password), bcrypt.DefaultCost)
	if err != nil {
		http.Error(w, "Error hashing password", http.StatusInternalServerError)
		return
	}

	// Create user aligned with V2 model wallets (same initial quota as GoogleLogin)
	now := time.Now().UTC()
	user := models.User{
		Email:                 req.Email,
		PasswordHash:          string(hashedPassword),
		DeviceID:              req.DeviceID,
		ClassicDaily:          models.ClassicDailyCap,
		ClassicLastRechargeAt: &now,
		DailyQueries:          models.ClassicDailyCap,
		BonusQueries:          0,
		AdQueries:             0,
		AvailableQueries:      models.ClassicDailyCap,
		LastDailyRewardDate:   now.Format("2006-01-02"),
		ModelsV2Migrated:      true,
	}

	if err := database.DB.Create(&user).Error; err != nil {
		http.Error(w, "Error creating user", http.StatusInternalServerError)
		return
	}

	// Generate JWT using User ID as the subject
	tokenStr, jti, err := auth.GenerateJWT(user.ID.String(), 365*24*time.Hour)
	if err != nil {
		http.Error(w, "Error generating token", http.StatusInternalServerError)
		return
	}

	user.SessionToken = jti
	database.DB.Save(&user)

	resp := AuthResponse{SessionToken: tokenStr}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(resp)
}

func ManualLogin(w http.ResponseWriter, r *http.Request) {
	var req ManualLoginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, "Invalid request body", http.StatusBadRequest)
		return
	}

	req.Email = strings.ToLower(strings.TrimSpace(req.Email))
	req.DeviceID = strings.TrimSpace(req.DeviceID)
	req.Email = strings.ToLower(strings.TrimSpace(req.Email))
	req.DeviceID = strings.TrimSpace(req.DeviceID)
	if req.Email == "" || req.Password == "" {
		http.Error(w, "Email and password are required", http.StatusBadRequest)
		return
	}
	if req.DeviceID != "" {
		var bannedUser models.User
		if err := database.DB.Where("device_id = ? AND banned = ?", req.DeviceID, true).First(&bannedUser).Error; err == nil {
			http.Error(w, "Este dispositivo ha sido bloqueado por violar las normas de la comunidad.", http.StatusForbidden)
			return
		}
	}
	if len(req.Password) < 6 || len(req.Password) > 72 {
		http.Error(w, "Password must be between 6 and 72 characters", http.StatusBadRequest)
		return
	}

	var user models.User
	if err := database.DB.Where("email = ?", req.Email).First(&user).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			http.Error(w, "Invalid email or password", http.StatusUnauthorized)
		} else {
			http.Error(w, "Database error", http.StatusInternalServerError)
		}
		return
	}

	if user.Banned {
		http.Error(w, "Tu cuenta ha sido bloqueada.", http.StatusForbidden)
		return
	}

	if req.DeviceID != "" && user.DeviceID != req.DeviceID {
		user.DeviceID = req.DeviceID
	}

	if user.PasswordHash == "" {
		http.Error(w, "Account uses Google login. Please wait until Google verification is complete.", http.StatusForbidden)
		return
	}

	// Compare password
	if err := bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte(req.Password)); err != nil {
		http.Error(w, "Invalid email or password", http.StatusUnauthorized)
		return
	}

	// Generate JWT
	tokenStr, jti, err := auth.GenerateJWT(user.ID.String(), 365*24*time.Hour)
	if err != nil {
		http.Error(w, "Error generating token", http.StatusInternalServerError)
		return
	}

	user.SessionToken = jti
	database.DB.Save(&user)

	resp := AuthResponse{SessionToken: tokenStr}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(resp)
}
