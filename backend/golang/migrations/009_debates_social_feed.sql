-- 009_debates_social_feed.sql
-- Feed social de argumentos, debates y polémicas estilo X/Facebook para Drafting

CREATE TABLE IF NOT EXISTS debate_posts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    author_id uuid NOT NULL,
    content text NOT NULL,
    category varchar(32) NOT NULL DEFAULT 'polemica',
    champion_name varchar(64) NOT NULL DEFAULT '',
    quoted_post_id uuid NULL REFERENCES debate_posts(id) ON DELETE SET NULL,
    likes_count integer NOT NULL DEFAULT 0,
    comments_count integer NOT NULL DEFAULT 0,
    shares_count integer NOT NULL DEFAULT 0,
    bot_seed_key varchar(64) NOT NULL DEFAULT '',
    active boolean NOT NULL DEFAULT true,
    created_at timestamp with time zone NOT NULL DEFAULT NOW(),
    updated_at timestamp with time zone NOT NULL DEFAULT NOW(),
    deleted_at timestamp with time zone NULL
);

CREATE INDEX IF NOT EXISTS idx_debate_posts_created_at ON debate_posts(created_at DESC) WHERE active = true AND deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_debate_posts_category ON debate_posts(category);
CREATE INDEX IF NOT EXISTS idx_debate_posts_author_id ON debate_posts(author_id);
CREATE INDEX IF NOT EXISTS idx_debate_posts_quoted_post_id ON debate_posts(quoted_post_id);
CREATE INDEX IF NOT EXISTS idx_debate_posts_bot_seed_key ON debate_posts(bot_seed_key) WHERE bot_seed_key <> '';

CREATE TABLE IF NOT EXISTS debate_post_likes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    post_id uuid NOT NULL REFERENCES debate_posts(id) ON DELETE CASCADE,
    user_id uuid NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT NOW(),
    CONSTRAINT idx_debate_post_like_unique UNIQUE (post_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_debate_post_likes_user_id ON debate_post_likes(user_id);

CREATE TABLE IF NOT EXISTS debate_comments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    post_id uuid NOT NULL REFERENCES debate_posts(id) ON DELETE CASCADE,
    user_id uuid NOT NULL,
    parent_comment_id uuid NULL REFERENCES debate_comments(id) ON DELETE CASCADE,
    reply_to_username varchar(120) NOT NULL DEFAULT '',
    content text NOT NULL,
    likes_count integer NOT NULL DEFAULT 0,
    replies_count integer NOT NULL DEFAULT 0,
    created_at timestamp with time zone NOT NULL DEFAULT NOW(),
    deleted_at timestamp with time zone NULL
);

CREATE INDEX IF NOT EXISTS idx_debate_comments_post_id ON debate_comments(post_id, created_at ASC) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_debate_comments_parent_id ON debate_comments(parent_comment_id);

CREATE TABLE IF NOT EXISTS debate_comment_likes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    comment_id uuid NOT NULL REFERENCES debate_comments(id) ON DELETE CASCADE,
    user_id uuid NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT NOW(),
    CONSTRAINT idx_debate_comment_like_unique UNIQUE (comment_id, user_id)
);

-- RLS habilitado por defecto para compatibilidad con Supabase Security Advisor
ALTER TABLE debate_posts ENABLE ROW LEVEL SECURITY;
ALTER TABLE debate_post_likes ENABLE ROW LEVEL SECURITY;
ALTER TABLE debate_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE debate_comment_likes ENABLE ROW LEVEL SECURITY;
