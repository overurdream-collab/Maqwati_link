BEGIN;
-- Finance/engagement database ONLY. No financial table mutations.
CREATE TABLE IF NOT EXISTS engagement_settings(id boolean PRIMARY KEY DEFAULT true CHECK(id),enabled boolean NOT NULL DEFAULT false,attachments_enabled boolean NOT NULL DEFAULT false,survey_notifications_enabled boolean NOT NULL DEFAULT false,feedback_notifications_enabled boolean NOT NULL DEFAULT true,privacy_min_responses integer NOT NULL DEFAULT 5 CHECK(privacy_min_responses BETWEEN 5 AND 1000),version integer NOT NULL DEFAULT 1);
INSERT INTO engagement_settings(id) VALUES(true) ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS engagement_segments(subject text NOT NULL,account_type text NOT NULL CHECK(account_type IN ('merchant','customer')),activity text,region text,PRIMARY KEY(subject,account_type));
CREATE TABLE IF NOT EXISTS engagement_surveys(
 id uuid PRIMARY KEY,series_id uuid NOT NULL,edition integer NOT NULL CHECK(edition>0),
 title text NOT NULL,description text NOT NULL DEFAULT '',audience jsonb NOT NULL,
 anonymous boolean NOT NULL,allow_edit boolean NOT NULL DEFAULT false,
 starts_at timestamptz NOT NULL,ends_at timestamptz NOT NULL CHECK(ends_at>starts_at),
 status text NOT NULL CHECK(status IN ('draft','published','paused','closed')),
 image bytea,image_mime text,locked_at timestamptz,version integer NOT NULL DEFAULT 1,
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),UNIQUE(series_id,edition)
);
CREATE TABLE IF NOT EXISTS survey_questions(id uuid PRIMARY KEY,survey_id uuid NOT NULL REFERENCES engagement_surveys(id),position integer NOT NULL,label text NOT NULL,type text NOT NULL CHECK(type IN ('single','multiple','rating','short_text','long_text','yes_no','scale')),required boolean NOT NULL,min_value integer,max_value integer,max_choices integer,UNIQUE(survey_id,position));
CREATE TABLE IF NOT EXISTS survey_options(id uuid PRIMARY KEY,question_id uuid NOT NULL REFERENCES survey_questions(id) ON DELETE CASCADE,position integer NOT NULL,label text NOT NULL,UNIQUE(question_id,position));
CREATE TABLE IF NOT EXISTS survey_participation(survey_id uuid NOT NULL REFERENCES engagement_surveys(id),subject_hash text NOT NULL,issued_commitment text,named_submitted boolean NOT NULL DEFAULT false,PRIMARY KEY(survey_id,subject_hash));
-- Views and drafts never contain a response ID or the user's plain identity.
CREATE TABLE IF NOT EXISTS survey_views(survey_id uuid NOT NULL REFERENCES engagement_surveys(id),viewer_hash text NOT NULL,PRIMARY KEY(survey_id,viewer_hash));
CREATE TABLE IF NOT EXISTS survey_drafts(survey_id uuid NOT NULL REFERENCES engagement_surveys(id),subject_hash text NOT NULL,answers jsonb NOT NULL,version integer NOT NULL DEFAULT 1,updated_day date NOT NULL DEFAULT (now() AT TIME ZONE 'Asia/Aden')::date,PRIMARY KEY(survey_id,subject_hash));
CREATE TABLE IF NOT EXISTS survey_responses(
 id uuid PRIMARY KEY,survey_id uuid NOT NULL REFERENCES engagement_surveys(id),anonymous boolean NOT NULL,
 subject text,account_type text,respondent_name text,cohort jsonb NOT NULL DEFAULT '{}'::jsonb,
 edit_hash text,answers jsonb NOT NULL,request_digest text NOT NULL,version integer NOT NULL DEFAULT 1,
 submitted_day date NOT NULL DEFAULT (now() AT TIME ZONE 'Asia/Aden')::date,
 CHECK((anonymous AND subject IS NULL AND account_type IS NULL AND respondent_name IS NULL AND cohort='{}'::jsonb AND edit_hash IS NOT NULL) OR (NOT anonymous AND subject IS NOT NULL AND account_type IN ('merchant','customer') AND edit_hash IS NULL)),
 UNIQUE(survey_id,subject,account_type),UNIQUE(survey_id,edit_hash)
);
CREATE TABLE IF NOT EXISTS survey_response_revisions(response_id uuid NOT NULL REFERENCES survey_responses(id),version integer NOT NULL,answers jsonb NOT NULL,revision_day date NOT NULL DEFAULT (now() AT TIME ZONE 'Asia/Aden')::date,PRIMARY KEY(response_id,version));
CREATE TABLE IF NOT EXISTS feedback_tickets(
 id uuid PRIMARY KEY,owner_hash text NOT NULL,subject text,account_type text NOT NULL CHECK(account_type IN ('merchant','customer')),anonymous boolean NOT NULL,
 kind text NOT NULL CHECK(kind IN ('suggestion','complaint','note')),title text NOT NULL,description text NOT NULL,category text NOT NULL,
 status text NOT NULL DEFAULT 'new' CHECK(status IN ('new','reviewing','in_progress','done','rejected','closed')),
 assigned_to text,version integer NOT NULL DEFAULT 1,created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK((anonymous AND subject IS NULL) OR (NOT anonymous AND subject IS NOT NULL))
);
ALTER TABLE feedback_tickets ADD COLUMN IF NOT EXISTS public_version integer NOT NULL DEFAULT 1;
ALTER TABLE feedback_tickets ADD COLUMN IF NOT EXISTS public_updated_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE feedback_tickets ADD COLUMN IF NOT EXISTS resolved_at timestamptz;
CREATE INDEX IF NOT EXISTS feedback_owner ON feedback_tickets(owner_hash,created_at DESC,id DESC);
CREATE TABLE IF NOT EXISTS feedback_messages(id uuid PRIMARY KEY,ticket_id uuid NOT NULL REFERENCES feedback_tickets(id),author_type text NOT NULL CHECK(author_type IN ('user','admin')),admin_username text,internal boolean NOT NULL DEFAULT false,body text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),CHECK(NOT internal OR author_type='admin'));
CREATE TABLE IF NOT EXISTS feedback_attachments(id uuid PRIMARY KEY,ticket_id uuid NOT NULL REFERENCES feedback_tickets(id),mime text NOT NULL CHECK(mime='image/webp'),data bytea NOT NULL CHECK(octet_length(data)<=2000000));
CREATE TABLE IF NOT EXISTS engagement_notifications(id uuid PRIMARY KEY,subject text,account_type text NOT NULL,owner_hash text,source_event text NOT NULL,kind text NOT NULL,message text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),read_at timestamptz,CHECK(subject IS NOT NULL OR owner_hash IS NOT NULL));
CREATE UNIQUE INDEX IF NOT EXISTS engagement_named_notice ON engagement_notifications(subject,account_type,source_event) WHERE subject IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS engagement_private_notice ON engagement_notifications(owner_hash,source_event) WHERE owner_hash IS NOT NULL;
CREATE OR REPLACE FUNCTION engagement_question_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE parent uuid;
BEGIN
 IF TG_TABLE_NAME='survey_questions' THEN parent:=COALESCE(NEW.survey_id,OLD.survey_id); ELSE SELECT survey_id INTO parent FROM survey_questions WHERE id=COALESCE(NEW.question_id,OLD.question_id); END IF;
 IF EXISTS(SELECT 1 FROM engagement_surveys WHERE id=parent AND locked_at IS NOT NULL) THEN RAISE EXCEPTION 'Survey definition locked after participation'; END IF;
 RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
END $$;
DROP TRIGGER IF EXISTS survey_question_locked ON survey_questions;
CREATE TRIGGER survey_question_locked BEFORE INSERT OR UPDATE OR DELETE ON survey_questions FOR EACH ROW EXECUTE FUNCTION engagement_question_guard();
DROP TRIGGER IF EXISTS survey_option_locked ON survey_options;
CREATE TRIGGER survey_option_locked BEFORE INSERT OR UPDATE OR DELETE ON survey_options FOR EACH ROW EXECUTE FUNCTION engagement_question_guard();
CREATE OR REPLACE FUNCTION engagement_survey_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.id<>OLD.id OR NEW.series_id<>OLD.series_id OR NEW.edition<>OLD.edition THEN RAISE EXCEPTION 'Survey version identity is immutable'; END IF;
 IF OLD.locked_at IS NOT NULL AND (NEW.locked_at IS NULL OR ROW(NEW.title,NEW.description,NEW.audience,NEW.anonymous,NEW.starts_at,NEW.image) IS DISTINCT FROM ROW(OLD.title,OLD.description,OLD.audience,OLD.anonymous,OLD.starts_at,OLD.image)) THEN RAISE EXCEPTION 'Survey content locked; create a new edition'; END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS survey_identity_locked ON engagement_surveys;
CREATE TRIGGER survey_identity_locked BEFORE UPDATE ON engagement_surveys FOR EACH ROW EXECUTE FUNCTION engagement_survey_guard();
CREATE OR REPLACE FUNCTION engagement_response_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF ROW(NEW.id,NEW.survey_id,NEW.anonymous,NEW.subject,NEW.account_type,NEW.respondent_name,NEW.cohort,NEW.edit_hash,NEW.submitted_day) IS DISTINCT FROM ROW(OLD.id,OLD.survey_id,OLD.anonymous,OLD.subject,OLD.account_type,OLD.respondent_name,OLD.cohort,OLD.edit_hash,OLD.submitted_day) THEN RAISE EXCEPTION 'Survey response identity/privacy is immutable'; END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS survey_response_private ON survey_responses;
CREATE TRIGGER survey_response_private BEFORE UPDATE ON survey_responses FOR EACH ROW EXECUTE FUNCTION engagement_response_guard();
DROP TRIGGER IF EXISTS survey_revision_immutable ON survey_response_revisions;
CREATE TRIGGER survey_revision_immutable BEFORE UPDATE OR DELETE ON survey_response_revisions FOR EACH ROW EXECUTE FUNCTION admin_immutable_audit();
DROP TRIGGER IF EXISTS feedback_message_immutable ON feedback_messages;
CREATE TRIGGER feedback_message_immutable BEFORE UPDATE OR DELETE ON feedback_messages FOR EACH ROW EXECUTE FUNCTION admin_immutable_audit();

ALTER TABLE engagement_notifications ADD COLUMN IF NOT EXISTS available_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE engagement_notifications ADD COLUMN IF NOT EXISTS entity_id uuid REFERENCES engagement_surveys(id);
CREATE OR REPLACE FUNCTION survey_participation_guard() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
 IF NEW.survey_id<>OLD.survey_id OR NEW.subject_hash<>OLD.subject_hash OR (OLD.issued_commitment IS NOT NULL AND NEW.issued_commitment IS DISTINCT FROM OLD.issued_commitment) OR (OLD.named_submitted AND NOT NEW.named_submitted) THEN RAISE EXCEPTION 'Participation identity/issued grant is immutable'; END IF; RETURN NEW; END $$;
DROP TRIGGER IF EXISTS participation_immutable ON survey_participation;
CREATE TRIGGER participation_immutable BEFORE UPDATE ON survey_participation FOR EACH ROW EXECUTE FUNCTION survey_participation_guard();

COMMIT;
