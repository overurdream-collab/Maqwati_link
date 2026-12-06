-- Public storefront data is published by the merchant. Discovery exposes only
-- storefront fields; financial and booking consent remain relationship-scoped.
CREATE TABLE IF NOT EXISTS merchant_storefronts (
  merchant_id text PRIMARY KEY REFERENCES merchant_profiles(merchant_id) ON DELETE CASCADE,
  store_name text NOT NULL DEFAULT '' CHECK (length(store_name) <= 160),
  governorate text NOT NULL DEFAULT '' CHECK (length(governorate) <= 80),
  market text NOT NULL DEFAULT '' CHECK (length(market) <= 120),
  location_url text NOT NULL DEFAULT '' CHECK (length(location_url) <= 500),
  is_open boolean NOT NULL DEFAULT false,
  banner_mime text CHECK (banner_mime IS NULL OR banner_mime IN ('image/jpeg','image/png','image/webp')),
  banner_base64 text CHECK (banner_base64 IS NULL OR length(banner_base64) <= 4000000),
  ads jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(ads) = 'array'),
  media jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(media) = 'array'),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((banner_mime IS NULL) = (banner_base64 IS NULL))
);

CREATE INDEX IF NOT EXISTS merchant_storefronts_updated_idx
  ON merchant_storefronts(updated_at DESC);
