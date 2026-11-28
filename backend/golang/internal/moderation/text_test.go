package moderation

import "testing"

func TestCheckTextSafetyBlocksProhibitedContent(t *testing.T) {
	cases := []struct {
		name     string
		input    string
		category string
	}{
		{"racist slur EN", "you are a nigger", "hate_discrimination"},
		{"racist slur leetspeak", "eres un m4r1c0n", "hate_discrimination"},
		{"spaced evasion", "eres un p u t o", "hate_discrimination"},
		{"repeated letters", "puuuuutaaaa basura", "nsfw_sexual"},
		{"nsfw explicit", "manda nudes porfa", "nsfw_sexual"},
		{"gore threat", "te voy a matar en la vida real", "gore_violence"},
		{"severe insult ES", "hijo de puta mal jungla", "severe_offensive"},
		{"suicide incitement", "mejor matate bro", "hate_discrimination"},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			res := CheckTextSafety(tc.input)
			if !res.Blocked {
				t.Fatalf("expected %q to be blocked, got safe", tc.input)
			}
			if res.Category != tc.category {
				t.Fatalf("expected category %q for %q, got %q", tc.category, tc.input, res.Category)
			}
		})
	}
}

func TestCheckTextSafetyAllowsNormalGamingText(t *testing.T) {
	safeCases := []string{
		"Qué buena pentakill con Yasuo!",
		"Qué malo ese jungla, me robaron el barón jajaja",
		"gg ez mid diff, gran combo de Lee Sin",
		"Me sale bien la build en computadora y celular",
		"Asesino en mid lane, buen outplay con Zed",
		"Que manco el adc enemigo, buen clip!",
		"Wild Rift ranked diamante, sube más videos así",
	}

	for _, txt := range safeCases {
		res := CheckTextSafety(txt)
		if res.Blocked {
			t.Fatalf("expected gaming text %q to be allowed, got blocked (%s: %s)", txt, res.Category, res.Reason)
		}
	}
}
