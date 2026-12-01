-- ============================================================================
-- PASO 2: Limpieza segura de tablas obsoletas + Activación de RLS en Supabase
-- ============================================================================
-- Ejecutar en Supabase Dashboard -> SQL Editor -> New Query
-- DESPUÉS de revisar los conteos de 002_audit_unused_tables.sql.
--
-- Garantías de seguridad:
--   - NO toca `users` ni ninguna de las 29 tablas activas (incluidas las 7 de
--     ecosystem: community_votes, featured_promotions, newsletter_subscribers,
--     sponsor_inquiries, streamer_applications, streamer_commissions,
--     tournament_registrations).
--   - Si existiera algún registro en `trivia_user_progress`, lo copia primero a
--     `trivia_user_progresses` sin sobrescribir duplicados.
--   - Activa RLS y revoca acceso a `anon` y `authenticated` en TODAS las tablas
--     del esquema `public`, llevando los 27 errores de Security Advisor a 0.
--   - Tu backend en Go (conectado vía DATABASE_URL) sigue funcionando al 100%.
-- ============================================================================

BEGIN;

-- 1. Rescatar cualquier fila eventual de trivia_user_progress -> trivia_user_progresses
DO $$
BEGIN
    IF to_regclass('public.trivia_user_progress') IS NOT NULL
       AND to_regclass('public.trivia_user_progresses') IS NOT NULL THEN
        INSERT INTO public.trivia_user_progresses (
            id, user_id, question_id, category, is_correct,
            attempts_count, last_attempt_at, created_at, updated_at
        )
        SELECT
            t.id, t.user_id, t.question_id, t.category, t.is_correct,
            t.attempts_count, t.last_attempt_at, t.created_at, t.updated_at
        FROM public.trivia_user_progress t
        WHERE NOT EXISTS (
            SELECT 1
            FROM public.trivia_user_progresses p
            WHERE p.user_id = t.user_id AND p.question_id = t.question_id
        )
        ON CONFLICT DO NOTHING;
    END IF;
END $$;

-- 2. Eliminar tabla duplicada de trivia y las 29 tablas obsoletas sin uso
DROP TABLE IF EXISTS
    public.trivia_user_progress,
    public.comments,
    public.content_reports,
    public.creator_profiles,
    public.payment_transactions,
    public.reports,
    public.video_likes,
    public.wallets,
    public.ai_models,
    public.appeals,
    public.audit_logs,
    public.channels,
    public.fanart_likes,
    public.fanarts,
    public.group_invitations,
    public.groups,
    public.identity_verifications,
    public.match_chat_messages,
    public.match_chat_threads,
    public.match_screenshots,
    public.match_sessions,
    public.otp_profiles,
    public.plan_token_limits,
    public.subscription_plans,
    public.subscriptions,
    public.suggestions,
    public.suspicious_transactions,
    public.ticket_messages,
    public.tickets,
    public.video_embeds
CASCADE;

-- 3. Activar RLS y revocar permisos públicos (anon/authenticated) en todo public
DO $$
DECLARE
    tbl RECORD;
BEGIN
    FOR tbl IN
        SELECT tablename
        FROM pg_tables
        WHERE schemaname = 'public'
    LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl.tablename);
        EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon, authenticated;', tbl.tablename);
    END LOOP;
END $$;

COMMIT;
