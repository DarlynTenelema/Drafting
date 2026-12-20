 -- ============================================================================
-- Fase 1: Auditoría de RLS + Tamaño de Base de Datos (Supabase Free 500 MB)
-- Ejecutar en Supabase -> SQL Editor para verificar seguridad y espacio.
-- ============================================================================

-- 1. Verificar estado de Row Level Security (RLS) en TODAS las tablas públicas.
--    Todas deben aparecer con rowsecurity = true.
SELECT
    tablename,
    rowsecurity AS rls_enabled
FROM pg_tables
WHERE schemaname = 'public'
ORDER BY rowsecurity ASC, tablename ASC;

-- 2. Verificar que anon y authenticated NO tengan permisos sobre tablas públicas.
SELECT
    table_name,
    grantee,
    privilege_type
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND grantee IN ('anon', 'authenticated')
ORDER BY table_name, grantee;

-- 3. Tamaño total de la base de datos vs límite de 500 MB (Supabase Free)
SELECT
    pg_size_pretty(pg_database_size(current_database())) AS total_db_size,
    ROUND(pg_database_size(current_database())::numeric / (500 * 1024 * 1024) * 100, 2) AS pct_of_500mb_free_limit;

-- 4. Top 15 tablas que más espacio ocupan actualmente
SELECT
    relname AS table_name,
    n_live_tup AS approx_rows,
    pg_size_pretty(pg_total_relation_size(relid)) AS total_size
FROM pg_stat_user_tables
ORDER BY pg_total_relation_size(relid) DESC
LIMIT 15;
