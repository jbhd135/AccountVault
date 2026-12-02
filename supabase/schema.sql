-- AccountVault Supabase End-to-End Encrypted Sync Table
-- 在 Supabase 控制台左侧进入 SQL Editor -> New query，粘贴并点击 Run 即可完成初始化。

create table if not exists public.user_vaults (
  user_id uuid primary key references auth.users (id) on delete cascade,
  salt text not null,
  ciphertext text not null,
  schema_version integer not null default 2,
  updated_at timestamptz not null default now()
);

alter table public.user_vaults enable row level security;

drop policy if exists "Users can view own vault" on public.user_vaults;
create policy "Users can view own vault"
  on public.user_vaults
  for select
  using (auth.uid() = user_id);

drop policy if exists "Users can insert own vault" on public.user_vaults;
create policy "Users can insert own vault"
  on public.user_vaults
  for insert
  with check (auth.uid() = user_id);

drop policy if exists "Users can update own vault" on public.user_vaults;
create policy "Users can update own vault"
  on public.user_vaults
  for update
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "Users can delete own vault" on public.user_vaults;
create policy "Users can delete own vault"
  on public.user_vaults
  for delete
  using (auth.uid() = user_id);
