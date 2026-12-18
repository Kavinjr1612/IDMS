-- Migration: Remove billing_clerk role and restrict Web Admin operations to owner
-- Run this in Supabase SQL Editor if you already executed the earlier schema.sql.

DELETE FROM public.profiles WHERE role = 'billing_clerk';

ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_role_check;
ALTER TABLE public.profiles
  ADD CONSTRAINT profiles_role_check CHECK (role IN ('owner', 'salesman'));

-- Update schema.sql functions & policies cleanly (safe to re-run schema.sql or apply below)
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role TEXT;
BEGIN
  v_role := COALESCE(NEW.raw_user_meta_data->>'role', 'salesman');
  IF v_role NOT IN ('owner', 'salesman') THEN
    v_role := 'salesman';
  END IF;

  INSERT INTO public.profiles (id, full_name, role, phone, territory_code)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
    v_role,
    NEW.raw_user_meta_data->>'phone',
    NEW.raw_user_meta_data->>'territory_code'
  )
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$$;
