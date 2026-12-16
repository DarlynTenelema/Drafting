package gemini

import "testing"

func TestParseDraftVisionJSON(t *testing.T) {
	raw := "```json\n{\"role\":\"Top\",\"bans\":[\"Darius\",\"Lux\"],\"allies\":[\"Lee Sin\"],\"enemies\":[\"Ahri\",\"Vi\"]}\n```"
	state, err := parseDraftVisionJSON(raw)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if state.Role != "Baron" {
		t.Fatalf("expected Baron, got %s", state.Role)
	}
	if len(state.Bans) != 2 || len(state.Allies) != 1 || len(state.Enemies) != 2 {
		t.Fatalf("unexpected slice lengths: %+v", state)
	}

	// Caso Blind Pick sin bans ni enemigos (null -> slice vacío, draft_phase -> first_pick)
	rawEmpty := `{"role":"ADC","bans":null,"allies":[],"enemies":null}`
	emptyState, err := parseDraftVisionJSON(rawEmpty)
	if err != nil {
		t.Fatalf("unexpected error on empty state: %v", err)
	}
	if emptyState.Role != "Dragon" {
		t.Fatalf("expected Dragon, got %s", emptyState.Role)
	}
	if emptyState.DraftPhase != "first_pick" {
		t.Fatalf("expected first_pick, got %s", emptyState.DraftPhase)
	}
	if emptyState.Bans == nil || emptyState.Enemies == nil {
		t.Fatalf("expected non-nil empty slices: %+v", emptyState.Bans)
	}

	// Caso 2da foto con campeón propio ya seleccionado (full_locked) + fallback de rol
	rawLocked := `{"role":"Auto","my_pick":"Ahri","bans":["Zed"],"allies":["Malphite","Lee Sin","Jinx","Lulu"],"enemies":["Orianna","Vi","Darius","Ezreal","Nami"]}`
	lockedState, err := parseDraftVisionJSON(rawLocked, "Mid")
	if err != nil {
		t.Fatalf("unexpected error on locked state: %v", err)
	}
	if lockedState.Role != "Mid" || lockedState.DraftPhase != "full_locked" || lockedState.MyPick != "Ahri" {
		t.Fatalf("unexpected locked state: %+v", lockedState)
	}

	// Caso Fase de Preparación (sin bans, 5 aliados = my_pick + 4 allies, 5 enemigos)
	rawPrep := `{"screen_type":"preparation_phase","role":"Baron","my_slot":3,"my_pick":"K'Sante","bans":["Garen"],"allies":["K'Sante","Syndra","Evelynn","Braum","Kai'Sa"],"enemies":["Miss Fortune","Ekko","Veigar","Vel'Koz","Sett"]}`
	prepState, err := parseDraftVisionJSON(rawPrep)
	if err != nil {
		t.Fatalf("unexpected error on prep state: %v", err)
	}
	if prepState.ScreenType != "preparation_phase" || prepState.DraftPhase != "full_locked" {
		t.Fatalf("expected preparation_phase/full_locked, got %+v", prepState)
	}
	if len(prepState.Bans) != 0 {
		t.Fatalf("expected 0 bans in preparation_phase, got %v", prepState.Bans)
	}
	if len(prepState.Allies) != 4 || len(prepState.Enemies) != 5 {
		t.Fatalf("expected 4 allies (excl my_pick) and 5 enemies, got allies=%v enemies=%v", prepState.Allies, prepState.Enemies)
	}

	// Caso Pantalla de Carga con enemy_by_role
	rawLoad := `{"screen_type":"loading_screen","role":"Barón","my_slot":1,"my_pick":"K'Sante","allies":["Evelynn","Syndra","Kai'Sa","Braum"],"enemies":["Sett","Ekko","Veigar","Miss Fortune","Vel'Koz"],"enemy_by_role":{"top":"Sett","jg":"Ekko","mid":"Veigar","adc":"Miss Fortune","sup":"Vel'Koz"}}`
	loadState, err := parseDraftVisionJSON(rawLoad)
	if err != nil {
		t.Fatalf("unexpected error on loading state: %v", err)
	}
	if loadState.ScreenType != "loading_screen" || loadState.Role != "Baron" || loadState.EnemyByRole["Baron"] != "Sett" || loadState.EnemyByRole["Support"] != "Vel'Koz" {
		t.Fatalf("unexpected loading state: %+v", loadState)
	}
}
