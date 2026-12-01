-- ============================================================================
-- PASO 3: Resolver el último Warning del Security Advisor (storage.chat_coach)
-- ============================================================================
-- Warning actual:
--   PublicBucketAllowsListing -> storage.chat_coach
--   (El bucket tiene una política SELECT amplia en storage.objects que permite
--   a cualquiera listar todos los archivos del bucket.)
--
-- Nota: `chat_coach` tiene 0 referencias en tu backend, Flutter y web.
-- Este script elimina las políticas públicas de listado sobre `chat_coach`
-- para bajar Security Advisor a 0 Errors y 0 Warnings.
-- Si además deseas borrar el bucket vacío, hazlo desde:
--   Supabase Dashboard -> Storage -> chat_coach -> Empty & Delete bucket.
-- ============================================================================

DO $$
DECLARE
    pol RECORD;
BEGIN
    FOR pol IN
        SELECT policyname
        FROM pg_policies
        WHERE schemaname = 'storage'
          AND tablename = 'objects'
          AND (
              coalesce(qual, '') ILIKE '%chat_coach%'
              OR coalesce(with_check, '') ILIKE '%chat_coach%'
          )
    LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON storage.objects;', pol.policyname);
    END LOOP;
END $$;
