package handlers

import (
	"context"
	"log"
	"time"

	"backend/internal/config"
	"backend/internal/database"
	"backend/internal/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

type communityBotPersona struct {
	Email    string
	Username string
	Alias    string
	Bio      string
}

type communityBotTopic struct {
	SeedKey        string
	PersonaEmail   string
	Category       string
	ChampionName   string
	Content        string
	InitialLikes   int
	StarterReplies []communityBotReply
}

type communityBotReply struct {
	PersonaEmail string
	Content      string
}

// Perfiles orgánicos con nombres completamente comunes para dinamizar el feed de debates.
var communityBotPersonas = []communityBotPersona{
	{
		Email:    "bot.robertt.arboleda@community.drafting.local",
		Username: "Robertt Arboleda",
		Alias:    "robertt_arboleda",
		Bio:      "Main Top y Mid. Siempre probando builds raras en clasificatoria.",
	},
	{
		Email:    "bot.joel.aguilar@community.drafting.local",
		Username: "Joel Aguilar",
		Alias:    "joel.aguilar",
		Bio:      "Jungla desde la temporada 2. Si no rotan al dragón no gankeo.",
	},
	{
		Email:    "bot.camila.mendoza@community.drafting.local",
		Username: "Camila Mendoza",
		Alias:    "cami_mendoza",
		Bio:      "Soporte / Mid. Opiniones sin filtro sobre el meta actual.",
	},
	{
		Email:    "bot.mateo.vargas@community.drafting.local",
		Username: "Mateo Vargas",
		Alias:    "mateovargas99",
		Bio:      "ADC sufridor. Buscando dúo que no se tiltee al minuto 3.",
	},
	{
		Email:    "bot.sofia.paredes@community.drafting.local",
		Username: "Sofía Paredes",
		Alias:    "sofi_paredes",
		Bio:      "Fan de los campeones de late game y las peleas de equipo.",
	},
	{
		Email:    "bot.diego.castillo@community.drafting.local",
		Username: "Diego Castillo",
		Alias:    "diego.castillo",
		Bio:      "Esmeralda / Diamante. Analizando drafts y counters cada parche.",
	},
	{
		Email:    "bot.valeria.morales@community.drafting.local",
		Username: "Valeria Morales",
		Alias:    "valemorales",
		Bio:      "Main asesinos y magos de burst.",
	},
	{
		Email:    "bot.andres.herrera@community.drafting.local",
		Username: "Andrés Herrera",
		Alias:    "andresh_wr",
		Bio:      "SoloQ enjoyer. Debatiendo qué está roto y qué es puro humo.",
	},
}

// Banco de publicaciones polémicas y preguntas para detonar conversación real entre jugadores.
var communityBotTopics = []communityBotTopic{
	{
		SeedKey:      "bot_malphite_ap_v1",
		PersonaEmail: "bot.robertt.arboleda@community.drafting.local",
		Category:     "polemica",
		ChampionName: "Malphite",
		Content:      "¿Qué tan fuerte está Malphite AP realmente? A veces siento que borra al ADC enemigo con un solo botón, pero si falla la R o le sacan Zhonyas queda totalmente inútil. ¿Lo ven viable para subir o es puro troll pick?",
		InitialLikes: 14,
		StarterReplies: []communityBotReply{
			{
				PersonaEmail: "bot.joel.aguilar@community.drafting.local",
				Content:      "Contra composiciones de 4 squishies es gratis, pero si el equipo necesita tanque y el top va full AP yo me tilteo instantáneo.",
			},
			{
				PersonaEmail: "bot.camila.mendoza@community.drafting.local",
				Content:      "En mid contra magos sin movilidad funciona demasiado bien, pero en top prefiero mil veces Malphite tanque.",
			},
		},
	},
	{
		SeedKey:      "bot_yasuo_adc_v1",
		PersonaEmail: "bot.joel.aguilar@community.drafting.local",
		Category:     "polemica",
		ChampionName: "Yasuo",
		Content:      "Opinión impopular: Yasuo en bot con un soporte de levantamiento (como Malphite o Nautilus) es más molesto que cualquier tirador tradicional. ¿Bancan o debería quedarse en Mid?",
		InitialLikes: 19,
		StarterReplies: []communityBotReply{
			{
				PersonaEmail: "bot.mateo.vargas@community.drafting.local",
				Content:      "Como main ADC odio jugar contra eso, su muro de viento me anula toda la pelea de nivel 5.",
			},
		},
	},
	{
		SeedKey:      "bot_yuumi_permaban_v1",
		PersonaEmail: "bot.camila.mendoza@community.drafting.local",
		Category:     "meta",
		ChampionName: "Yuumi",
		Content:      "¿Siguen gastando ban en Yuumi o ya hay soportes mucho más rotos en este parche? Siento que si el jungla enemigo se fedea y se le sube Yuumi, la partida se vuelve injugable.",
		InitialLikes: 23,
		StarterReplies: []communityBotReply{
			{
				PersonaEmail: "bot.sofia.paredes@community.drafting.local",
				Content:      "Permaban fijo. No importa si la línea va mal, se pega al bruiser con más oro y gana sola.",
			},
		},
	},
	{
		SeedKey:      "bot_lux_support_full_ap_v1",
		PersonaEmail: "bot.mateo.vargas@community.drafting.local",
		Category:     "builds",
		ChampionName: "Lux",
		Content:      "Pregunta seria para los que juegan Lux soporte: ¿por qué casi nadie arma objetos de utilidad y todos van directo a Luden + Rabadon robando súbditos? ¿Realmente sirve más así en SoloQ?",
		InitialLikes: 31,
		StarterReplies: []communityBotReply{
			{
				PersonaEmail: "bot.valeria.morales@community.drafting.local",
				Content:      "Si tu ADC no pega, alguien tiene que hacer daño jajaja. Pero robar oleada sí está prohibido.",
			},
		},
	},
	{
		SeedKey:      "bot_jungla_culpa_todo_v1",
		PersonaEmail: "bot.diego.castillo@community.drafting.local",
		Category:     "elo",
		ChampionName: "Lee Sin",
		Content:      "¿Cuál es el rol más difícil para carrear en Esmeralda y Diamante? Muchos dicen que Jungla controla el mapa, pero si tus tres líneas mueren antes del primer cangrejo no hay macro que te salve.",
		InitialLikes: 17,
		StarterReplies: []communityBotReply{
			{
				PersonaEmail: "bot.andres.herrera@community.drafting.local",
				Content:      "Mid con prioridad + buen roam sigue siendo lo más consistente para cerrar partidas rápido.",
			},
		},
	},
	{
		SeedKey:      "bot_teemo_top_utilidad_v1",
		PersonaEmail: "bot.sofia.paredes@community.drafting.local",
		Category:     "polemica",
		ChampionName: "Teemo",
		Content:      "Debate serio: ¿Teemo en Top gana la línea para perder la partida o bien jugado en objetivos con hongos es una pesadilla real?",
		InitialLikes: 12,
	},
	{
		SeedKey:      "bot_zed_counterplay_v1",
		PersonaEmail: "bot.valeria.morales@community.drafting.local",
		Category:     "meta",
		ChampionName: "Zed",
		Content:      "¿Sienten que Zed está balanceado ahora mismo o que con el combo básico ya te saca demasiado fácil de línea? ¿Cuál es su counter favorito contra él?",
		InitialLikes: 11,
	},
	{
		SeedKey:      "bot_surrender_minuto_10_v1",
		PersonaEmail: "bot.andres.herrera@community.drafting.local",
		Category:     "elo",
		ChampionName: "",
		Content:      "¿Son del equipo 'nunca rendirse porque el rival siempre tira la partida' o prefieren tirar FF rápido cuando van 2-18 y ahorrar salud mental?",
		InitialLikes: 26,
	},
	{
		SeedKey:      "bot_jinx_vs_kaisa_v1",
		PersonaEmail: "bot.mateo.vargas@community.drafting.local",
		Category:     "builds",
		ChampionName: "Kai'Sa",
		Content:      "Si tuvieran que elegir un solo ADC para escalar toda la temporada: ¿Kai'Sa por su movilidad y burst o Jinx por el reset en peleas de equipo?",
		InitialLikes: 15,
	},
	{
		SeedKey:      "bot_ahri_siempre_meta_v1",
		PersonaEmail: "bot.robertt.arboleda@community.drafting.local",
		Category:     "meta",
		ChampionName: "Ahri",
		Content:      "¿Existe algún parche donde Ahri sea mala? Siento que siempre es el pick más seguro de Mid sin importar qué campeones bufeen.",
		InitialLikes: 13,
	},
	{
		SeedKey:      "bot_garen_demasiado_facil_v1",
		PersonaEmail: "bot.joel.aguilar@community.drafting.local",
		Category:     "polemica",
		ChampionName: "Garen",
		Content:      "Garen aguanta como tanque, corre como asesino y ejecuta con daño verdadero. ¿De verdad un campeón tan sencillo debería tener tanto impacto en late?",
		InitialLikes: 21,
	},
	{
		SeedKey:      "bot_thresh_mejor_soporte_v1",
		PersonaEmail: "bot.camila.mendoza@community.drafting.local",
		Category:     "meta",
		ChampionName: "Thresh",
		Content:      "Un buen Thresh decide partidas enteras con una sola linterna. ¿Para ustedes cuál es el soporte con mayor techo de habilidad del juego?",
		InitialLikes: 16,
	},
}

// StartDebatesBotWorker inicializa los perfiles orgánicos y publica debates periódicamente sin duplicarlos.
func StartDebatesBotWorker() {
	StartDebatesBotWorkerWithContext(context.Background())
}

// StartDebatesBotWorkerWithContext ejecuta el worker orgánico respetando la cancelación del contexto al apagar.
func StartDebatesBotWorkerWithContext(ctx context.Context) {
	if !config.GetEnvBool("DEBATE_BOTS_ENABLED", true) {
		log.Println("[DebatesBots] Deshabilitado por configuración (DEBATE_BOTS_ENABLED=false)")
		return
	}

	intervalMinutes := config.GetEnvInt("DEBATE_BOT_INTERVAL_MINUTES", 180, 5, 1440)

	go func() {
		// Esperar un momento breve cancelable para asegurar conexión estable a DB
		bootTimer := time.NewTimer(3 * time.Second)
		select {
		case <-ctx.Done():
			bootTimer.Stop()
			return
		case <-bootTimer.C:
		}
		if database.DB == nil {
			return
		}

		personaMap := ensureCommunityBotPersonas(database.DB)
		if len(personaMap) == 0 {
			return
		}

		// Siembra inicial orgánica: publica los primeros 5 debates con horarios escalonados si aún no existen
		seedInitialDebateWave(database.DB, personaMap, 5)

		ticker := time.NewTicker(time.Duration(intervalMinutes) * time.Minute)
		defer ticker.Stop()

		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				if !publishNextBotDebate(database.DB, personaMap) {
					return // Todos los temas semilla fueron publicados; detener polling innecesario
				}
			}
		}
	}()
}

func ensureCommunityBotPersonas(db *gorm.DB) map[string]models.User {
	result := make(map[string]models.User, len(communityBotPersonas))
	for _, p := range communityBotPersonas {
		var u models.User
		err := db.Where("email = ?", p.Email).First(&u).Error
		if err == nil {
			result[p.Email] = u
			continue
		}
		u = models.User{
			Email:    p.Email,
			Username: p.Username,
			WRAlias:  p.Alias,
			Bio:      p.Bio,
			Role:     "community_bot",
		}
		if errCreate := db.Create(&u).Error; errCreate != nil {
			log.Printf("[DebatesBots] Error creando perfil %s: %v", p.Username, errCreate)
			continue
		}
		result[p.Email] = u
	}
	return result
}

func seedInitialDebateWave(db *gorm.DB, personaMap map[string]models.User, initialCount int) {
	now := time.Now()
	offsets := []time.Duration{
		18 * time.Minute,
		54 * time.Minute,
		2*time.Hour + 15*time.Minute,
		4*time.Hour + 40*time.Minute,
		8*time.Hour + 10*time.Minute,
	}

	for i := 0; i < initialCount && i < len(communityBotTopics); i++ {
		topic := communityBotTopics[i]
		createdAt := now.Add(-offsets[i%len(offsets)])
		createBotTopicIfMissing(db, personaMap, topic, createdAt)
	}
}

func publishNextBotDebate(db *gorm.DB, personaMap map[string]models.User) bool {
	for _, topic := range communityBotTopics {
		var count int64
		db.Model(&models.DebatePost{}).Where("bot_seed_key = ?", topic.SeedKey).Count(&count)
		if count == 0 {
			createBotTopicIfMissing(db, personaMap, topic, time.Now().UTC())
			return true
		}
	}
	return false
}

func createBotTopicIfMissing(
	db *gorm.DB,
	personaMap map[string]models.User,
	topic communityBotTopic,
	createdAt time.Time,
) {
	var existing int64
	db.Model(&models.DebatePost{}).Where("bot_seed_key = ?", topic.SeedKey).Count(&existing)
	if existing > 0 {
		return
	}

	author, ok := personaMap[topic.PersonaEmail]
	if !ok || author.ID == uuid.Nil {
		return
	}

	post := models.DebatePost{
		AuthorID:      author.ID,
		Content:       topic.Content,
		Category:      topic.Category,
		ChampionName:  topic.ChampionName,
		LikesCount:    topic.InitialLikes,
		CommentsCount: len(topic.StarterReplies),
		SharesCount:   topic.InitialLikes / 5,
		BotSeedKey:    topic.SeedKey,
		Active:        true,
		CreatedAt:     createdAt,
		UpdatedAt:     createdAt,
	}

	if err := db.Create(&post).Error; err != nil {
		log.Printf("[DebatesBots] Error publicando tema %s: %v", topic.SeedKey, err)
		return
	}

	for idx, rep := range topic.StarterReplies {
		repAuthor, okRep := personaMap[rep.PersonaEmail]
		if !okRep || repAuthor.ID == uuid.Nil {
			continue
		}
		replyTime := createdAt.Add(time.Duration(4+idx*5) * time.Minute)
		if replyTime.After(time.Now()) {
			replyTime = time.Now()
		}
		comment := models.DebateComment{
			PostID:     post.ID,
			UserID:     repAuthor.ID,
			Content:    rep.Content,
			LikesCount: 2 + idx,
			CreatedAt:  replyTime,
		}
		_ = db.Create(&comment).Error
	}
}
