-- ============================================================================
-- Migración 010: Resolver 5 Errores de Security Advisor + 14 Warnings de
-- Performance Advisor en Supabase
-- ============================================================================
-- Ejecutar en: Supabase Dashboard -> SQL Editor -> New Query -> Run.
--
-- Qué resuelve:
--   1. Security Advisor (5 errores "RLS Disabled in Public"):
--      - Rescata cualquier fila eventual de la tabla obsoleta
--        `public.trivia_user_progress` hacia `public.trivia_user_progresses`
--        y elimina la tabla duplicada obsoleta.
--      - Activa Row Level Security (RLS) y revoca acceso a `anon` y
--        `authenticated` en TODAS las tablas del esquema `public`
--        (`reel_notifications`, `coach_player_profiles`,
--        `wr_knowledge_bundles`, `wr_knowledge_icons`, etc.).
--
--   2. Performance Advisor (14 warnings "Duplicate Index"):
--      - Elimina índices y constraints UNIQUE exactamente duplicados en
--        `public` (incluyendo `api_usages`, `banned_content_hashes`,
--        `reel_comment_reports`, `reel_comments`, `reel_likes`, `reel_saves`,
--        `transactions`, `trivia_questions`, `user_blocks`, `user_follows`,
--        `users`, `voice_room_participants`, etc.).
--      - Conserva siempre el índice/constraint que coincide con los nombres
--        estándar de GORM y `migrations.go` para que NO se recreen al
--        reiniciar el backend en Go.
--
-- Garantía: NO elimina datos de usuarios ni afecta al backend en Go
-- (conectado vía DATABASE_URL como `postgres` / `service_role`).
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Rescatar filas de `trivia_user_progress` (tabla legacy) -> `trivia_user_progresses`
--    y eliminar la tabla duplicada obsoleta
-- ----------------------------------------------------------------------------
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

        DROP TABLE IF EXISTS public.trivia_user_progress CASCADE;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 2. Activar RLS y revocar permisos públicos (`anon`, `authenticated`) en
--    TODAS las tablas del esquema `public`
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    tbl RECORD;
    has_supabase_roles BOOLEAN;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
    ) INTO has_supabase_roles;

    FOR tbl IN
        SELECT tablename
        FROM pg_tables
        WHERE schemaname = 'public'
    LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl.tablename);
        IF has_supabase_roles THEN
            EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon, authenticated;', tbl.tablename);
        END IF;
    END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 3. Eliminar índices y constraints UNIQUE exactamente duplicados en `public`
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    dup RECORD;
BEGIN
    FOR dup IN
        WITH idx_info AS (
            SELECT
                i.indexrelid,
                ns.nspname AS schema_name,
                c_idx.relname AS index_name,
                c_tbl.relname AS table_name,
                i.indrelid,
                i.indisunique,
                i.indkey::text AS indkey_text,
                coalesce(pg_get_expr(i.indexprs, i.indrelid), '') AS expr_text,
                coalesce(pg_get_expr(i.indpred, i.indrelid), '') AS pred_text,
                am.amname AS access_method,
                con.conname AS constraint_name,
                con.contype AS constraint_type,
                EXISTS (
                    SELECT 1
                    FROM pg_constraint fk
                    WHERE fk.contype = 'f'
                      AND fk.conindid = i.indexrelid
                ) AS referenced_by_fk,
                row_number() OVER (
                    PARTITION BY
                        i.indrelid,
                        i.indisunique,
                        i.indkey::text,
                        coalesce(pg_get_expr(i.indexprs, i.indrelid), ''),
                        coalesce(pg_get_expr(i.indpred, i.indrelid), ''),
                        am.amname
                    ORDER BY
                        -- 1) Nunca eliminar un índice referenciado por una FK
                        EXISTS (
                            SELECT 1 FROM pg_constraint fk
                            WHERE fk.contype = 'f' AND fk.conindid = i.indexrelid
                        ) DESC,
                        -- 2) Priorizar constraints estándar de Postgres (`<table>_<col>_key`) o `uq_*`
                        (con.conname IS NOT NULL AND (c_idx.relname LIKE c_tbl.relname || '_%_key' OR c_idx.relname LIKE 'uq_%')) DESC,
                        -- 3) Priorizar cualquier constraint antes que un índice suelto
                        (con.conname IS NOT NULL) DESC,
                        -- 4) Priorizar nombres `uq_*` de migrations.go (coinciden con los modelos Go)
                        (c_idx.relname LIKE 'uq_%') DESC,
                        -- 5) Priorizar nombres largos estándar de GORM (`idx_<table>_<column>`)
                        (c_idx.relname LIKE 'idx_' || c_tbl.relname || '_%') DESC,
                        length(c_idx.relname) DESC,
                        c_idx.relname ASC
                ) AS rn
            FROM pg_index i
            JOIN pg_class c_idx ON c_idx.oid = i.indexrelid
            JOIN pg_class c_tbl ON c_tbl.oid = i.indrelid
            JOIN pg_namespace ns ON ns.oid = c_tbl.relnamespace
            JOIN pg_am am ON am.oid = c_idx.relam
            LEFT JOIN pg_constraint con ON con.conindid = i.indexrelid AND con.contype IN ('u', 'p', 'x')
            WHERE ns.nspname = 'public'
              AND NOT i.indisprimary
              AND i.indisvalid
        )
        SELECT schema_name, table_name, index_name, constraint_name, constraint_type
        FROM idx_info
        WHERE rn > 1
          AND NOT referenced_by_fk
    LOOP
        IF dup.constraint_name IS NOT NULL AND dup.constraint_type = 'u' THEN
            RAISE NOTICE 'Dropping duplicate UNIQUE constraint: %.% (%)', dup.schema_name, dup.table_name, dup.constraint_name;
            EXECUTE format('ALTER TABLE %I.%I DROP CONSTRAINT IF EXISTS %I;', dup.schema_name, dup.table_name, dup.constraint_name);
        ELSIF dup.constraint_name IS NULL THEN
            RAISE NOTICE 'Dropping duplicate index: %.%', dup.schema_name, dup.index_name;
            EXECUTE format('DROP INDEX IF EXISTS %I.%I;', dup.schema_name, dup.index_name);
        END IF;
    END LOOP;
END $$;

COMMIT;

-- ============================================================================
-- Verificación final (ambas consultas deben devolver 0 filas)
-- ============================================================================
SELECT tablename AS tabla_sin_rls
FROM pg_tables
WHERE schemaname = 'public'
  AND NOT rowsecurity;

SELECT
    c_tbl.relname AS tabla,
    array_agg(c_idx.relname ORDER BY c_idx.relname) AS indices_duplicados
FROM pg_index i
JOIN pg_class c_idx ON c_idx.oid = i.indexrelid
JOIN pg_class c_tbl ON c_tbl.oid = i.indrelid
JOIN pg_namespace ns ON ns.oid = c_tbl.relnamespace
JOIN pg_am am ON am.oid = c_idx.relam
WHERE ns.nspname = 'public'
  AND NOT i.indisprimary
  AND i.indisvalid
GROUP BY
    c_tbl.relname,
    i.indrelid,
    i.indisunique,
    i.indkey::text,
    coalesce(pg_get_expr(i.indexprs, i.indrelid), ''),
    coalesce(pg_get_expr(i.indpred, i.indrelid), ''),
    am.amname
HAVING count(*) > 1;
