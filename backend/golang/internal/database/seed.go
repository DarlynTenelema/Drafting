package database

import (
	"log"

	"backend/internal/models"

	"gorm.io/gorm"
)

func seedInitialData(db *gorm.DB) {
	// Semillas iniciales para promociones destacadas si la tabla está vacía
	var promoCount int64
	db.Model(&models.FeaturedPromotion{}).Count(&promoCount)
	if promoCount == 0 {
		defaultPromos := []models.FeaturedPromotion{
			{
				Title:     "SC XXIII Oficial",
				Subtitle:  "Organizador Oficial de la Copa Latino Americana Anónima (C.L.A) • Sorteos y Transmisiones",
				Platform:  "Facebook Gaming",
				StreamURL: "https://www.facebook.com/profile.php?id=61556052170755",
				BadgeText: "ORGANIZADOR OFICIAL C.L.A",
				PromoCode: "SC23CLA",
				IsLive:    true,
				Active:    true,
				Priority:  10,
			},
			{
				Title:     "Convocatoria Casters C.L.A",
				Subtitle:  "¿Narrarás los Octavos de Final el 6 de Diciembre? Postúlate y patrocina tu canal",
				Platform:  "Twitch / TikTok Live",
				StreamURL: "/torneo",
				BadgeText: "CONVOCATORIA ABIERTA",
				PromoCode: "CASTERCLA",
				IsLive:    true,
				Active:    true,
				Priority:  8,
			},
		}
		for _, p := range defaultPromos {
			db.Create(&p)
		}
	}

	seedInitialTrivia(db)
}

func seedInitialTrivia(db *gorm.DB) {
	var count int64
	db.Model(&models.TriviaQuestion{}).Count(&count)
	if count > 0 {
		return
	}

	initialQuestions := []models.TriviaQuestion{
		// Criterio 1: ¿Cuánto cuesta este objeto? (item_cost)
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Fuerza de la Trinidad",
			CorrectAnswer: "3333",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Hoja del Rey Arruinado",
			CorrectAnswer: "3200",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Filo del Infinito",
			CorrectAnswer: "3400",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Sombrero Mortal de Rabadon",
			CorrectAnswer: "3500",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Cuchilla Oscura",
			CorrectAnswer: "3000",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Guantelete de Hielo",
			CorrectAnswer: "2700",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Calibrador de Sterak",
			CorrectAnswer: "3200",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Morellonomicón",
			CorrectAnswer: "2600",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Corazón de Hielo",
			CorrectAnswer: "2700",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryItemCost,
			Game:          "wild_rift",
			QuestionText:  "¿Cuánto cuesta este objeto?",
			TargetName:    "Sanguinaria",
			CorrectAnswer: "3300",
			Tolerance:     0,
			MonthTag:      "general",
			Active:        true,
		},

		// Criterio 2: ¿Qué se está armando? (build_path)
		{
			Category:      models.TriviaCategoryBuildPath,
			Game:          "wild_rift",
			QuestionText:  "¿Qué se está armando?",
			TargetName:    "Red de armado",
			Clues:         "Brillo + Bacteriófago + Furia",
			Options:       `["Fuerza de la Trinidad", "Cuchilla Oscura", "Guantelete de Hielo", "Calibrador de Sterak"]`,
			CorrectAnswer: "Fuerza de la Trinidad",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryBuildPath,
			Game:          "wild_rift",
			QuestionText:  "¿Qué se está armando?",
			TargetName:    "Red de armado",
			Clues:         "Espadón + Capa de Agilidad + Picacha",
			Options:       `["Filo del Infinito", "Sanguinaria", "Huracán de Runaan", "Cañón de Fuego Rápido"]`,
			CorrectAnswer: "Filo del Infinito",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryBuildPath,
			Game:          "wild_rift",
			QuestionText:  "¿Qué se está armando?",
			TargetName:    "Red de armado",
			Clues:         "Vara Innecesariamente Grande + Vara Innecesariamente Grande",
			Options:       `["Sombrero Mortal de Rabadon", "Bastón del Vacío", "Impulso Cósmico", "Báculo del Arcángel"]`,
			CorrectAnswer: "Sombrero Mortal de Rabadon",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryBuildPath,
			Game:          "wild_rift",
			QuestionText:  "¿Qué se está armando?",
			TargetName:    "Red de armado",
			Clues:         "Bacteriófago + Gemaluz",
			Options:       `["Cuchilla Oscura", "Rostro Espiritual", "Rompecascos", "Placa del Hombre Muerto"]`,
			CorrectAnswer: "Cuchilla Oscura",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryBuildPath,
			Game:          "wild_rift",
			QuestionText:  "¿Qué se está armando?",
			TargetName:    "Red de armado",
			Clues:         "Sable de Aguas Turbias + Arco Curvo",
			Options:       `["Hoja del Rey Arruinado", "Diente de Nashor", "Final del Ingenio", "Filo de la Noche"]`,
			CorrectAnswer: "Hoja del Rey Arruinado",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryBuildPath,
			Game:          "wild_rift",
			QuestionText:  "¿Qué se está armando?",
			TargetName:    "Red de armado",
			Clues:         "Malla del Guardián + Manto Anula-Magia",
			Options:       `["Fuerza de la Naturaleza", "Máscara Abisal", "Presagio de Randuin", "Malla de Espinas"]`,
			CorrectAnswer: "Presagio de Randuin",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryBuildPath,
			Game:          "wild_rift",
			QuestionText:  "¿Qué se está armando?",
			TargetName:    "Red de armado",
			Clues:         "Brillo + Sudario Glacial",
			Options:       `["Guantelete de Hielo", "Perdición del Liche", "Corazón de Hielo", "Gorgona"]`,
			CorrectAnswer: "Guantelete de Hielo",
			MonthTag:      "general",
			Active:        true,
		},

		// Criterio 3: ¿Cuál es el counter de este campeón? (counter)
		{
			Category:      models.TriviaCategoryCounter,
			Game:          "wild_rift",
			QuestionText:  "¿Cuál es el counter de este campeón?",
			TargetName:    "Darius",
			Options:       `["Vayne", "Garen", "Nasus", "Sion"]`,
			CorrectAnswer: "Vayne",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryCounter,
			Game:          "wild_rift",
			QuestionText:  "¿Cuál es el counter de este campeón?",
			TargetName:    "Maestro Yi",
			Options:       `["Rammus", "Kha'Zix", "Evelynn", "Olaf"]`,
			CorrectAnswer: "Rammus",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryCounter,
			Game:          "wild_rift",
			QuestionText:  "¿Cuál es el counter de este campeón?",
			TargetName:    "Zed",
			Options:       `["Lissandra", "Lux", "Veigar", "Ziggs"]`,
			CorrectAnswer: "Lissandra",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryCounter,
			Game:          "wild_rift",
			QuestionText:  "¿Cuál es el counter de este campeón?",
			TargetName:    "Yasuo",
			Options:       `["Renekton", "Ahri", "Lux", "Twisted Fate"]`,
			CorrectAnswer: "Renekton",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryCounter,
			Game:          "wild_rift",
			QuestionText:  "¿Cuál es el counter de este campeón?",
			TargetName:    "Vayne",
			Options:       `["Caitlyn", "Sivir", "Kai'Sa", "Jinx"]`,
			CorrectAnswer: "Caitlyn",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryCounter,
			Game:          "wild_rift",
			QuestionText:  "¿Cuál es el counter de este campeón?",
			TargetName:    "Nasus",
			Options:       `["Teemo", "Kayle", "Kassadin", "Vladimir"]`,
			CorrectAnswer: "Teemo",
			MonthTag:      "general",
			Active:        true,
		},
		{
			Category:      models.TriviaCategoryCounter,
			Game:          "wild_rift",
			QuestionText:  "¿Cuál es el counter de este campeón?",
			TargetName:    "Katarina",
			Options:       `["Galio", "Veigar", "Vel'Koz", "Lux"]`,
			CorrectAnswer: "Galio",
			MonthTag:      "general",
			Active:        true,
		},
	}

	for _, q := range initialQuestions {
		db.Create(&q)
	}
	log.Printf("Seeded %d initial trivia questions successfully.", len(initialQuestions))
}
