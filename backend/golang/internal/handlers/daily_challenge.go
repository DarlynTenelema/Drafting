package handlers

import (
	"encoding/json"
	"log"
	"math"
	"net/http"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

type DailyChallengeOption struct {
	Name string `json:"name"`
	Slug string `json:"slug"`
}

type DailyChallengeItem struct {
	ID            string                 `json:"id"`
	Lane          string                 `json:"lane"`
	EnemyTeam     []DailyChallengeOption `json:"enemy_team"`
	Question      string                 `json:"question"`
	Options       []DailyChallengeOption `json:"options"`
	CorrectOption string                 `json:"-"`
	Explanation   string                 `json:"-"`
}

// Pool curado de Retos Diarios de Draft (Wild Rift).
// Todos los usuarios ven exactamente el mismo reto cada día calendario.
var dailyDraftChallenges = []DailyChallengeItem{
	{
		ID:   "dc_01",
		Lane: "Mid",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Yasuo", Slug: "yasuo"},
			{Name: "Lee Sin", Slug: "leesin"},
			{Name: "Malphite", Slug: "malphite"},
		},
		Question: "¿Qué campeón eliges en Mid para frenar esta composición de engage?",
		Options: []DailyChallengeOption{
			{Name: "Galio", Slug: "galio"},
			{Name: "Lux", Slug: "lux"},
			{Name: "Zed", Slug: "zed"},
			{Name: "Teemo", Slug: "teemo"},
		},
		CorrectOption: "Galio",
		Explanation:   "Galio corta el combo de Yasuo + Lee Sin con su provocación en área y protege a tu equipo cuando Malphite entra.",
	},
	{
		ID:   "dc_02",
		Lane: "Top",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Darius", Slug: "darius"},
			{Name: "Maestro Yi", Slug: "maestroyi"},
			{Name: "Yuumi", Slug: "yuumi"},
		},
		Question: "Te toca Top contra Darius y tienen Yi + Yuumi. ¿Cuál es el mejor pick?",
		Options: []DailyChallengeOption{
			{Name: "Jax", Slug: "jax"},
			{Name: "Nasus", Slug: "nasus"},
			{Name: "Garen", Slug: "garen"},
			{Name: "Sion", Slug: "sion"},
		},
		CorrectOption: "Jax",
		Explanation:   "El Contraataque de Jax bloquea los ataques básicos de Master Yi y le permite ganar intercambios cortos contra Darius.",
	},
	{
		ID:   "dc_03",
		Lane: "Soporte",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Draven", Slug: "draven"},
			{Name: "Nautilus", Slug: "nautilus"},
			{Name: "Katarina", Slug: "katarina"},
		},
		Question: "Vas Soporte contra mucho daño explosivo y enganche. ¿A quién pickeas?",
		Options: []DailyChallengeOption{
			{Name: "Braum", Slug: "braum"},
			{Name: "Sona", Slug: "sona"},
			{Name: "Senna", Slug: "senna"},
			{Name: "Pyke", Slug: "pyke"},
		},
		CorrectOption: "Braum",
		Explanation:   "Braum bloquea las hachas de Draven con su escudo e interrumpe la definitiva de Katarina al instante.",
	},
	{
		ID:   "dc_04",
		Lane: "ADC",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Rengar", Slug: "rengar"},
			{Name: "Zed", Slug: "zed"},
			{Name: "Blitzcrank", Slug: "blitzcrank"},
		},
		Question: "Dos asesinos enemigos vienen por ti. ¿Qué ADC sobrevive mejor?",
		Options: []DailyChallengeOption{
			{Name: "Xayah", Slug: "xayah"},
			{Name: "Jinx", Slug: "jinx"},
			{Name: "Jhin", Slug: "jhin"},
			{Name: "Miss Fortune", Slug: "missfortune"},
		},
		CorrectOption: "Xayah",
		Explanation:   "La definitiva de Xayah la vuelve inalcanzable justo cuando Rengar o Zed saltan sobre ella, y luego los inmoviliza.",
	},
	{
		ID:   "dc_05",
		Lane: "Jungla",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Dr. Mundo", Slug: "drmundo"},
			{Name: "Aatrox", Slug: "aatrox"},
			{Name: "Soraka", Slug: "soraka"},
		},
		Question: "El equipo rival tiene muchísima curación y vida. ¿Qué jungla brilla aquí?",
		Options: []DailyChallengeOption{
			{Name: "Gwen", Slug: "gwen"},
			{Name: "Evelynn", Slug: "evelynn"},
			{Name: "Rammus", Slug: "rammus"},
			{Name: "Kha'Zix", Slug: "khazix"},
		},
		CorrectOption: "Gwen",
		Explanation:   "Gwen derrite tanques con daño verdadero por porcentaje de vida máxima, ignorando la resistencia de Mundo y Aatrox.",
	},
	{
		ID:   "dc_06",
		Lane: "Mid",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Katarina", Slug: "katarina"},
			{Name: "Samira", Slug: "samira"},
			{Name: "Amumu", Slug: "amumu"},
		},
		Question: "Dos campeones con definitivas canalizadas. ¿Cuál Mid los apaga al instante?",
		Options: []DailyChallengeOption{
			{Name: "Lissandra", Slug: "lissandra"},
			{Name: "Veigar", Slug: "veigar"},
			{Name: "Brand", Slug: "brand"},
			{Name: "Ziggs", Slug: "ziggs"},
		},
		CorrectOption: "Lissandra",
		Explanation:   "Lissandra tiene control de masas instantáneo y dirigido con su R para cortar a Katarina o Samira antes de que barran la pelea.",
	},
	{
		ID:   "dc_07",
		Lane: "Soporte",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Leona", Slug: "leona"},
			{Name: "Tristana", Slug: "tristana"},
			{Name: "Vi", Slug: "vi"},
		},
		Question: "El enemigo quiere lanzarse encima de tu ADC todo el juego. ¿Quién lo impide?",
		Options: []DailyChallengeOption{
			{Name: "Alistar", Slug: "alistar"},
			{Name: "Soraka", Slug: "soraka"},
			{Name: "Brand", Slug: "brand"},
			{Name: "Seraphine", Slug: "seraphine"},
		},
		CorrectOption: "Alistar",
		Explanation:   "Alistar expulsa a Leona o Tristana apenas saltan y aguanta toda la iniciación de Vi con su definitiva.",
	},
	{
		ID:   "dc_08",
		Lane: "Top",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Vayne", Slug: "vayne"},
			{Name: "Teemo", Slug: "teemo"},
			{Name: "Caitlyn", Slug: "caitlyn"},
		},
		Question: "Mucho rango enemigo y poca resistencia. ¿Qué Top castiga esto sin piedad?",
		Options: []DailyChallengeOption{
			{Name: "Malphite", Slug: "malphite"},
			{Name: "Darius", Slug: "darius"},
			{Name: "Sett", Slug: "sett"},
			{Name: "Garen", Slug: "garen"},
		},
		CorrectOption: "Malphite",
		Explanation:   "Malphite escala armadura contra tiradores, reduce su velocidad de ataque y los elimina de un golpe al nivel 5.",
	},
	{
		ID:   "dc_09",
		Lane: "ADC",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Ornn", Slug: "ornn"},
			{Name: "Nautilus", Slug: "nautilus"},
			{Name: "Sion", Slug: "sion"},
		},
		Question: "Tres tanques gigantes en frente. ¿Qué tirador los derriba más rápido?",
		Options: []DailyChallengeOption{
			{Name: "Vayne", Slug: "vayne"},
			{Name: "Jhin", Slug: "jhin"},
			{Name: "Ezreal", Slug: "ezreal"},
			{Name: "Lucian", Slug: "lucian"},
		},
		CorrectOption: "Vayne",
		Explanation:   "Los Proyectiles de Plata de Vayne infligen daño verdadero según la vida máxima del objetivo, anulando toda su armadura.",
	},
	{
		ID:   "dc_10",
		Lane: "Jungla",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Maestro Yi", Slug: "maestroyi"},
			{Name: "Yasuo", Slug: "yasuo"},
			{Name: "Jinx", Slug: "jinx"},
		},
		Question: "Tres campeones que dependen de ataques básicos. ¿Qué jungla los counterea directo?",
		Options: []DailyChallengeOption{
			{Name: "Rammus", Slug: "rammus"},
			{Name: "Nidalee", Slug: "nidalee"},
			{Name: "Kindred", Slug: "kindred"},
			{Name: "Kayn", Slug: "kayn"},
		},
		CorrectOption: "Rammus",
		Explanation:   "Rammus devuelve daño con su armadura y obliga a Yi, Yasuo o Jinx a golpearse contra sus espinas.",
	},
	{
		ID:   "dc_11",
		Lane: "Mid",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Fizz", Slug: "fizz"},
			{Name: "Zed", Slug: "zed"},
			{Name: "Evelynn", Slug: "evelynn"},
		},
		Question: "Puro asesino enemigo buscando eliminarte de un combo. ¿Qué Mid resiste mejor?",
		Options: []DailyChallengeOption{
			{Name: "Vladimir", Slug: "vladimir"},
			{Name: "Lux", Slug: "lux"},
			{Name: "Orianna", Slug: "orianna"},
			{Name: "Syndra", Slug: "syndra"},
		},
		CorrectOption: "Vladimir",
		Explanation:   "El Charco de Sangre de Vladimir esquiva el tiburón de Fizz y la marca de Zed, mientras su curación lo mantiene sano.",
	},
	{
		ID:   "dc_12",
		Lane: "Soporte",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Blitzcrank", Slug: "blitzcrank"},
			{Name: "Thresh", Slug: "thresh"},
			{Name: "Ashe", Slug: "ashe"},
		},
		Question: "Mucho gancho y control de masas enemigo. ¿Qué soporte neutraliza sus iniciaciones?",
		Options: []DailyChallengeOption{
			{Name: "Morgana", Slug: "morgana"},
			{Name: "Yuumi", Slug: "yuumi"},
			{Name: "Sona", Slug: "sona"},
			{Name: "Lux", Slug: "lux"},
		},
		CorrectOption: "Morgana",
		Explanation:   "El Escudo Negro de Morgana bloquea por completo los ganchos de Blitzcrank/Thresh y la flecha de Ashe.",
	},
	{
		ID:   "dc_13",
		Lane: "Top",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Fiora", Slug: "fiora"},
			{Name: "Irelia", Slug: "irelia"},
			{Name: "Jax", Slug: "jax"},
		},
		Question: "El rival pickeó duelistas que quieren pelear 1v1 en línea. ¿Quién les gana la fase de líneas?",
		Options: []DailyChallengeOption{
			{Name: "Renekton", Slug: "renekton"},
			{Name: "Kayle", Slug: "kayle"},
			{Name: "Nasus", Slug: "nasus"},
			{Name: "Mundo", Slug: "drmundo"},
		},
		CorrectOption: "Renekton",
		Explanation:   "Renekton domina los intercambios tempranos con su aturdimiento y curación, impidiendo que escalen cómodos.",
	},
	{
		ID:   "dc_14",
		Lane: "Jungla",
		EnemyTeam: []DailyChallengeOption{
			{Name: "Jinx", Slug: "jinx"},
			{Name: "Lux", Slug: "lux"},
			{Name: "Senna", Slug: "senna"},
		},
		Question: "Composición enemiga frágil y sin movilidad. ¿Qué jungla los castiga al instante?",
		Options: []DailyChallengeOption{
			{Name: "Vi", Slug: "vi"},
			{Name: "Nunu y Willump", Slug: "nunuywillump"},
			{Name: "Shyvana", Slug: "shyvana"},
			{Name: "Amumu", Slug: "amumu"},
		},
		CorrectOption: "Vi",
		Explanation:   "La definitiva imparable de Vi garantiza atrapar a Jinx o Lux en cada pelea sin importar cuánta distancia pongan.",
	},
}

func getDailyChallengeForDate(dateKey string) DailyChallengeItem {
	t, err := time.Parse("2006-01-02", dateKey)
	if err != nil {
		return dailyDraftChallenges[0]
	}
	dayIndex := int(t.Unix() / 86400)
	if dayIndex < 0 {
		dayIndex = -dayIndex
	}
	return dailyDraftChallenges[dayIndex%len(dailyDraftChallenges)]
}

func buildVoteBreakdown(dateKey string, options []DailyChallengeOption) ([]map[string]interface{}, int) {
	type row struct {
		SelectedOption string
		Cnt            int
	}
	var rows []row
	_ = database.DB.Model(&models.DailyDraftVote{}).
		Select("selected_option, COUNT(*) as cnt").
		Where("challenge_date = ?", dateKey).
		Group("selected_option").
		Scan(&rows).Error

	counts := make(map[string]int, len(rows))
	total := 0
	for _, r := range rows {
		counts[r.SelectedOption] = r.Cnt
		total += r.Cnt
	}

	breakdown := make([]map[string]interface{}, 0, len(options))
	for _, opt := range options {
		c := counts[opt.Name]
		pct := 0
		if total > 0 {
			pct = int(math.Round(float64(c) * 100.0 / float64(total)))
		}
		breakdown = append(breakdown, map[string]interface{}{
			"name":    opt.Name,
			"slug":    opt.Slug,
			"percent": pct,
		})
	}
	return breakdown, total
}

func getUserDailyStreak(userID interface{}) (int, int) {
	var st models.DailyDraftStreak
	if err := database.DB.Where("user_id = ?", userID).First(&st).Error; err != nil {
		return 0, 0
	}
	return st.CurrentStreak, st.BestStreak
}

// GetDailyChallenge devuelve el Reto Diario de hoy, si el usuario ya votó, su racha y los porcentajes.
func GetDailyChallenge(w http.ResponseWriter, r *http.Request) {
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, "User context missing", http.StatusInternalServerError)
		return
	}

	today := matchCardTodayKey()
	challenge := getDailyChallengeForDate(today)
	currentStreak, bestStreak := getUserDailyStreak(user.ID)

	var existingVote models.DailyDraftVote
	hasVoted := database.DB.Where("challenge_date = ? AND user_id = ?", today, user.ID).First(&existingVote).Error == nil

	resp := map[string]interface{}{
		"date":           today,
		"challenge":      challenge,
		"has_voted":      hasVoted,
		"current_streak": currentStreak,
		"best_streak":    bestStreak,
	}

	if hasVoted {
		breakdown, totalVotes := buildVoteBreakdown(today, challenge.Options)
		resp["selected_option"] = existingVote.SelectedOption
		resp["is_correct"] = existingVote.IsCorrect
		resp["correct_option"] = challenge.CorrectOption
		resp["explanation"] = challenge.Explanation
		resp["results"] = breakdown
		if totalVotes >= 50 {
			resp["total_votes"] = totalVotes
		}
	}

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(resp)
}

type DailyChallengeVoteRequest struct {
	Option string `json:"option"`
}

// VoteDailyChallenge registra el voto único del día, actualiza la racha y devuelve porcentajes de la comunidad.
func VoteDailyChallenge(w http.ResponseWriter, r *http.Request) {
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, "User context missing", http.StatusInternalServerError)
		return
	}

	var req DailyChallengeVoteRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSONError(w, http.StatusBadRequest, "Opción inválida.")
		return
	}

	today := matchCardTodayKey()
	challenge := getDailyChallengeForDate(today)

	chosen := ""
	for _, opt := range challenge.Options {
		if strings.EqualFold(strings.TrimSpace(req.Option), opt.Name) {
			chosen = opt.Name
			break
		}
	}
	if chosen == "" {
		writeJSONError(w, http.StatusBadRequest, "El campeón elegido no pertenece al reto de hoy.")
		return
	}

	// Si ya votó hoy, devolvemos su resultado existente sin duplicar
	var existing models.DailyDraftVote
	if err := database.DB.Where("challenge_date = ? AND user_id = ?", today, user.ID).First(&existing).Error; err == nil {
		breakdown, totalVotes := buildVoteBreakdown(today, challenge.Options)
		cur, best := getUserDailyStreak(user.ID)
		resp := map[string]interface{}{
			"date":            today,
			"has_voted":       true,
			"selected_option": existing.SelectedOption,
			"is_correct":      existing.IsCorrect,
			"correct_option":  challenge.CorrectOption,
			"explanation":     challenge.Explanation,
			"results":         breakdown,
			"current_streak":  cur,
			"best_streak":     best,
		}
		if totalVotes >= 50 {
			resp["total_votes"] = totalVotes
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(resp)
		return
	}

	isCorrect := strings.EqualFold(chosen, challenge.CorrectOption)
	now := time.Now().UTC()

	vote := models.DailyDraftVote{
		BaseUUIDModel:  models.BaseUUIDModel{ID: uuid.New()},
		ChallengeDate:  today,
		UserID:         user.ID,
		SelectedOption: chosen,
		IsCorrect:      isCorrect,
		CreatedAt:      now,
	}
	if err := database.DB.Create(&vote).Error; err != nil {
		log.Printf("⚠️ [daily-challenge] Error guardando voto (user=%s date=%s): %v", user.ID, today, err)
		writeJSONError(w, http.StatusInternalServerError, "No pudimos guardar tu voto.")
		return
	}

	// Actualizar racha diaria
	loc := time.FixedZone("LATAM", -5*3600)
	yesterday := time.Now().In(loc).AddDate(0, 0, -1).Format("2006-01-02")

	var streak models.DailyDraftStreak
	err := database.DB.Where("user_id = ?", user.ID).First(&streak).Error
	if err != nil && err != gorm.ErrRecordNotFound {
		streak = models.DailyDraftStreak{UserID: user.ID}
	}
	streak.UserID = user.ID
	if streak.LastCompletedDate == yesterday {
		streak.CurrentStreak++
	} else if streak.LastCompletedDate != today {
		streak.CurrentStreak = 1
	}
	if streak.CurrentStreak > streak.BestStreak {
		streak.BestStreak = streak.CurrentStreak
	}
	streak.LastCompletedDate = today
	streak.UpdatedAt = now

	_ = database.DB.Clauses(clause.OnConflict{
		Columns: []clause.Column{{Name: "user_id"}},
		DoUpdates: clause.Assignments(map[string]interface{}{
			"current_streak":      streak.CurrentStreak,
			"best_streak":         streak.BestStreak,
			"last_completed_date": streak.LastCompletedDate,
			"updated_at":          now,
		}),
	}).Create(&streak).Error

	breakdown, totalVotes := buildVoteBreakdown(today, challenge.Options)
	resp := map[string]interface{}{
		"date":            today,
		"has_voted":       true,
		"selected_option": chosen,
		"is_correct":      isCorrect,
		"correct_option":  challenge.CorrectOption,
		"explanation":     challenge.Explanation,
		"results":         breakdown,
		"current_streak":  streak.CurrentStreak,
		"best_streak":     streak.BestStreak,
	}
	if totalVotes >= 50 {
		resp["total_votes"] = totalVotes
	}

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(resp)
}
