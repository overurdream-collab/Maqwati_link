-- Platform-owned homepage ads. Never shares ownership with merchant media.
CREATE TABLE IF NOT EXISTS platform_home_banners (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  version integer NOT NULL CHECK (version >= 0),
  use_builtins boolean NOT NULL,
  items jsonb NOT NULL CHECK (jsonb_typeof(items) = 'array'),
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO platform_home_banners (version,use_builtins,items)
VALUES (0,true,'[]'::jsonb) ON CONFLICT DO NOTHING;
