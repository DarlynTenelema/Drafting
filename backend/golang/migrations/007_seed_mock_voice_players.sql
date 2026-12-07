-- ============================================================================
-- Script 007 (SOLO PRUEBAS / STAGING):
-- Inserta los 4 jugadores Mock exactos de la captura de prueba en public.users
-- para probar el match real de Chat de Voz desde el botón flotante.
-- Seguro e idempotente (usa UUIDs fijos y ON CONFLICT DO NOTHING).
-- ============================================================================

INSERT INTO public.users (
    id,
    email,
    username,
    role,
    banned,
    wr_nickname,
    wr_tag,
    wr_nickname_norm,
    voice_opt_in,
    voice_points,
    voice_card_color,
    voice_strikes,
    created_at,
    updated_at
)
VALUES
    (
        '11111111-1111-4111-8111-111111111101',
        'mock.xxtheyearxx@drafting.test',
        'XxtheyearxX',
        'consumer',
        false,
        'XxtheyearxX',
        'LAN',
        'xxtheyearxx',
        true,
        92,
        'green',
        0,
        NOW(),
        NOW()
    ),
    (
        '11111111-1111-4111-8111-111111111102',
        'mock.madnesstartaros@drafting.test',
        'MadnessTartaros',
        'consumer',
        false,
        'MadnessTartaros',
        'LAN',
        'madnesstartaros',
        true,
        80,
        'blue',
        0,
        NOW(),
        NOW()
    ),
    (
        '11111111-1111-4111-8111-111111111103',
        'mock.adrianotwog@drafting.test',
        'Adrianotwog',
        'consumer',
        false,
        'Adrianotwog',
        'LAN',
        'adrianotwog',
        true,
        54,
        'yellow',
        1,
        NOW(),
        NOW()
    ),
    (
        '11111111-1111-4111-8111-111111111104',
        'mock.paladyn@drafting.test',
        'Paladyn',
        'consumer',
        false,
        'Paladyn',
        'LAN',
        'paladyn',
        true,
        15,
        'red',
        3,
        NOW(),
        NOW()
    )
ON CONFLICT (id) DO UPDATE SET
    wr_nickname      = EXCLUDED.wr_nickname,
    wr_tag           = EXCLUDED.wr_tag,
    wr_nickname_norm = EXCLUDED.wr_nickname_norm,
    voice_opt_in     = true,
    voice_points     = EXCLUDED.voice_points,
    voice_card_color = EXCLUDED.voice_card_color,
    updated_at       = NOW();

-- Verificar que quedaron listos:
SELECT id, wr_nickname, wr_tag, voice_points, voice_card_color, voice_opt_in
FROM public.users
WHERE email LIKE 'mock.%@drafting.test'
ORDER BY voice_points DESC;

-- ============================================================================
-- LIMPIEZA (ejecutar cuando termines las pruebas en staging):
-- DELETE FROM public.users WHERE email LIKE 'mock.%@drafting.test';
-- ============================================================================
