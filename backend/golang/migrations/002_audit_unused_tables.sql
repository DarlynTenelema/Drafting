-- ============================================================================
-- PASO 1 (SOLO LECTURA): Auditar filas en tablas obsoletas antes de limpiar
-- ============================================================================
-- Ejecutar en Supabase Dashboard -> SQL Editor -> New Query.
-- NO modifica ni borra nada. Te muestra cuántas filas tiene cada tabla candidata
-- a eliminarse para confirmar al 100% que no hay datos que quieras respaldar.
-- ============================================================================

DO $$
DECLARE
    tbl_name TEXT;
    row_cnt  BIGINT;
    candidates TEXT[] := ARRAY[
        -- Duplicada por bug de singular/plural (sus datos reales están en trivia_user_progresses)
        'trivia_user_progress',
        -- Reemplazadas por tablas nuevas
        'comments',
        'content_reports',
        'creator_profiles',
        'payment_transactions',
        'reports',
        'video_likes',
        'wallets',
        -- Módulos antiguos eliminados (0 referencias en backend, Flutter y web)
        'ai_models',
        'appeals',
        'audit_logs',
        'channels',
        'fanart_likes',
        'fanarts',
        'group_invitations',
        'groups',
        'identity_verifications',
        'match_chat_messages',
        'match_chat_threads',
        'match_screenshots',
        'match_sessions',
        'otp_profiles',
        'plan_token_limits',
        'subscription_plans',
        'subscriptions',
        'suggestions',
        'suspicious_transactions',
        'ticket_messages',
        'tickets',
        'video_embeds'
    ];
BEGIN
    CREATE TEMP TABLE IF NOT EXISTS _audit_unused_tables (
        table_name TEXT,
        exists_in_db BOOLEAN,
        row_count BIGINT
    ) ON COMMIT DROP;
    TRUNCATE _audit_unused_tables;

    FOREACH tbl_name IN ARRAY candidates LOOP
        IF to_regclass(format('public.%I', tbl_name)) IS NOT NULL THEN
            EXECUTE format('SELECT count(*) FROM public.%I', tbl_name) INTO row_cnt;
            INSERT INTO _audit_unused_tables VALUES (tbl_name, true, row_cnt);
        ELSE
            INSERT INTO _audit_unused_tables VALUES (tbl_name, false, 0);
        END IF;
    END LOOP;
END $$;

SELECT table_name, exists_in_db, row_count
FROM _audit_unused_tables
ORDER BY row_count DESC, table_name ASC;
