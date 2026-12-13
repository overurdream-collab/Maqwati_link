BEGIN;
ALTER TABLE merchant_storefronts ADD COLUMN IF NOT EXISTS media_review_version uuid NOT NULL DEFAULT gen_random_uuid();
ALTER TABLE admin_media_moderation ADD COLUMN IF NOT EXISTS reviewed_version uuid;
CREATE TABLE IF NOT EXISTS merchant_content_verification (
 merchant_id text PRIMARY KEY REFERENCES merchant_profiles(merchant_id),
 verified boolean NOT NULL,
 reason text NOT NULL,
 decided_at timestamptz NOT NULL DEFAULT now()
);

-- The displayed inventory is reviewed as one version; changing any media,
-- caption, banner or offer invalidates approvals for that old inventory.
CREATE OR REPLACE FUNCTION bump_storefront_media_review_version() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF ROW(NEW.banner_mime,NEW.banner_base64,NEW.ads,NEW.media)
    IS DISTINCT FROM ROW(OLD.banner_mime,OLD.banner_base64,OLD.ads,OLD.media)
 THEN
   NEW.media_review_version := gen_random_uuid();
 ELSE
   NEW.media_review_version := OLD.media_review_version;
 END IF;
 RETURN NEW;
END
$$;
DROP TRIGGER IF EXISTS merchant_storefront_media_review_version ON merchant_storefronts;
CREATE TRIGGER merchant_storefront_media_review_version BEFORE UPDATE ON merchant_storefronts
FOR EACH ROW EXECUTE FUNCTION bump_storefront_media_review_version();
COMMIT;
