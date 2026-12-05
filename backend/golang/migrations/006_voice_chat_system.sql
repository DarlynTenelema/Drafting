-- ============================================================================
-- Migración 006: Sistema de Chat de Voz para Wild Rift + Reputación de Tarjetas
-- Idempotente y segura para ejecutar en Supabase SQL Editor.
-- ============================================================================

-- 1. Columnas de identidad Wild Rift y reputación de voz en users
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS wr_nickname varchar(64) DEFAULT '';
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS wr_tag varchar(16) DEFAULT '';
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS wr_nickname_norm varchar(80) DEFAULT '';
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS wr_alias varchar(40) DEFAULT '';
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS wr_alias_norm varchar(48) DEFAULT '';
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS voice_opt_in boolean DEFAULT true;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS voice_points integer DEFAULT 80;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS voice_points_last_recovery_at timestamp with time zone;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS voice_card_color varchar(16) DEFAULT 'blue';
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS voice_strikes integer DEFAULT 0;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS voice_muted_until timestamp with time zone;
ALTER TABLE public.users ADD COLUMN IF NOT EXISTS fcm_token varchar(255) DEFAULT '';

CREATE INDEX IF NOT EXISTS idx_users_wr_nickname_exact
    ON public.users (wr_nickname)
    WHERE wr_nickname <> '';

CREATE INDEX IF NOT EXISTS idx_users_wr_nickname_norm
    ON public.users (wr_nickname_norm)
    WHERE wr_nickname_norm <> '';

CREATE UNIQUE INDEX IF NOT EXISTS uq_users_wr_alias_norm
    ON public.users (wr_alias_norm)
    WHERE wr_alias_norm <> '';

-- 2. Salas efímeras de voz (2 a 5 jugadores)
CREATE TABLE IF NOT EXISTS public.voice_rooms (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    livekit_room_name varchar(96) NOT NULL UNIQUE,
    host_user_id uuid NOT NULL,
    status varchar(24) NOT NULL DEFAULT 'pending',
    max_participants integer NOT NULL DEFAULT 5,
    started_at timestamp with time zone,
    ended_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT NOW(),
    updated_at timestamp with time zone DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_voice_rooms_host ON public.voice_rooms (host_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_voice_rooms_status ON public.voice_rooms (status, created_at DESC);

-- 3. Participantes de sala de voz
CREATE TABLE IF NOT EXISTS public.voice_room_participants (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    room_id uuid NOT NULL REFERENCES public.voice_rooms(id) ON DELETE CASCADE,
    user_id uuid NOT NULL,
    status varchar(24) NOT NULL DEFAULT 'invited',
    joined_at timestamp with time zone,
    left_at timestamp with time zone,
    duration_seconds integer NOT NULL DEFAULT 0,
    was_early_hangup boolean NOT NULL DEFAULT false,
    hangup_reason varchar(32) DEFAULT '',
    hangup_target_user_id uuid,
    created_at timestamp with time zone DEFAULT NOW(),
    updated_at timestamp with time zone DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_voice_participant_room_user
    ON public.voice_room_participants (room_id, user_id);
CREATE INDEX IF NOT EXISTS idx_voice_participant_user
    ON public.voice_room_participants (user_id, created_at DESC);

-- 4. Historial de reputación por llamada (ventana deslizante de últimas 10 llamadas)
CREATE TABLE IF NOT EXISTS public.voice_match_reputations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL,
    room_id uuid NOT NULL,
    room_size integer NOT NULL DEFAULT 2,
    duration_seconds integer NOT NULL DEFAULT 0,
    was_early_hangup boolean NOT NULL DEFAULT false,
    peers_hung_up_on_user integer NOT NULL DEFAULT 0,
    negative_ratings integer NOT NULL DEFAULT 0,
    positive_ratings integer NOT NULL DEFAULT 0,
    ai_moderation_strikes integer NOT NULL DEFAULT 0,
    bad_score numeric(5,2) NOT NULL DEFAULT 0,
    is_bad_match boolean NOT NULL DEFAULT false,
    created_at timestamp with time zone DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_voice_rep_user_created
    ON public.voice_match_reputations (user_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_voice_rep_user_room
    ON public.voice_match_reputations (user_id, room_id);

-- 5. Calificaciones entre jugadores de la misma sala
CREATE TABLE IF NOT EXISTS public.voice_peer_ratings (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    room_id uuid NOT NULL,
    from_user_id uuid NOT NULL,
    target_id uuid NOT NULL,
    sentiment varchar(16) NOT NULL,
    reason varchar(32) DEFAULT '',
    created_at timestamp with time zone DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_voice_rating_pair
    ON public.voice_peer_ratings (room_id, from_user_id, target_id);
CREATE INDEX IF NOT EXISTS idx_voice_rating_target
    ON public.voice_peer_ratings (target_id, created_at DESC);

-- 6. Eventos de moderación invisible por IA de voz
CREATE TABLE IF NOT EXISTS public.voice_moderation_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL,
    room_id uuid,
    category varchar(48) NOT NULL,
    severity varchar(16) NOT NULL DEFAULT 'medium',
    confidence numeric(4,3) NOT NULL DEFAULT 0,
    transcript_snippet varchar(240) DEFAULT '',
    source varchar(24) NOT NULL DEFAULT 'local_ai',
    created_at timestamp with time zone DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_voice_mod_events_user
    ON public.voice_moderation_events (user_id, created_at DESC);

-- 7. Habilitar RLS en todas las tablas nuevas (el backend Go usa service_role / postgres directo)
ALTER TABLE public.voice_rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.voice_room_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.voice_match_reputations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.voice_peer_ratings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.voice_moderation_events ENABLE ROW LEVEL SECURITY;
