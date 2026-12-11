-- ITB Water Refill Finder — skema Supabase
-- Jalankan seluruh file ini di Supabase: SQL Editor > New query > Run.

-- ========== TABEL ==========
create table if not exists public.stations (
  id text primary key,
  name text not null,
  building text not null default '',
  floor text not null default '',
  lat double precision,
  lng double precision,
  coord_source text not null default '',
  status text not null default 'belum' check (status in ('aktif','perbaikan','nonaktif','belum')),
  notes text not null default '',
  water_types text not null default '',
  hours text not null default '',
  photo_url text not null default '',
  updated_at timestamptz
);

create table if not exists public.reports (
  id text primary key,                         -- nomor tiket, mis. WRF-261211-K7QM
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  reporter_name text,
  contact text,
  station_id text not null references public.stations(id),
  category text not null check (category in ('Mesin tidak berfungsi','Air tidak keluar','Kualitas air bermasalah','Keran rusak','Area fasilitas kotor','Masalah lainnya')),
  description text not null check (char_length(description) between 10 and 1000),
  photo_url text,
  status text not null default 'menunggu' check (status in ('menunggu','ditangani','selesai','ditolak')),
  admin_response text,
  history jsonb not null default '[]'::jsonb,
  constraint reject_needs_reason check (status <> 'ditolak' or char_length(coalesce(admin_response,'')) >= 5)
);

create table if not exists public.reviews (
  id text primary key,
  created_at timestamptz not null default now(),
  name text,
  station_id text not null references public.stations(id),
  rating int not null check (rating between 1 and 5),
  comment text not null check (char_length(comment) between 5 and 600),
  photo_url text,
  status text not null default 'pending' check (status in ('pending','approved','rejected'))
);

create table if not exists public.refills (
  id text primary key,
  created_at timestamptz not null default now(),
  station_id text not null references public.stations(id),
  volume_ml int not null check (volume_ml between 100 and 2000)
);

-- Daftar akun admin (isi user_id dari Authentication > Users)
create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

-- ========== FUNGSI ==========
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

-- Pelacakan tiket tanpa membuka nama/kontak pelapor
create or replace function public.track_report(ticket text)
returns table (id text, station_id text, category text, status text, admin_response text, created_at timestamptz, updated_at timestamptz, history jsonb)
language sql stable security definer set search_path = public as $$
  select r.id, r.station_id, r.category, r.status, r.admin_response, r.created_at, r.updated_at, r.history
  from public.reports r where r.id = upper(trim(ticket));
$$;
grant execute on function public.track_report(text) to anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;

-- ========== ROW LEVEL SECURITY ==========
alter table public.stations enable row level security;
alter table public.reports  enable row level security;
alter table public.reviews  enable row level security;
alter table public.refills  enable row level security;
alter table public.admins   enable row level security;

-- Fasilitas: semua orang boleh baca, hanya admin yang mengubah
drop policy if exists st_read on public.stations;
create policy st_read on public.stations for select using (true);
drop policy if exists st_admin on public.stations;
create policy st_admin on public.stations for all using (public.is_admin()) with check (public.is_admin());

-- Laporan: siapa pun boleh mengirim (status awal wajib 'menunggu'); hanya admin yang baca/ubah
drop policy if exists rp_insert on public.reports;
create policy rp_insert on public.reports for insert with check (status = 'menunggu' and admin_response is null);
drop policy if exists rp_admin on public.reports;
create policy rp_admin on public.reports for all using (public.is_admin()) with check (public.is_admin());

-- Ulasan: kirim selalu 'pending'; publik hanya melihat yang 'approved'
drop policy if exists rv_insert on public.reviews;
create policy rv_insert on public.reviews for insert with check (status = 'pending');
drop policy if exists rv_read on public.reviews;
create policy rv_read on public.reviews for select using (status = 'approved' or public.is_admin());
drop policy if exists rv_admin on public.reviews;
create policy rv_admin on public.reviews for update using (public.is_admin()) with check (public.is_admin());

-- Isi ulang: siapa pun boleh mencatat dan melihat total
drop policy if exists rf_insert on public.refills;
create policy rf_insert on public.refills for insert with check (true);
drop policy if exists rf_read on public.refills;
create policy rf_read on public.refills for select using (true);

-- Tabel admin hanya terlihat oleh admin
drop policy if exists ad_read on public.admins;
create policy ad_read on public.admins for select using (public.is_admin());

-- ========== PENYIMPANAN FOTO ==========
insert into storage.buckets (id, name, public) values ('wrf-photos', 'wrf-photos', true)
on conflict (id) do nothing;
drop policy if exists photos_read on storage.objects;
create policy photos_read on storage.objects for select using (bucket_id = 'wrf-photos');
drop policy if exists photos_upload on storage.objects;
create policy photos_upload on storage.objects for insert
  with check (bucket_id = 'wrf-photos' and (storage.foldername(name))[1] in ('reports','reviews'));
drop policy if exists photos_admin on storage.objects;
create policy photos_admin on storage.objects for all
  using (bucket_id = 'wrf-photos' and public.is_admin()) with check (bucket_id = 'wrf-photos' and public.is_admin());

-- ========== DATA AWAL ==========
-- 6 lokasi dari website awal. Koordinat selain GKU 3 belum ada: isi lewat dashboard admin.
insert into public.stations (id, name, building, floor, lat, lng, coord_source) values
  ('D1','Water Refill Gedung FTI','Gedung FTI','Lantai 1',null,null,''),
  ('D2','Dispenser Gedung B','Gedung B','Lantai 2',null,null,''),
  ('D3','Water Refill GKU 3','GKU 3','Lantai 1',-6.92714,107.77006,'Website awal'),
  ('D4','Dispenser Musala Al-Wasath','Musala Al-Wasath','Lantai 1',null,null,''),
  ('D5','Water Refill KOICA','Gedung KOICA','Lantai 1',null,null,''),
  ('D6','Water Refill Plaza Utama','Plaza Utama','Lantai 1',null,null,'')
on conflict (id) do nothing;
