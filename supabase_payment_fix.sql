-- ============================================================
-- UNANI ACADEMY — PAYMENT & VERIFICATION FIX MIGRATION
-- Run this script in the Supabase SQL Editor.
-- Non-destructive: Does NOT drop tables or delete existing data.
-- ============================================================

-- 1. Create payment_orders table to record orders bound to users
CREATE TABLE IF NOT EXISTS public.payment_orders (
  order_id text PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  item_type text NOT NULL,
  item_id text NOT NULL,
  amount integer NOT NULL,
  currency text NOT NULL DEFAULT 'INR',
  status text NOT NULL DEFAULT 'created',
  payment_id text,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Ensure all required columns exist if the table was created previously
ALTER TABLE public.payment_orders
  ADD COLUMN IF NOT EXISTS user_id uuid REFERENCES auth.users(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS item_type text,
  ADD COLUMN IF NOT EXISTS item_id text,
  ADD COLUMN IF NOT EXISTS amount integer,
  ADD COLUMN IF NOT EXISTS currency text DEFAULT 'INR',
  ADD COLUMN IF NOT EXISTS status text DEFAULT 'created',
  ADD COLUMN IF NOT EXISTS payment_id text,
  ADD COLUMN IF NOT EXISTS created_at timestamptz DEFAULT now();

CREATE UNIQUE INDEX IF NOT EXISTS payment_orders_order_id_key ON public.payment_orders(order_id);

-- Enable RLS (Service role handles backend edge function access)
ALTER TABLE public.payment_orders ENABLE ROW LEVEL SECURITY;

-- 2. Ensure purchases table has all columns expected by course access and history
ALTER TABLE public.purchases
  ADD COLUMN IF NOT EXISTS course_name text,
  ADD COLUMN IF NOT EXISTS payment_id text,
  ADD COLUMN IF NOT EXISTS amount integer,
  ADD COLUMN IF NOT EXISTS status text DEFAULT 'active',
  ADD COLUMN IF NOT EXISTS valid_until timestamptz,
  ADD COLUMN IF NOT EXISTS expires_at timestamptz;

-- 3. Prevent duplicate purchases per Razorpay payment
CREATE UNIQUE INDEX IF NOT EXISTS purchases_payment_id_key
  ON public.purchases(payment_id) WHERE payment_id IS NOT NULL;

-- 4. Fill valid_until / expires_at for any older purchases if null
UPDATE public.purchases
SET valid_until = purchased_at + interval '30 days',
    expires_at = purchased_at + interval '30 days'
WHERE valid_until IS NULL AND expires_at IS NULL;
