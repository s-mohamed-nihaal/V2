-- ============================================================
-- UNANI ACADEMY - FREE / PREMIUM NOTES & ATTACHMENTS MIGRATION
-- Run this script in the Supabase SQL Editor.
-- Safe & idempotent: does not drop tables or delete data.
-- ============================================================

-- 1. Ensure materials table has subject_id, media_type, image_path, video_path, title, storage_path
ALTER TABLE public.materials
  ADD COLUMN IF NOT EXISTS subject_id text,
  ADD COLUMN IF NOT EXISTS media_type text DEFAULT 'pdf',
  ADD COLUMN IF NOT EXISTS image_path text,
  ADD COLUMN IF NOT EXISTS video_path text,
  ADD COLUMN IF NOT EXISTS title text,
  ADD COLUMN IF NOT EXISTS storage_path text NOT NULL DEFAULT '';

-- 2. Add access_type ('free' or 'premium') to materials.
--    Defaults to 'premium' so existing uploaded materials remain gated behind payment.
ALTER TABLE public.materials
  ADD COLUMN IF NOT EXISTS access_type text NOT NULL DEFAULT 'premium';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'materials_access_type_check'
  ) THEN
    ALTER TABLE public.materials
      ADD CONSTRAINT materials_access_type_check
      CHECK (access_type IN ('free', 'premium'));
  END IF;
END $$;

-- 3. Add attachments jsonb array column for extra PDFs & attachments per note entry
ALTER TABLE public.materials
  ADD COLUMN IF NOT EXISTS attachments jsonb NOT NULL DEFAULT '[]'::jsonb;

-- 4. Index for fast subject + access_type filtering
CREATE INDEX IF NOT EXISTS materials_year_subject_access_idx
  ON public.materials (year, subject_id, access_type);
