package handlers

import (
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"
	"backend/internal/moderation"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// DebateQuotedPostResponse representa el resumen de una publicación citada al compartir.
type DebateQuotedPostResponse struct {
	ID           uuid.UUID `json:"id"`
	AuthorID     uuid.UUID `json:"author_id"`
	AuthorName   string    `json:"author_name"`
	AuthorHandle string    `json:"author_handle"`
	AuthorAvatar string    `json:"author_avatar"`
	Content      string    `json:"content"`
	Category     string    `json:"category"`
	ChampionName string    `json:"champion_name"`
	CreatedAt    time.Time `json:"created_at"`
}

// DebatePostResponse es la representación enriquecida que consume Flutter.
type DebatePostResponse struct {
	ID            uuid.UUID                 `json:"id"`
	AuthorID      uuid.UUID                 `json:"author_id"`
	AuthorName    string                    `json:"author_name"`
	AuthorHandle  string                    `json:"author_handle"`
	AuthorAvatar  string                    `json:"author_avatar"`
	AuthorIsPro   bool                      `json:"author_is_pro"`
	Content       string                    `json:"content"`
	Category      string                    `json:"category"`
	ChampionName  string                    `json:"champion_name"`
	QuotedPostID  *uuid.UUID                `json:"quoted_post_id,omitempty"`
	QuotedPost    *DebateQuotedPostResponse `json:"quoted_post,omitempty"`
	LikesCount    int                       `json:"likes_count"`
	CommentsCount int                       `json:"comments_count"`
	SharesCount   int                       `json:"shares_count"`
	HasLiked      bool                      `json:"has_liked"`
	IsOwner       bool                      `json:"is_owner"`
	CreatedAt     time.Time                 `json:"created_at"`
}

// DebateCommentResponse representa un comentario o respuesta a comentario.
type DebateCommentResponse struct {
	ID              uuid.UUID  `json:"id"`
	PostID          uuid.UUID  `json:"post_id"`
	UserID          uuid.UUID  `json:"user_id"`
	AuthorName      string     `json:"author_name"`
	AuthorHandle    string     `json:"author_handle"`
	AuthorAvatar    string     `json:"author_avatar"`
	AuthorIsPro     bool       `json:"author_is_pro"`
	ParentCommentID *uuid.UUID `json:"parent_comment_id,omitempty"`
	ReplyToUsername string     `json:"reply_to_username"`
	Content         string     `json:"content"`
	LikesCount      int        `json:"likes_count"`
	RepliesCount    int        `json:"replies_count"`
	HasLiked        bool       `json:"has_liked"`
	IsOwner         bool       `json:"is_owner"`
	CreatedAt       time.Time  `json:"created_at"`
}

func normalizeDebateCategory(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "polemica", "polémica":
		return "polemica"
	case "meta":
		return "meta"
	case "builds", "build":
		return "builds"
	case "elo", "ranked":
		return "elo"
	case "parche", "patch":
		return "parche"
	case "general":
		return "general"
	default:
		return "polemica"
	}
}

func buildDebateHandle(u *models.User) string {
	if u == nil {
		return "@invocador"
	}
	base := strings.TrimSpace(u.WRAlias)
	if base == "" {
		base = strings.TrimSpace(u.Username)
	}
	if base == "" {
		base = "invocador"
	}
	var b strings.Builder
	for _, r := range strings.ToLower(base) {
		switch r {
		case 'á', 'à', 'ä', 'â':
			b.WriteByte('a')
		case 'é', 'è', 'ë', 'ê':
			b.WriteByte('e')
		case 'í', 'ì', 'ï', 'î':
			b.WriteByte('i')
		case 'ó', 'ò', 'ö', 'ô':
			b.WriteByte('o')
		case 'ú', 'ù', 'ü', 'û':
			b.WriteByte('u')
		case 'ñ':
			b.WriteByte('n')
		case ' ', '-':
			b.WriteByte('_')
		default:
			if unicode.IsLetter(r) || unicode.IsDigit(r) || r == '_' || r == '.' {
				b.WriteRune(r)
			}
		}
	}
	handle := strings.Trim(b.String(), "_.")
	if handle == "" {
		handle = "invocador"
	}
	if len(handle) > 22 {
		handle = handle[:22]
	}
	return "@" + handle
}

func isUserProForDebate(u *models.User) bool {
	if u == nil || u.Role == "community_bot" {
		return false
	}
	if u.PassStatus == "active" || u.PassStatus == "trial" {
		return true
	}
	if u.ActivePlan != nil && (*u.ActivePlan == "pro" || *u.ActivePlan == "plus") {
		return true
	}
	return false
}

func hydrateDebatePosts(posts []models.DebatePost, currentUser *models.User) []DebatePostResponse {
	if len(posts) == 0 {
		return []DebatePostResponse{}
	}

	userIDSet := make(map[uuid.UUID]struct{})
	quotedIDSet := make(map[uuid.UUID]struct{})
	postIDs := make([]uuid.UUID, 0, len(posts))

	for _, p := range posts {
		postIDs = append(postIDs, p.ID)
		userIDSet[p.AuthorID] = struct{}{}
		if p.QuotedPostID != nil && *p.QuotedPostID != uuid.Nil {
			quotedIDSet[*p.QuotedPostID] = struct{}{}
		}
	}

	// Cargar posts citados en una sola consulta
	quotedMap := make(map[uuid.UUID]models.DebatePost)
	if len(quotedIDSet) > 0 {
		quotedIDs := make([]uuid.UUID, 0, len(quotedIDSet))
		for id := range quotedIDSet {
			quotedIDs = append(quotedIDs, id)
		}
		var quotedPosts []models.DebatePost
		database.DB.Where("id IN ? AND active = ?", quotedIDs, true).Find(&quotedPosts)
		for _, qp := range quotedPosts {
			quotedMap[qp.ID] = qp
			userIDSet[qp.AuthorID] = struct{}{}
		}
	}

	// Cargar autores en lote
	userIDs := make([]uuid.UUID, 0, len(userIDSet))
	for id := range userIDSet {
		userIDs = append(userIDs, id)
	}
	userMap := make(map[uuid.UUID]models.User)
	if len(userIDs) > 0 {
		var users []models.User
		database.DB.Select("id, username, wr_alias, profile_pic, role, pass_status, active_plan").
			Where("id IN ?", userIDs).Find(&users)
		for _, u := range users {
			userMap[u.ID] = u
		}
	}

	// Cargar likes del usuario actual en lote
	likedMap := make(map[uuid.UUID]bool)
	if currentUser != nil && currentUser.ID != uuid.Nil {
		var likes []models.DebatePostLike
		database.DB.Select("post_id").Where("user_id = ? AND post_id IN ?", currentUser.ID, postIDs).Find(&likes)
		for _, l := range likes {
			likedMap[l.PostID] = true
		}
	}

	out := make([]DebatePostResponse, 0, len(posts))
	for _, p := range posts {
		author, hasAuthor := userMap[p.AuthorID]
		authorName := "Invocador"
		authorHandle := "@invocador"
		authorAvatar := ""
		authorIsPro := false
		if hasAuthor {
			if strings.TrimSpace(author.Username) != "" {
				authorName = author.Username
			}
			authorHandle = buildDebateHandle(&author)
			authorAvatar = author.ProfilePic
			authorIsPro = isUserProForDebate(&author)
		}

		var quotedResp *DebateQuotedPostResponse
		if p.QuotedPostID != nil {
			if qp, ok := quotedMap[*p.QuotedPostID]; ok {
				qAuthor, qHasAuthor := userMap[qp.AuthorID]
				qName := "Invocador"
				qHandle := "@invocador"
				qAvatar := ""
				if qHasAuthor {
					if strings.TrimSpace(qAuthor.Username) != "" {
						qName = qAuthor.Username
					}
					qHandle = buildDebateHandle(&qAuthor)
					qAvatar = qAuthor.ProfilePic
				}
				quotedResp = &DebateQuotedPostResponse{
					ID:           qp.ID,
					AuthorID:     qp.AuthorID,
					AuthorName:   qName,
					AuthorHandle: qHandle,
					AuthorAvatar: qAvatar,
					Content:      qp.Content,
					Category:     qp.Category,
					ChampionName: qp.ChampionName,
					CreatedAt:    qp.CreatedAt,
				}
			}
		}

		out = append(out, DebatePostResponse{
			ID:            p.ID,
			AuthorID:      p.AuthorID,
			AuthorName:    authorName,
			AuthorHandle:  authorHandle,
			AuthorAvatar:  authorAvatar,
			AuthorIsPro:   authorIsPro,
			Content:       p.Content,
			Category:      p.Category,
			ChampionName:  p.ChampionName,
			QuotedPostID:  p.QuotedPostID,
			QuotedPost:    quotedResp,
			LikesCount:    p.LikesCount,
			CommentsCount: p.CommentsCount,
			SharesCount:   p.SharesCount,
			HasLiked:      likedMap[p.ID],
			IsOwner:       currentUser != nil && currentUser.ID == p.AuthorID,
			CreatedAt:     p.CreatedAt,
		})
	}
	return out
}

// GetDebatesFeed lista publicaciones de debate con filtro de categoría y ordenamiento (recientes o tendencia).
func GetDebatesFeed(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	currentUser, _ := r.Context().Value(middleware.UserContextKey).(*models.User)

	category := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("category")))
	sortBy := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("sort")))

	limit := 20
	if l, err := strconv.Atoi(r.URL.Query().Get("limit")); err == nil && l >= 1 && l <= 50 {
		limit = l
	}
	offset := 0
	if o, err := strconv.Atoi(r.URL.Query().Get("offset")); err == nil && o >= 0 {
		offset = o
	}

	q := database.DB.Model(&models.DebatePost{}).Where("active = ?", true)
	if category != "" && category != "all" && category != "todos" {
		q = q.Where("category = ?", normalizeDebateCategory(category))
	}

	if sortBy == "recent" || sortBy == "recientes" {
		q = q.Order("created_at DESC")
	} else {
		// Ranking inteligente automático: combina frescura (decaimiento temporal) + interacción real
		q = q.Order("((likes_count * 2 + comments_count * 3 + shares_count * 2 + 1)::float / POWER(GREATEST(0, EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0) + 2.0, 1.35)) DESC, created_at DESC")
	}

	var posts []models.DebatePost
	if err := q.Limit(limit + 1).Offset(offset).Find(&posts).Error; err != nil {
		http.Error(w, `{"error":"Error al cargar los debates"}`, http.StatusInternalServerError)
		return
	}

	hasMore := false
	if len(posts) > limit {
		hasMore = true
		posts = posts[:limit]
	}

	hydrated := hydrateDebatePosts(posts, currentUser)
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"posts":    hydrated,
		"has_more": hasMore,
	})
}

// CreateDebatePost crea una nueva publicación o una cita (responder a publicación al compartir).
func CreateDebatePost(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}
	if user.Banned {
		http.Error(w, `{"error":"Tu cuenta tiene restricciones activas"}`, http.StatusForbidden)
		return
	}

	var req struct {
		Content      string `json:"content"`
		Category     string `json:"category"`
		ChampionName string `json:"champion_name"`
		QuotedPostID string `json:"quoted_post_id"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Solicitud inválida"}`, http.StatusBadRequest)
		return
	}

	content := strings.TrimSpace(req.Content)
	if len([]rune(content)) < 3 {
		http.Error(w, `{"error":"Escribe al menos 3 caracteres para publicar tu argumento"}`, http.StatusBadRequest)
		return
	}
	if len([]rune(content)) > 600 {
		http.Error(w, `{"error":"La publicación no puede superar los 600 caracteres"}`, http.StatusBadRequest)
		return
	}

	if modRes := moderation.CheckTextSafety(content); modRes.Blocked {
		w.WriteHeader(http.StatusBadRequest)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": modRes.Reason})
		return
	}

	var quotedID *uuid.UUID
	if strings.TrimSpace(req.QuotedPostID) != "" {
		parsed, err := uuid.Parse(strings.TrimSpace(req.QuotedPostID))
		if err != nil {
			http.Error(w, `{"error":"ID de publicación citada inválido"}`, http.StatusBadRequest)
			return
		}
		quotedID = &parsed
	}

	post := models.DebatePost{
		AuthorID:     user.ID,
		Content:      content,
		Category:     normalizeDebateCategory(req.Category),
		ChampionName: strings.TrimSpace(req.ChampionName),
		QuotedPostID: quotedID,
		Active:       true,
	}

	err := database.DB.Transaction(func(tx *gorm.DB) error {
		if quotedID != nil {
			var target models.DebatePost
			if errFind := tx.Select("id").First(&target, "id = ? AND active = ?", *quotedID, true).Error; errFind != nil {
				return errFind
			}
			if errUpd := tx.Model(&models.DebatePost{}).Where("id = ?", *quotedID).
				Update("shares_count", gorm.Expr("shares_count + 1")).Error; errUpd != nil {
				return errUpd
			}
		}
		return tx.Create(&post).Error
	})
	if err != nil {
		http.Error(w, `{"error":"No se pudo publicar el debate"}`, http.StatusInternalServerError)
		return
	}

	hydrated := hydrateDebatePosts([]models.DebatePost{post}, user)
	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"post": hydrated[0],
	})
}

// ToggleLikeDebatePost alterna el botón "Me encanta" en una publicación.
func ToggleLikeDebatePost(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	postID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de publicación inválido"}`, http.StatusBadRequest)
		return
	}

	var liked bool
	var likesCount int

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		var existing models.DebatePostLike
		findErr := tx.Where("post_id = ? AND user_id = ?", postID, user.ID).First(&existing).Error
		if findErr == nil {
			if errDel := tx.Delete(&existing).Error; errDel != nil {
				return errDel
			}
			if errUpd := tx.Model(&models.DebatePost{}).Where("id = ?", postID).
				Update("likes_count", gorm.Expr("GREATEST(0, likes_count - 1)")).Error; errUpd != nil {
				return errUpd
			}
			liked = false
		} else {
			newLike := models.DebatePostLike{PostID: postID, UserID: user.ID}
			if errIns := tx.Create(&newLike).Error; errIns != nil {
				return errIns
			}
			if errUpd := tx.Model(&models.DebatePost{}).Where("id = ?", postID).
				Update("likes_count", gorm.Expr("likes_count + 1")).Error; errUpd != nil {
				return errUpd
			}
			liked = true
		}

		var updated models.DebatePost
		if errGet := tx.Select("likes_count").First(&updated, "id = ?", postID).Error; errGet != nil {
			return errGet
		}
		likesCount = updated.LikesCount
		return nil
	})
	if err != nil {
		http.Error(w, `{"error":"Error al procesar Me encanta"}`, http.StatusInternalServerError)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"liked":       liked,
		"likes_count": likesCount,
	})
}

// ShareDebatePost incrementa el contador de compartidos cuando se comparte directamente.
func ShareDebatePost(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	postID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de publicación inválido"}`, http.StatusBadRequest)
		return
	}

	if err := database.DB.Model(&models.DebatePost{}).Where("id = ? AND active = ?", postID, true).
		Update("shares_count", gorm.Expr("shares_count + 1")).Error; err != nil {
		http.Error(w, `{"error":"Error al registrar compartido"}`, http.StatusInternalServerError)
		return
	}

	var updated models.DebatePost
	if err := database.DB.Select("shares_count").First(&updated, "id = ?", postID).Error; err != nil {
		http.Error(w, `{"error":"Publicación no encontrada"}`, http.StatusNotFound)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"shares_count": updated.SharesCount,
	})
}

// DeleteDebatePost permite al autor eliminar su propia publicación.
func DeleteDebatePost(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	postID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de publicación inválido"}`, http.StatusBadRequest)
		return
	}

	var post models.DebatePost
	if err := database.DB.First(&post, "id = ?", postID).Error; err != nil {
		http.Error(w, `{"error":"Publicación no encontrada"}`, http.StatusNotFound)
		return
	}
	if post.AuthorID != user.ID && user.Role != "admin" {
		http.Error(w, `{"error":"No tienes permiso para eliminar esta publicación"}`, http.StatusForbidden)
		return
	}

	if err := database.DB.Delete(&post).Error; err != nil {
		http.Error(w, `{"error":"Error al eliminar publicación"}`, http.StatusInternalServerError)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{"deleted": true})
}

// GetDebateComments retorna comentarios y respuestas anidadas de una publicación.
func GetDebateComments(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	currentUser, _ := r.Context().Value(middleware.UserContextKey).(*models.User)

	postID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de publicación inválido"}`, http.StatusBadRequest)
		return
	}

	var comments []models.DebateComment
	if err := database.DB.Where("post_id = ?", postID).
		Order("created_at ASC").
		Limit(200).
		Find(&comments).Error; err != nil {
		http.Error(w, `{"error":"Error al cargar comentarios"}`, http.StatusInternalServerError)
		return
	}

	if len(comments) == 0 {
		_ = json.NewEncoder(w).Encode(map[string]interface{}{"comments": []DebateCommentResponse{}})
		return
	}

	userIDSet := make(map[uuid.UUID]struct{})
	commentIDs := make([]uuid.UUID, 0, len(comments))
	for _, c := range comments {
		commentIDs = append(commentIDs, c.ID)
		userIDSet[c.UserID] = struct{}{}
	}

	userIDs := make([]uuid.UUID, 0, len(userIDSet))
	for id := range userIDSet {
		userIDs = append(userIDs, id)
	}
	userMap := make(map[uuid.UUID]models.User)
	var users []models.User
	database.DB.Select("id, username, wr_alias, profile_pic, role, pass_status, active_plan").
		Where("id IN ?", userIDs).Find(&users)
	for _, u := range users {
		userMap[u.ID] = u
	}

	likedMap := make(map[uuid.UUID]bool)
	if currentUser != nil && currentUser.ID != uuid.Nil {
		var likes []models.DebateCommentLike
		database.DB.Select("comment_id").Where("user_id = ? AND comment_id IN ?", currentUser.ID, commentIDs).Find(&likes)
		for _, l := range likes {
			likedMap[l.CommentID] = true
		}
	}

	resp := make([]DebateCommentResponse, 0, len(comments))
	for _, c := range comments {
		u, hasUser := userMap[c.UserID]
		name := "Invocador"
		handle := "@invocador"
		avatar := ""
		isPro := false
		if hasUser {
			if strings.TrimSpace(u.Username) != "" {
				name = u.Username
			}
			handle = buildDebateHandle(&u)
			avatar = u.ProfilePic
			isPro = isUserProForDebate(&u)
		}
		resp = append(resp, DebateCommentResponse{
			ID:              c.ID,
			PostID:          c.PostID,
			UserID:          c.UserID,
			AuthorName:      name,
			AuthorHandle:    handle,
			AuthorAvatar:    avatar,
			AuthorIsPro:     isPro,
			ParentCommentID: c.ParentCommentID,
			ReplyToUsername: c.ReplyToUsername,
			Content:         c.Content,
			LikesCount:      c.LikesCount,
			RepliesCount:    c.RepliesCount,
			HasLiked:        likedMap[c.ID],
			IsOwner:         currentUser != nil && currentUser.ID == c.UserID,
			CreatedAt:       c.CreatedAt,
		})
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{"comments": resp})
}

// CreateDebateComment agrega un comentario o una respuesta a un comentario existente.
func CreateDebateComment(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}
	if user.Banned {
		http.Error(w, `{"error":"Tu cuenta tiene restricciones activas"}`, http.StatusForbidden)
		return
	}

	postID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de publicación inválido"}`, http.StatusBadRequest)
		return
	}

	var req struct {
		Content         string `json:"content"`
		ParentCommentID string `json:"parent_comment_id"`
		ReplyToUsername string `json:"reply_to_username"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Solicitud inválida"}`, http.StatusBadRequest)
		return
	}

	content := strings.TrimSpace(req.Content)
	if len([]rune(content)) < 1 {
		http.Error(w, `{"error":"El comentario no puede estar vacío"}`, http.StatusBadRequest)
		return
	}
	if len([]rune(content)) > 400 {
		http.Error(w, `{"error":"El comentario no puede superar los 400 caracteres"}`, http.StatusBadRequest)
		return
	}

	if modRes := moderation.CheckTextSafety(content); modRes.Blocked {
		w.WriteHeader(http.StatusBadRequest)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": modRes.Reason})
		return
	}

	var parentID *uuid.UUID
	replyToName := strings.TrimSpace(req.ReplyToUsername)
	if strings.TrimSpace(req.ParentCommentID) != "" {
		parsed, err := uuid.Parse(strings.TrimSpace(req.ParentCommentID))
		if err != nil {
			http.Error(w, `{"error":"ID de comentario padre inválido"}`, http.StatusBadRequest)
			return
		}
		parentID = &parsed
	}

	comment := models.DebateComment{
		PostID:          postID,
		UserID:          user.ID,
		ParentCommentID: parentID,
		ReplyToUsername: replyToName,
		Content:         content,
	}

	var updatedPostComments int
	err = database.DB.Transaction(func(tx *gorm.DB) error {
		var post models.DebatePost
		if errFind := tx.Select("id").First(&post, "id = ? AND active = ?", postID, true).Error; errFind != nil {
			return errFind
		}

		if parentID != nil {
			var parent models.DebateComment
			if errP := tx.First(&parent, "id = ? AND post_id = ?", *parentID, postID).Error; errP != nil {
				return errP
			}
			// Si el usuario responde a una sub-respuesta, agrupamos bajo el comentario raíz
			// manteniendo reply_to_username para mostrar "@Nombre" de forma limpia estilo X/FB.
			rootID := parent.ID
			if parent.ParentCommentID != nil && *parent.ParentCommentID != uuid.Nil {
				rootID = *parent.ParentCommentID
			}
			comment.ParentCommentID = &rootID
			if comment.ReplyToUsername == "" {
				var parentAuthor models.User
				if errU := tx.Select("username").First(&parentAuthor, "id = ?", parent.UserID).Error; errU == nil {
					comment.ReplyToUsername = parentAuthor.Username
				}
			}
			if errUpd := tx.Model(&models.DebateComment{}).Where("id = ?", rootID).
				Update("replies_count", gorm.Expr("replies_count + 1")).Error; errUpd != nil {
				return errUpd
			}
		}

		if errIns := tx.Create(&comment).Error; errIns != nil {
			return errIns
		}
		if errUpd := tx.Model(&models.DebatePost{}).Where("id = ?", postID).
			Update("comments_count", gorm.Expr("comments_count + 1")).Error; errUpd != nil {
			return errUpd
		}
		var refreshed models.DebatePost
		if errGet := tx.Select("comments_count").First(&refreshed, "id = ?", postID).Error; errGet != nil {
			return errGet
		}
		updatedPostComments = refreshed.CommentsCount
		return nil
	})
	if err != nil {
		http.Error(w, `{"error":"No se pudo publicar el comentario"}`, http.StatusInternalServerError)
		return
	}

	name := strings.TrimSpace(user.Username)
	if name == "" {
		name = "Invocador"
	}

	resp := DebateCommentResponse{
		ID:              comment.ID,
		PostID:          comment.PostID,
		UserID:          comment.UserID,
		AuthorName:      name,
		AuthorHandle:    buildDebateHandle(user),
		AuthorAvatar:    user.ProfilePic,
		AuthorIsPro:     isUserProForDebate(user),
		ParentCommentID: comment.ParentCommentID,
		ReplyToUsername: comment.ReplyToUsername,
		Content:         comment.Content,
		LikesCount:      0,
		RepliesCount:    0,
		HasLiked:        false,
		IsOwner:         true,
		CreatedAt:       comment.CreatedAt,
	}

	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"comment":        resp,
		"comments_count": updatedPostComments,
	})
}

// ToggleLikeDebateComment alterna "Me encanta" en un comentario o respuesta.
func ToggleLikeDebateComment(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	commentID, err := uuid.Parse(chi.URLParam(r, "comment_id"))
	if err != nil {
		http.Error(w, `{"error":"ID de comentario inválido"}`, http.StatusBadRequest)
		return
	}

	var liked bool
	var likesCount int

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		var existing models.DebateCommentLike
		findErr := tx.Where("comment_id = ? AND user_id = ?", commentID, user.ID).First(&existing).Error
		if findErr == nil {
			if errDel := tx.Delete(&existing).Error; errDel != nil {
				return errDel
			}
			if errUpd := tx.Model(&models.DebateComment{}).Where("id = ?", commentID).
				Update("likes_count", gorm.Expr("GREATEST(0, likes_count - 1)")).Error; errUpd != nil {
				return errUpd
			}
			liked = false
		} else {
			newLike := models.DebateCommentLike{CommentID: commentID, UserID: user.ID}
			if errIns := tx.Create(&newLike).Error; errIns != nil {
				return errIns
			}
			if errUpd := tx.Model(&models.DebateComment{}).Where("id = ?", commentID).
				Update("likes_count", gorm.Expr("likes_count + 1")).Error; errUpd != nil {
				return errUpd
			}
			liked = true
		}

		var updated models.DebateComment
		if errGet := tx.Select("likes_count").First(&updated, "id = ?", commentID).Error; errGet != nil {
			return errGet
		}
		likesCount = updated.LikesCount
		return nil
	})
	if err != nil {
		http.Error(w, `{"error":"Error al procesar Me encanta"}`, http.StatusInternalServerError)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"liked":       liked,
		"likes_count": likesCount,
	})
}

// DeleteDebateComment permite al autor eliminar su comentario.
func DeleteDebateComment(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	commentID, err := uuid.Parse(chi.URLParam(r, "comment_id"))
	if err != nil {
		http.Error(w, `{"error":"ID de comentario inválido"}`, http.StatusBadRequest)
		return
	}

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		var c models.DebateComment
		if errFind := tx.First(&c, "id = ?", commentID).Error; errFind != nil {
			return errFind
		}
		if c.UserID != user.ID && user.Role != "admin" {
			return gorm.ErrInvalidTransaction
		}
		if errDel := tx.Delete(&c).Error; errDel != nil {
			return errDel
		}
		if c.ParentCommentID != nil {
			_ = tx.Model(&models.DebateComment{}).Where("id = ?", *c.ParentCommentID).
				Update("replies_count", gorm.Expr("GREATEST(0, replies_count - 1)")).Error
		}
		return tx.Model(&models.DebatePost{}).Where("id = ?", c.PostID).
			Update("comments_count", gorm.Expr("GREATEST(0, comments_count - 1)")).Error
	})
	if err != nil {
		if err == gorm.ErrInvalidTransaction {
			http.Error(w, `{"error":"No tienes permiso para eliminar este comentario"}`, http.StatusForbidden)
			return
		}
		http.Error(w, `{"error":"Error al eliminar comentario"}`, http.StatusInternalServerError)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{"deleted": true})
}
