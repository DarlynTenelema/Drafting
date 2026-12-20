package handlers

import (
	"encoding/json"
	"testing"
)

func TestInferScreenFromPath(t *testing.T) {
	cases := map[string]string{
		"/api/v1/coach/chat":            "coach_chat",
		"/api/v1/coach/analyze-profile": "coach_profile",
		"/api/v1/draft/analyze":         "index",
		"/api/v1/trivia/question":       "trivia",
		"/api/v1/voice/rooms":           "voice_hub",
		"/api/v1/pass/status":           "store",
		"/api/v1/auth/me":               "",
	}
	for path, want := range cases {
		if got := inferScreenFromPath(path); got != want {
			t.Fatalf("inferScreenFromPath(%q) = %q, want %q", path, got, want)
		}
	}
}

func TestSanitizeMetadataJSON(t *testing.T) {
	if got := sanitizeMetadataJSON(nil); got != "{}" {
		t.Fatalf("expected {} for nil, got %s", got)
	}
	if got := sanitizeMetadataJSON(json.RawMessage(`"not-an-object"`)); got != "{}" {
		t.Fatalf("expected {} for non-object, got %s", got)
	}
	if got := sanitizeMetadataJSON(json.RawMessage(`{"tab": 2, "mode": "wr"}`)); got != `{"mode":"wr","tab":2}` {
		t.Fatalf("unexpected sanitized json: %s", got)
	}
}

func TestClampDurationSec(t *testing.T) {
	if clampDurationSec(-10) != 0 {
		t.Fatal("negative duration should clamp to 0")
	}
	if clampDurationSec(999999) != maxTelemetryDurationSec {
		t.Fatal("huge duration should clamp to max")
	}
	if clampDurationSec(120) != 120 {
		t.Fatal("valid duration should remain unchanged")
	}
}
