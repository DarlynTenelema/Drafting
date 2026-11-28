-- ============================================================================
-- Migración de Seguridad: Activar Row Level Security (RLS) en Supabase
-- ============================================================================
-- Ejecutar una sola vez en: Supabase Dashboard -> SQL Editor -> New Query.
--
-- Efecto:
--   1. Activa RLS en TODAS las tablas del esquema `public` (elimina las
--      etiquetas rojas "UNRESTRICTED").
--   2. Revoca permisos directos de escritura/lectura a los roles públicos
--      de Supabase (`anon` y `authenticated`) sobre las tablas internas.
--   3. Tu backend en Go (conectado vía DATABASE_URL como `postgres` /
--      `service_role`) sigue funcionando al 100% sin ningún cambio.
-- ============================================================================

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
