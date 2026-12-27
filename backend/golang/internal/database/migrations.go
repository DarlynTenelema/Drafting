package database

import "gorm.io/gorm"

// runLegacySchemaMigrations aplica columnas, tablas e índices idempotentes antes de AutoMigrate.
func runLegacySchemaMigrations(db *gorm.DB) {
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS available_queries integer DEFAULT 8`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS daily_queries integer DEFAULT 3`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS bonus_queries integer DEFAULT 5`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS ad_queries integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS last_daily_reward_date varchar(10) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS referral_code varchar(16) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS referred_by_id uuid`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS referral_count integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS referral_rewards_claimed integer DEFAULT 0`)

	// Asignar códigos únicos a usuarios existentes para que no tengan '' repetido
	db.Exec(`UPDATE users SET referral_code = 'WR' || UPPER(SUBSTRING(REPLACE(id::text, '-', ''), 1, 6)) WHERE referral_code IS NULL OR referral_code = ''`)

	// Backfill solo para usuarios legacy que nunca tuvieron desglose inicializado
	db.Exec(`UPDATE users SET daily_queries = 3, bonus_queries = LEAST(10, GREATEST(0, available_queries - 3)), ad_queries = GREATEST(0, available_queries - 13), last_daily_reward_date = TO_CHAR(NOW() AT TIME ZONE 'UTC', 'YYYY-MM-DD') WHERE (last_daily_reward_date IS NULL OR last_daily_reward_date = '') AND (daily_queries IS NULL OR daily_queries = 0)`)

	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS purchased_queries integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS subscription_queries integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS gift_queries integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS subscription_plan varchar(50) DEFAULT 'none'`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS subscription_ends_at timestamp with time zone`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS pass_status varchar(24) DEFAULT 'none'`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS pass_plan varchar(40) DEFAULT 'none'`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS pass_expires_at timestamp with time zone`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS has_used_free_trial boolean DEFAULT false`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS trivia_last_recharge_at timestamp with time zone`)
	db.Exec(`CREATE TABLE IF NOT EXISTS trial_devices (
		device_id varchar(255) PRIMARY KEY,
		user_id uuid NOT NULL,
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_trial_devices_user_id ON trial_devices(user_id)`)

	// Tope de prueba gratuita para cuentas existentes: finaliza a las 12:00 AM del 1 de enero de 2027 (-05:00 = 05:00 UTC)
	db.Exec(`UPDATE users
		SET pass_expires_at = '2027-01-01 05:00:00+00'
		WHERE pass_status = 'trial'
		  AND pass_plan = 'trial'
		  AND created_at < '2026-12-24 15:00:00+00'
		  AND (pass_expires_at IS NULL OR pass_expires_at > '2027-01-01 05:00:00+00')`)

	// Boost de Reels ($0.99) + Botón directo a redes sociales (TikTok/Twitch/Kick/YouTube)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS boosted_until timestamp with time zone`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS cta_platform varchar(24) DEFAULT ''`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS cta_url varchar(255) DEFAULT ''`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reels_boosted_until ON reels(boosted_until)`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS has_purchased_starter boolean DEFAULT false`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS daily_transferred_today integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS last_transfer_date varchar(10) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS daily_received_today integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS last_received_date varchar(10) DEFAULT ''`)

	// Sincronizar available_queries con la suma real de bolsas para reparar cuentas de versiones anteriores
	db.Exec(`UPDATE users SET available_queries = GREATEST(0, COALESCE(daily_queries, 0) + COALESCE(bonus_queries, 0) + COALESCE(ad_queries, 0) + COALESCE(purchased_queries, 0) + COALESCE(subscription_queries, 0)) WHERE available_queries != GREATEST(0, COALESCE(daily_queries, 0) + COALESCE(bonus_queries, 0) + COALESCE(ad_queries, 0) + COALESCE(purchased_queries, 0) + COALESCE(subscription_queries, 0))`)

	// Billeteras independientes por modelo (Classic, Flake 1.0, Aureon 1.0)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS classic_daily integer DEFAULT 3`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS classic_ad integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS classic_purchased integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS classic_last_recharge_at timestamp with time zone`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS flake_ad integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS flake_purchased integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS flake_ads_today integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS flake_last_ad_date varchar(10) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS aureon_ad integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS aureon_purchased integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS aureon_ads_today integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS aureon_last_ad_date varchar(10) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS models_v2_migrated boolean DEFAULT false`)

	// Migración quirúrgica única para cuentas existentes:
	// - Resetea consultas gratuitas acumuladas (daily_queries y bonus_queries -> 0) y programa recarga de 3 Classic en 24h.
	// - Preserva 100% intactas las consultas compradas (purchased_queries + subscription_queries -> classic_purchased)
	//   y las consultas obtenidas por AdMob/referidos (ad_queries -> classic_ad).
	db.Exec(`UPDATE users
		SET
			classic_purchased = GREATEST(0, COALESCE(purchased_queries, 0) + COALESCE(subscription_queries, 0)),
			classic_ad = GREATEST(0, COALESCE(ad_queries, 0)),
			classic_daily = 0,
			classic_last_recharge_at = NOW(),
			daily_queries = 0,
			bonus_queries = 0,
			flake_ad = 0,
			flake_purchased = 0,
			flake_ads_today = 0,
			flake_last_ad_date = '',
			aureon_ad = 0,
			aureon_purchased = 0,
			aureon_ads_today = 0,
			aureon_last_ad_date = '',
			available_queries = GREATEST(0, COALESCE(purchased_queries, 0) + COALESCE(subscription_queries, 0) + COALESCE(ad_queries, 0)),
			models_v2_migrated = true
		WHERE COALESCE(models_v2_migrated, false) = false`)

	// Tablas de Tienda, Transacciones y Transferencias (Garantizadas en Producción)
	db.Exec(`CREATE TABLE IF NOT EXISTS transactions (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		user_id uuid,
		type varchar(50) NOT NULL DEFAULT 'pack',
		item_key varchar(50) NOT NULL DEFAULT '',
		amount_usd decimal(10,2) NOT NULL DEFAULT 0.00,
		queries_added integer NOT NULL DEFAULT 0,
		provider varchar(50) DEFAULT 'google_play',
		provider_transaction_id varchar(255),
		status varchar(50) DEFAULT 'completed',
		created_at timestamp with time zone,
		deleted_at timestamp with time zone
	)`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS user_id uuid`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS type varchar(50) DEFAULT 'pack'`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS item_key varchar(50) DEFAULT ''`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS amount_usd decimal(10,2) DEFAULT 0.00`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS queries_added integer DEFAULT 0`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS provider varchar(50) DEFAULT 'google_play'`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS provider_transaction_id varchar(255)`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS purchase_token text DEFAULT ''`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS status varchar(50) DEFAULT 'completed'`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS created_at timestamp with time zone`)
	db.Exec(`ALTER TABLE transactions ADD COLUMN IF NOT EXISTS deleted_at timestamp with time zone`)

	db.Exec(`CREATE INDEX IF NOT EXISTS idx_transactions_user_id ON transactions(user_id)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_transactions_user_created ON transactions(user_id, created_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_transactions_purchase_token ON transactions(purchase_token)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_users_device_banned ON users(device_id) WHERE banned = true AND device_id <> ''`)

	db.Exec(`CREATE TABLE IF NOT EXISTS query_transfers (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		from_user_id uuid,
		from_referral_code varchar(16),
		to_user_id uuid,
		to_referral_code varchar(16),
		amount integer NOT NULL DEFAULT 0,
		created_at timestamp with time zone,
		deleted_at timestamp with time zone
	)`)
	db.Exec(`ALTER TABLE query_transfers ADD COLUMN IF NOT EXISTS sender_id uuid`)
	db.Exec(`ALTER TABLE query_transfers ALTER COLUMN sender_id DROP NOT NULL`)
	db.Exec(`ALTER TABLE query_transfers ADD COLUMN IF NOT EXISTS from_user_id uuid`)
	db.Exec(`ALTER TABLE query_transfers ADD COLUMN IF NOT EXISTS from_referral_code varchar(16)`)
	db.Exec(`ALTER TABLE query_transfers ADD COLUMN IF NOT EXISTS receiver_id uuid`)
	db.Exec(`ALTER TABLE query_transfers ALTER COLUMN receiver_id DROP NOT NULL`)
	db.Exec(`ALTER TABLE query_transfers ADD COLUMN IF NOT EXISTS to_user_id uuid`)
	db.Exec(`ALTER TABLE query_transfers ADD COLUMN IF NOT EXISTS to_referral_code varchar(16)`)
	db.Exec(`ALTER TABLE query_transfers ADD COLUMN IF NOT EXISTS amount integer DEFAULT 0`)
	db.Exec(`ALTER TABLE query_transfers ADD COLUMN IF NOT EXISTS created_at timestamp with time zone`)
	db.Exec(`ALTER TABLE query_transfers ADD COLUMN IF NOT EXISTS deleted_at timestamp with time zone`)

	db.Exec(`CREATE INDEX IF NOT EXISTS idx_query_transfers_sender ON query_transfers(from_user_id)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_query_transfers_receiver ON query_transfers(to_user_id)`)

	// Columna para vincular usuarios con códigos de streamers afiliados
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS referred_by_streamer_code varchar(32) DEFAULT ''`)

	// Sistema de Trivia: Vidas y Tablas
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS trivia_lives integer DEFAULT 5`)
	db.Exec(`UPDATE users SET trivia_lives = 5 WHERE trivia_lives IS NULL OR trivia_lives < 0`)

	db.Exec(`CREATE TABLE IF NOT EXISTS trivia_questions (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		category varchar(32) NOT NULL,
		game varchar(32) DEFAULT 'wild_rift',
		question_text text NOT NULL,
		target_name varchar(128) NOT NULL,
		clues text DEFAULT '',
		options text DEFAULT '[]',
		correct_answer text NOT NULL,
		tolerance integer DEFAULT 0,
		month_tag varchar(32) DEFAULT 'general',
		active boolean DEFAULT true,
		created_at timestamp with time zone,
		updated_at timestamp with time zone,
		deleted_at timestamp with time zone
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_trivia_questions_cat_act ON trivia_questions(category, active)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS trivia_user_progresses (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		user_id uuid NOT NULL,
		question_id uuid NOT NULL,
		category varchar(32) NOT NULL,
		is_correct boolean DEFAULT false,
		attempts_count integer DEFAULT 1,
		last_attempt_at timestamp with time zone,
		created_at timestamp with time zone,
		updated_at timestamp with time zone
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_trivia_user_progresses_user ON trivia_user_progresses(user_id, category)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS idx_trivia_user_progresses_question ON trivia_user_progresses(user_id, question_id)`)

	// Sistema de Reels Tácticos: Tablas, Contadores y Rendimiento
	db.Exec(`CREATE TABLE IF NOT EXISTS reels (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		creator_id uuid NOT NULL,
		title varchar(180) NOT NULL,
		description text DEFAULT '',
		video_url text NOT NULL,
		thumbnail_url text DEFAULT '',
		duration_seconds integer DEFAULT 30,
		game_mode varchar(32) DEFAULT 'wild_rift',
		category varchar(32) DEFAULT 'jugadas',
		language varchar(10) DEFAULT 'universal',
		champion_name varchar(64) DEFAULT '',
		likes_count integer DEFAULT 0,
		comments_count integer DEFAULT 0,
		saves_count integer DEFAULT 0,
		views_count integer DEFAULT 0,
		trend_score numeric DEFAULT 0.0,
		active boolean DEFAULT true,
		created_at timestamp with time zone DEFAULT NOW(),
		updated_at timestamp with time zone DEFAULT NOW(),
		deleted_at timestamp with time zone
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reels_feed ON reels(active, language, trend_score DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reels_creator ON reels(creator_id, created_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reels_cat_mode ON reels(category, game_mode)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS reel_likes (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		reel_id uuid NOT NULL,
		user_id uuid NOT NULL,
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_reel_user_like ON reel_likes(reel_id, user_id)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS reel_saves (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		reel_id uuid NOT NULL,
		user_id uuid NOT NULL,
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_reel_user_save ON reel_saves(reel_id, user_id)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS reel_comments (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		reel_id uuid NOT NULL,
		user_id uuid NOT NULL,
		content varchar(400) NOT NULL,
		created_at timestamp with time zone DEFAULT NOW(),
		updated_at timestamp with time zone DEFAULT NOW(),
		deleted_at timestamp with time zone
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_comments_reel ON reel_comments(reel_id, created_at ASC)`)
	db.Exec(`ALTER TABLE reel_comments ADD COLUMN IF NOT EXISTS parent_id uuid`)
	db.Exec(`ALTER TABLE reel_comments ADD COLUMN IF NOT EXISTS reply_to_username varchar(64) DEFAULT ''`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_comments_parent ON reel_comments(parent_id) WHERE parent_id IS NOT NULL`)

	db.Exec(`CREATE TABLE IF NOT EXISTS reel_comment_reports (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		comment_id uuid NOT NULL,
		reel_id uuid NOT NULL,
		user_id uuid NOT NULL,
		reason varchar(64) NOT NULL DEFAULT 'harassment_hate',
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_reel_comment_user_report ON reel_comment_reports(comment_id, user_id)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS reel_views (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		reel_id uuid NOT NULL,
		user_id uuid,
		ip_hash varchar(64) DEFAULT '',
		watched_seconds integer DEFAULT 0,
		watched_percent integer DEFAULT 0,
		verified boolean DEFAULT false,
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_views_reel ON reel_views(reel_id, created_at DESC)`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS video_key text DEFAULT ''`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS file_size_bytes bigint DEFAULT 0`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS width integer DEFAULT 0`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS height integer DEFAULT 0`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS orientation varchar(16) DEFAULT 'portrait'`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS verified_views_count integer DEFAULT 0`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS reports_count integer DEFAULT 0`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS silenced_by_reports boolean DEFAULT false`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS moderation_status varchar(32) DEFAULT 'approved'`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS moderation_reason varchar(160) DEFAULT ''`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS moderation_score numeric(5,4) DEFAULT 0.0`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS moderation_checked_at timestamp with time zone`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS content_hash varchar(128) DEFAULT ''`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS weighted_reports_score numeric(8,2) DEFAULT 0.0`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reels_moderation_status ON reels(moderation_status, updated_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reels_content_hash ON reels(content_hash) WHERE content_hash <> ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS moderation_strikes integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS report_trust_score numeric(4,2) DEFAULT 1.0`)
	db.Exec(`ALTER TABLE reel_views ADD COLUMN IF NOT EXISTS watched_percent integer DEFAULT 0`)
	db.Exec(`ALTER TABLE reel_views ADD COLUMN IF NOT EXISTS verified boolean DEFAULT false`)
	db.Exec(`ALTER TABLE reel_views ADD COLUMN IF NOT EXISTS device_id varchar(255) DEFAULT ''`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_views_reel_ip ON reel_views(reel_id, ip_hash) WHERE ip_hash <> ''`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_views_reel_device ON reel_views(reel_id, device_id) WHERE device_id <> ''`)
	// Deduplicar vistas previas del mismo usuario antes de crear el índice único parcial
	db.Exec(`DELETE FROM reel_views a USING reel_views b WHERE a.user_id IS NOT NULL AND a.reel_id = b.reel_id AND a.user_id = b.user_id AND a.ctid < b.ctid`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_reel_views_reel_user ON reel_views(reel_id, user_id) WHERE user_id IS NOT NULL`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_views_user_reel ON reel_views(user_id, reel_id) WHERE user_id IS NOT NULL`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reels_active_created ON reels(active, created_at DESC) WHERE deleted_at IS NULL`)

	// Perfil social de creadores (Bio + Twitch/TikTok/YouTube/Instagram/Kick) y vistas verificadas históricas
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS bio varchar(220) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS twitch_url varchar(255) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS tiktok_url varchar(255) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS facebook_url varchar(255) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS youtube_url varchar(255) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS instagram_url varchar(255) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS kick_url varchar(255) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS lifetime_verified_views bigint DEFAULT 0`)
	// Backfill seguro: garantiza que creadores con vistas verificadas previas las conserven aunque borren un reel
	db.Exec(`UPDATE users u
		SET lifetime_verified_views = sub.total_v
		FROM (
			SELECT creator_id, COALESCE(SUM(verified_views_count), 0) AS total_v
			FROM reels
			GROUP BY creator_id
		) sub
		WHERE u.id = sub.creator_id
		  AND COALESCE(u.lifetime_verified_views, 0) < sub.total_v`)

	// Sistema de seguidores reales
	db.Exec(`CREATE TABLE IF NOT EXISTS user_follows (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		follower_id uuid NOT NULL,
		following_id uuid NOT NULL,
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_user_follow_pair ON user_follows(follower_id, following_id)`)

	// Sistema de retiros de creadores (mínimo $100 USD)
	db.Exec(`CREATE TABLE IF NOT EXISTS creator_payout_requests (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		user_id uuid NOT NULL,
		amount_usd numeric(12,4) NOT NULL,
		verified_views_snapshot bigint DEFAULT 0,
		payout_method varchar(32) NOT NULL DEFAULT 'paypal',
		payout_destination varchar(255) NOT NULL,
		status varchar(32) NOT NULL DEFAULT 'pending',
		admin_notes varchar(300) DEFAULT '',
		created_at timestamp with time zone DEFAULT NOW(),
		updated_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_creator_payouts_user ON creator_payout_requests(user_id, created_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_creator_payouts_status ON creator_payout_requests(status, created_at DESC)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS reel_reports (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		reel_id uuid NOT NULL,
		user_id uuid NOT NULL,
		reason varchar(64) NOT NULL DEFAULT 'other',
		details varchar(300) DEFAULT '',
		weight numeric(4,2) NOT NULL DEFAULT 1.0,
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`ALTER TABLE reel_reports ADD COLUMN IF NOT EXISTS weight numeric(4,2) NOT NULL DEFAULT 1.0`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_reel_user_report ON reel_reports(reel_id, user_id)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_reports_reel ON reel_reports(reel_id, created_at DESC)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS banned_content_hashes (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		frame_hash varchar(64) NOT NULL,
		reason varchar(64) NOT NULL DEFAULT 'nsfw_gore',
		source_reel_id uuid,
		created_at timestamp with time zone DEFAULT NOW()
	)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS user_blocks (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		blocker_id uuid NOT NULL,
		blocked_id uuid NOT NULL,
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_user_block_pair ON user_blocks(blocker_id, blocked_id)`)

	// Sistema de Chat de Voz Wild Rift + Reputación por Tarjetas
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS wr_nickname varchar(64) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS wr_tag varchar(16) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS wr_nickname_norm varchar(80) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS wr_alias varchar(40) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS wr_alias_norm varchar(48) DEFAULT ''`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS voice_opt_in boolean DEFAULT true`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS voice_points integer DEFAULT 80`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS voice_points_last_recovery_at timestamp with time zone`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS voice_card_color varchar(16) DEFAULT 'blue'`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS voice_strikes integer DEFAULT 0`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS voice_muted_until timestamp with time zone`)
	db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS fcm_token varchar(255) DEFAULT ''`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_users_wr_nickname_exact ON users(wr_nickname) WHERE wr_nickname <> ''`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_users_wr_nickname_norm ON users(wr_nickname_norm) WHERE wr_nickname_norm <> ''`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_users_wr_alias_norm ON users(wr_alias_norm) WHERE wr_alias_norm <> ''`)

	// Garantizar tablas de Chat de Voz (idempotentes, independientes de AutoMigrate)
	db.Exec(`CREATE TABLE IF NOT EXISTS voice_rooms (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		livekit_room_name varchar(96) NOT NULL UNIQUE,
		host_user_id uuid NOT NULL,
		status varchar(24) NOT NULL DEFAULT 'pending',
		max_participants integer NOT NULL DEFAULT 5,
		started_at timestamp with time zone,
		ended_at timestamp with time zone,
		created_at timestamp with time zone DEFAULT NOW(),
		updated_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`ALTER TABLE voice_rooms DROP COLUMN IF EXISTS live_kit_room_name`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_voice_rooms_host ON voice_rooms(host_user_id, created_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_voice_rooms_status ON voice_rooms(status, created_at DESC)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS voice_room_participants (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		room_id uuid NOT NULL REFERENCES voice_rooms(id) ON DELETE CASCADE,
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
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_voice_participant_room_user ON voice_room_participants(room_id, user_id)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_voice_participant_user ON voice_room_participants(user_id, created_at DESC)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS voice_match_reputations (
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
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_voice_rep_user_created ON voice_match_reputations(user_id, created_at DESC)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_voice_rep_user_room ON voice_match_reputations(user_id, room_id)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS voice_peer_ratings (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		room_id uuid NOT NULL,
		from_user_id uuid NOT NULL,
		target_id uuid NOT NULL,
		sentiment varchar(16) NOT NULL,
		reason varchar(32) DEFAULT '',
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_voice_rating_pair ON voice_peer_ratings(room_id, from_user_id, target_id)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_voice_rating_target ON voice_peer_ratings(target_id, created_at DESC)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS voice_moderation_events (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		user_id uuid NOT NULL,
		room_id uuid,
		category varchar(48) NOT NULL,
		severity varchar(16) NOT NULL DEFAULT 'medium',
		confidence numeric(4,3) NOT NULL DEFAULT 0,
		transcript_snippet varchar(240) DEFAULT '',
		source varchar(24) NOT NULL DEFAULT 'local_ai',
		created_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_voice_mod_events_user ON voice_moderation_events(user_id, created_at DESC)`)

	// Notificaciones inteligentes de interacciones en Brief (likes, comentarios, respuestas, guardados, seguidores, hitos)
	db.Exec(`CREATE TABLE IF NOT EXISTS reel_notifications (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		recipient_id uuid NOT NULL,
		actor_id uuid,
		type varchar(24) NOT NULL,
		reel_id uuid,
		comment_id uuid,
		snippet varchar(200) DEFAULT '',
		aggregated_count integer NOT NULL DEFAULT 1,
		is_read boolean NOT NULL DEFAULT false,
		last_pushed_at timestamp with time zone,
		created_at timestamp with time zone DEFAULT NOW(),
		updated_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_notifs_recipient_updated ON reel_notifications(recipient_id, updated_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_notifs_agg_lookup ON reel_notifications(recipient_id, type, reel_id, is_read, updated_at DESC)`)

	// Calificaciones interactivas (1-100%), Respuestas en Video (Duelos) y Ranking Semanal de Brief
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS rating_avg numeric(5,2) NOT NULL DEFAULT 0`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS rating_count integer NOT NULL DEFAULT 0`)
	db.Exec(`ALTER TABLE reels ADD COLUMN IF NOT EXISTS video_replies_count integer NOT NULL DEFAULT 0`)

	db.Exec(`CREATE TABLE IF NOT EXISTS reel_ratings (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		reel_id uuid NOT NULL,
		user_id uuid NOT NULL,
		score integer NOT NULL CHECK (score >= 1 AND score <= 100),
		created_at timestamp with time zone NOT NULL DEFAULT NOW(),
		updated_at timestamp with time zone NOT NULL DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_reel_user_rating ON reel_ratings(reel_id, user_id)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_ratings_reel ON reel_ratings(reel_id)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_ratings_user ON reel_ratings(user_id)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS reel_video_replies (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		parent_reel_id uuid NOT NULL,
		reply_reel_id uuid NOT NULL,
		user_id uuid NOT NULL,
		caption varchar(180) NOT NULL DEFAULT '',
		created_at timestamp with time zone NOT NULL DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS uq_reel_video_reply_pair ON reel_video_replies(parent_reel_id, reply_reel_id)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_video_replies_parent ON reel_video_replies(parent_reel_id, created_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reel_video_replies_user ON reel_video_replies(user_id)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_reels_weekly_ranking ON reels(created_at DESC) WHERE active = true AND deleted_at IS NULL`)

	// Aureon Coach: Perfil de jugador y control de gasto mensual ($1.50/mes)
	db.Exec(`CREATE TABLE IF NOT EXISTS coach_player_profiles (
		id bigserial PRIMARY KEY,
		user_id uuid NOT NULL UNIQUE,
		visible_summary text DEFAULT '',
		local_ai_memory text DEFAULT '',
		slot_timestamps_json text DEFAULT '',
		monthly_spend_usd double precision NOT NULL DEFAULT 0,
		spend_period varchar(7) NOT NULL DEFAULT '',
		created_at timestamp with time zone DEFAULT NOW(),
		updated_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`ALTER TABLE coach_player_profiles ADD COLUMN IF NOT EXISTS visible_summary text DEFAULT ''`)
	db.Exec(`ALTER TABLE coach_player_profiles ADD COLUMN IF NOT EXISTS local_ai_memory text DEFAULT ''`)
	db.Exec(`ALTER TABLE coach_player_profiles ADD COLUMN IF NOT EXISTS slot_timestamps_json text DEFAULT ''`)
	db.Exec(`ALTER TABLE coach_player_profiles ADD COLUMN IF NOT EXISTS monthly_spend_usd double precision NOT NULL DEFAULT 0`)
	db.Exec(`ALTER TABLE coach_player_profiles ADD COLUMN IF NOT EXISTS spend_period varchar(7) NOT NULL DEFAULT ''`)

	// Libro de conocimiento / Laboratorio OTA (wr_vectors.json + íconos nuevos por parche)
	db.Exec(`CREATE TABLE IF NOT EXISTS wr_knowledge_bundles (
		id varchar(32) PRIMARY KEY,
		patch_version varchar(64) NOT NULL DEFAULT '',
		vectors_json text NOT NULL DEFAULT '',
		icon_manifest_json text NOT NULL DEFAULT '{}',
		sha256 varchar(64) NOT NULL DEFAULT '',
		updated_at timestamp with time zone DEFAULT NOW()
	)`)
	db.Exec(`CREATE TABLE IF NOT EXISTS wr_knowledge_icons (
		category varchar(24) NOT NULL,
		slug varchar(96) NOT NULL,
		content_type varchar(32) NOT NULL DEFAULT 'image/webp',
		data bytea NOT NULL,
		updated_at timestamp with time zone DEFAULT NOW(),
		PRIMARY KEY (category, slug)
	)`)

	// Fase 1 — Telemetría ligera (purga automática a 45 días) + Resumen compacto por usuario (1 fila/usuario)
	db.Exec(`CREATE TABLE IF NOT EXISTS telemetry_events (
		id bigserial PRIMARY KEY,
		user_id uuid NOT NULL,
		event_name varchar(48) NOT NULL,
		screen_name varchar(48) NOT NULL DEFAULT '',
		duration_sec integer NOT NULL DEFAULT 0,
		metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
		created_at timestamp with time zone NOT NULL DEFAULT NOW()
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_telemetry_events_created_at ON telemetry_events(created_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_telemetry_events_user_created ON telemetry_events(user_id, created_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_telemetry_events_screen_created ON telemetry_events(screen_name, created_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_telemetry_events_name_created ON telemetry_events(event_name, created_at DESC)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS user_engagement_stats (
		user_id uuid PRIMARY KEY,
		first_seen_at timestamp with time zone NOT NULL DEFAULT NOW(),
		last_seen_at timestamp with time zone NOT NULL DEFAULT NOW(),
		last_active_date varchar(10) NOT NULL DEFAULT '',
		current_streak_days integer NOT NULL DEFAULT 1,
		max_streak_days integer NOT NULL DEFAULT 1,
		active_days_30d integer NOT NULL DEFAULT 1,
		total_sessions integer NOT NULL DEFAULT 1,
		total_events integer NOT NULL DEFAULT 0,
		favorite_screen varchar(48) NOT NULL DEFAULT '',
		screen_counts_json jsonb NOT NULL DEFAULT '{}'::jsonb,
		churn_risk varchar(16) NOT NULL DEFAULT 'active',
		updated_at timestamp with time zone NOT NULL DEFAULT NOW()
	)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_user_engagement_last_seen ON user_engagement_stats(last_seen_at DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_user_engagement_streak ON user_engagement_stats(current_streak_days DESC, max_streak_days DESC)`)
	db.Exec(`CREATE INDEX IF NOT EXISTS idx_user_engagement_churn_risk ON user_engagement_stats(churn_risk, last_seen_at DESC)`)

	// Analizador de Partidas (cuota diaria) y Reto Diario (votos y rachas)
	db.Exec(`CREATE TABLE IF NOT EXISTS match_analysis_usages (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		user_id uuid NOT NULL,
		usage_date varchar(10) NOT NULL,
		used_count integer NOT NULL DEFAULT 0,
		updated_at timestamp with time zone NOT NULL DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS idx_match_usage_user_date ON match_analysis_usages(user_id, usage_date)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS daily_draft_votes (
		id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
		challenge_date varchar(10) NOT NULL,
		user_id uuid NOT NULL,
		selected_option varchar(80) NOT NULL,
		is_correct boolean NOT NULL DEFAULT false,
		created_at timestamp with time zone NOT NULL DEFAULT NOW()
	)`)
	db.Exec(`CREATE UNIQUE INDEX IF NOT EXISTS idx_daily_vote_date_user ON daily_draft_votes(challenge_date, user_id)`)

	db.Exec(`CREATE TABLE IF NOT EXISTS daily_draft_streaks (
		user_id uuid PRIMARY KEY,
		current_streak integer NOT NULL DEFAULT 0,
		best_streak integer NOT NULL DEFAULT 0,
		last_completed_date varchar(10) NOT NULL DEFAULT '',
		updated_at timestamp with time zone NOT NULL DEFAULT NOW()
	)`)
}
