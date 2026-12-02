-- Pos-El v4.5 · Rubrik (ruang publik anonim)
-- Jalankan seluruh berkas ini di Supabase → SQL Editor → Run.
-- Aman dijalankan berulang (idempotent).

-- ============================================================
-- 1. Tabel pesan Rubrik
-- ============================================================
create table if not exists public.posel_rubrik (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references auth.users(id) on delete cascade,
  nama        text not null check (char_length(nama) between 1 and 40),
  kind        text not null default 'text' check (kind in ('text','ping')),
  body        text not null default '' check (char_length(body) <= 2000),
  created_at  timestamptz not null default now()
);

create index if not exists posel_rubrik_id_idx   on public.posel_rubrik (id desc);
create index if not exists posel_rubrik_waktu_idx on public.posel_rubrik (created_at desc);
create index if not exists posel_rubrik_user_idx  on public.posel_rubrik (user_id, created_at desc);

alter table public.posel_rubrik enable row level security;

drop policy if exists rubrik_baca on public.posel_rubrik;
create policy rubrik_baca on public.posel_rubrik
  for select to authenticated using (true);

drop policy if exists rubrik_tulis on public.posel_rubrik;
create policy rubrik_tulis on public.posel_rubrik
  for insert to authenticated with check (user_id = auth.uid());

-- ============================================================
-- 2. Tabel kehadiran (berapa yang aktif)
-- ============================================================
create table if not exists public.posel_rubrik_hadir (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  nama       text not null default '',
  last_seen  timestamptz not null default now()
);

create index if not exists posel_rubrik_hadir_waktu_idx on public.posel_rubrik_hadir (last_seen desc);

alter table public.posel_rubrik_hadir enable row level security;

drop policy if exists hadir_baca on public.posel_rubrik_hadir;
create policy hadir_baca on public.posel_rubrik_hadir
  for select to authenticated using (true);

drop policy if exists hadir_masuk on public.posel_rubrik_hadir;
create policy hadir_masuk on public.posel_rubrik_hadir
  for insert to authenticated with check (user_id = auth.uid());

drop policy if exists hadir_ubah on public.posel_rubrik_hadir;
create policy hadir_ubah on public.posel_rubrik_hadir
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ============================================================
-- 3. Batas laju: 20 pesan/menit, PING 1x per 30 detik
-- ============================================================
create or replace function public.posel_rubrik_cek_laju()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  n integer;
  p timestamptz;
begin
  select count(*) into n
    from public.posel_rubrik
   where user_id = new.user_id
     and created_at > now() - interval '60 seconds';

  if n >= 20 then
    raise exception 'Terlalu banyak pesan. Tunggu sebentar.';
  end if;

  if new.kind = 'ping' then
    select max(created_at) into p
      from public.posel_rubrik
     where user_id = new.user_id and kind = 'ping';
    if p is not null and p > now() - interval '30 seconds' then
      raise exception 'PING terlalu sering. Tunggu 30 detik.';
    end if;
  end if;

  return new;
end $$;

drop trigger if exists trg_rubrik_laju on public.posel_rubrik;
create trigger trg_rubrik_laju
  before insert on public.posel_rubrik
  for each row execute function public.posel_rubrik_cek_laju();

-- ============================================================
-- 4. Pembersihan otomatis: simpan hanya 7 hari terakhir
-- ============================================================
create or replace function public.posel_rubrik_bersih()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.posel_rubrik where created_at < now() - interval '7 days';
  delete from public.posel_rubrik_hadir where last_seen < now() - interval '10 minutes';
end $$;

grant execute on function public.posel_rubrik_bersih() to authenticated;

-- ============================================================
-- 5. Realtime (abaikan bila sudah ditambahkan)
-- ============================================================
do $$
begin
  alter publication supabase_realtime add table public.posel_rubrik;
exception
  when duplicate_object then null;
  when undefined_object then null;
end $$;

-- verifikasi singkat
select 'posel_rubrik' as tabel, count(*) as baris from public.posel_rubrik;
