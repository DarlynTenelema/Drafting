-- ============================================================================
-- 008: Brief Interactive Ratings (1-100%), Video Reply Duels & Weekly Ranking
-- ============================================================================

-- 1. Columnas cacheadas en reels para calificación promedio y contador de duelos/respuestas en video
ALTER TABLE reels ADD COLUMN IF NOT EXISTS rating_avg numeric(5,2) NOT NULL DEFAULT 0;
ALTER TABLE reels ADD COLUMN IF NOT EXISTS rating_count integer NOT NULL DEFAULT 0;
ALTER TABLE reels ADD COLUMN IF NOT EXISTS video_replies_count integer NOT NULL DEFAULT 0;

-- 2. Calificaciones por usuario (1 a 100%) en cada Brief
CREATE TABLE IF NOT EXISTS reel_ratings (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    reel_id uuid NOT NULL,
    user_id uuid NOT NULL,
    score integer NOT NULL CHECK (score >= 1 AND score <= 100),
    created_at timestamp with time zone NOT NULL DEFAULT NOW(),
    updated_at timestamp with time zone NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_reel_user_rating ON reel_ratings(reel_id, user_id);
CREATE INDEX IF NOT EXISTS idx_reel_ratings_reel ON reel_ratings(reel_id);
CREATE INDEX IF NOT EXISTS idx_reel_ratings_user ON reel_ratings(user_id);

-- 3. Respuestas en Video / Duelos ("Superar esta jugada")
CREATE TABLE IF NOT EXISTS reel_video_replies (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    parent_reel_id uuid NOT NULL,
    reply_reel_id uuid NOT NULL,
    user_id uuid NOT NULL,
    caption varchar(180) NOT NULL DEFAULT '',
    created_at timestamp with time zone NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_reel_video_reply_pair ON reel_video_replies(parent_reel_id, reply_reel_id);
CREATE INDEX IF NOT EXISTS idx_reel_video_replies_parent ON reel_video_replies(parent_reel_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_reel_video_replies_user ON reel_video_replies(user_id);

-- 4. Índice para acelerar el Ranking Semanal de Brief (últimos 7 días)
CREATE INDEX IF NOT EXISTS idx_reels_weekly_ranking
    ON reels(created_at DESC)
    WHERE active = true AND deleted_at IS NULL;
