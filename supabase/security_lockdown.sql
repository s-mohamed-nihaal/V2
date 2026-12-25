-- Run once in the Supabase SQL editor. Re-running older setup scripts undoes this.
-- Then make your admin user an admin (they must sign out and in again):
--   update auth.users set raw_app_meta_data = raw_app_meta_data || '{"role":"admin"}'
--   where email = 'YOUR_ADMIN_EMAIL';
begin;

create or replace function public.is_admin() returns boolean language sql stable as
$$ select coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') = 'admin' $$;

do $$
declare p record;
begin
  for p in
    select schemaname, tablename, policyname from pg_policies
    where (schemaname = 'public' and tablename in ('courses','materials','purchases','payment_orders'))
       or (schemaname = 'storage' and tablename = 'objects'
           and coalesce(qual,'') || coalesce(with_check,'') ~ '(course-files|study-materials)')
  loop
    execute format('drop policy %I on %I.%I', p.policyname, p.schemaname, p.tablename);
  end loop;
end $$;

alter table public.courses enable row level security;
alter table public.materials enable row level security;
alter table public.purchases enable row level security;
alter table public.payment_orders enable row level security;

create policy "read courses" on public.courses for select using (true);
create policy "admin courses" on public.courses for all using (public.is_admin()) with check (public.is_admin());
create policy "read materials" on public.materials for select using (true);
create policy "admin materials" on public.materials for all using (public.is_admin()) with check (public.is_admin());

-- Users can only read purchases. Only the payment function (service role) writes them.
create policy "read own purchases" on public.purchases for select using (auth.uid() = user_id);

create policy "read study files" on storage.objects for select
  using (bucket_id in ('course-files','study-materials'));
create policy "admin study files" on storage.objects for all
  using (bucket_id in ('course-files','study-materials') and public.is_admin())
  with check (bucket_id in ('course-files','study-materials') and public.is_admin());

commit;
