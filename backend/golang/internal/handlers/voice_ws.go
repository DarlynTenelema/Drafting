package handlers

import (
	"net/http"
	"strings"
	"time"

	"backend/internal/middleware"
	"backend/internal/voice"

	"github.com/gorilla/websocket"
)

const (
	voiceWSWriteWait  = 10 * time.Second
	voiceWSPongWait   = 60 * time.Second
	voiceWSPingPeriod = 25 * time.Second
)

var voiceWSUpgrader = websocket.Upgrader{
	ReadBufferSize:  1024,
	WriteBufferSize: 1024,
	CheckOrigin: func(r *http.Request) bool {
		return true
	},
}

// HandleVoiceSignalWS establece el canal WebSocket autenticado para presencia online
// y entrega en tiempo real de invitaciones y eventos de sala de voz.
func HandleVoiceSignalWS(w http.ResponseWriter, r *http.Request) {
	token := ""
	if authHeader := r.Header.Get("Authorization"); strings.HasPrefix(authHeader, "Bearer ") {
		token = strings.TrimSpace(strings.TrimPrefix(authHeader, "Bearer "))
	}
	if token == "" {
		token = strings.TrimSpace(r.URL.Query().Get("token"))
	}
	if token == "" {
		http.Error(w, "Unauthorized", http.StatusUnauthorized)
		return
	}

	user, status, errMsg := middleware.AuthenticateToken(token)
	if user == nil {
		http.Error(w, errMsg, status)
		return
	}

	conn, err := voiceWSUpgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	defer conn.Close()

	ch := voice.Hub.Register(user.ID)
	defer voice.Hub.Unregister(user.ID, ch)

	// Confirmar conexión al cliente
	voice.Hub.SendToUser(user.ID, "connected", map[string]any{
		"user_id":    user.ID,
		"card_color": user.VoiceCardColor,
	})

	done := make(chan struct{})

	// Writer goroutine (mensajes del hub + ping periódico)
	go func() {
		ticker := time.NewTicker(voiceWSPingPeriod)
		defer ticker.Stop()
		for {
			select {
			case msg, ok := <-ch:
				_ = conn.SetWriteDeadline(time.Now().Add(voiceWSWriteWait))
				if !ok {
					_ = conn.WriteMessage(websocket.CloseMessage, []byte{})
					return
				}
				if err := conn.WriteMessage(websocket.TextMessage, msg); err != nil {
					return
				}
			case <-ticker.C:
				_ = conn.SetWriteDeadline(time.Now().Add(voiceWSWriteWait))
				if err := conn.WriteMessage(websocket.PingMessage, nil); err != nil {
					return
				}
			case <-done:
				return
			}
		}
	}()

	// Reader loop (mantiene viva la sesión y detecta desconexiones limpiamente)
	conn.SetReadLimit(2048)
	_ = conn.SetReadDeadline(time.Now().Add(voiceWSPongWait))
	conn.SetPongHandler(func(string) error {
		_ = conn.SetReadDeadline(time.Now().Add(voiceWSPongWait))
		return nil
	})
	for {
		if _, _, err := conn.ReadMessage(); err != nil {
			close(done)
			return
		}
	}
}
