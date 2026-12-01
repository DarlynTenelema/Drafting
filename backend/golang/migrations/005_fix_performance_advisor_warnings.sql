-- ============================================================================
-- PASO 4: Limpiar los 15 Warnings del Performance Advisor en Supabase
-- ============================================================================
-- Resuelve:
--   1. 2x AuthRLSInitializationPlan en `public.users`
--      Elimina las políticas RLS heredadas que llamaban a `auth.uid()` fila por
--      fila (innecesarias porque el backend en Go conecta vía DATABASE_URL y
--      `anon`/`authenticated` ya no tienen acceso a `public.users`).
--      RLS permanece ACTIVADO en `public.users`.
--   2. 13x DuplicateIndex en tablas de `public`
--      Elimina automáticamente índices exactamente idénticos (misma tabla,
--      mismas columnas/expresiones, mismo filtro WHERE y misma unicidad),
--      conservando siempre los índices de constraints (PK/UNIQUE) y priorizando
--      los nombres estándar de GORM (`idx_*`) para que no se recreen al
--      reiniciar el backend.
--
-- Garantía: NO modifica ni elimina ninguna fila de datos.
-- ============================================================================

BEGIN;

-- 1. Eliminar políticas RLS heredadas en public.users (RLS sigue activo y cerrado)
DO $$
DECLARE
    pol RECORD;
BEGIN
    FOR pol IN
        SELECT policyname
        FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = 'users'
    LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.users;', pol.policyname);
    END LOOP;
END $$;

-- 2. Eliminar índices exactamente duplicados en el esquema public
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
                EXISTS (
                    SELECT 1 FROM pg_constraint con WHERE con.conindid = i.indexrelid
                ) AS is_constraint,
                row_number() OVER (
                    PARTITION BY
                        i.indrelid,
                        i.indisunique,
                        i.indkey::text,
                        coalesce(pg_get_expr(i.indexprs, i.indrelid), ''),
                        coalesce(pg_get_expr(i.indpred, i.indrelid), ''),
                        am.amname
                    ORDER BY
                        -- 1) Conservar siempre índices ligados a PK/UNIQUE constraint
                        EXISTS (SELECT 1 FROM pg_constraint con WHERE con.conindid = i.indexrelid) DESC,
                        -- 2) Priorizar nombres largos estándar de GORM (idx_<table>_<column>)
                        (c_idx.relname LIKE 'idx_' || c_tbl.relname || '_%') DESC,
                        length(c_idx.relname) DESC,
                        c_idx.relname ASC
                ) AS rn
            FROM pg_index i
            JOIN pg_class c_idx ON c_idx.oid = i.indexrelid
            JOIN pg_class c_tbl ON c_tbl.oid = i.indrelid
            JOIN pg_namespace ns ON ns.oid = c_tbl.relnamespace
            JOIN pg_am am ON am.oid = c_idx.relam
            WHERE ns.nspname = 'public'
              AND NOT i.indisprimary
              AND i.indisvalid
        )
        SELECT schema_name, index_name
        FROM idx_info
        WHERE rn > 1
          AND NOT is_constraint
    LOOP
        RAISE NOTICE 'Dropping duplicate index: %.%', dup.schema_name, dup.index_name;
        EXECUTE format('DROP INDEX IF EXISTS %I.%I;', dup.schema_name, dup.index_name);
    END LOOP;
END $$;

COMMIT;
