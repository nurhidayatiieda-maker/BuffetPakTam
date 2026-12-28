-- =====================================================================
-- Bufet Ramadan Pak Tam 2027: pangkalan data Supabase
--
-- Tampal SEMUA kandungan fail ini di Supabase > SQL Editor > Run.
-- Selamat dijalankan semula: data sedia ada tidak dipadam.
--
-- Semua jadual berada dalam skema "app" yang tidak dibuka kepada API.
-- Laman web hanya boleh memanggil fungsi public.app_* di bawah.
-- =====================================================================

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists app;

create sequence if not exists app.rev_seq;

create table if not exists app.settings (
  id int primary key default 1 check (id = 1),
  data jsonb not null default '{}',
  seating jsonb not null default '{}',
  rev bigint not null default nextval('app.rev_seq')
);

create table if not exists app.bookings (
  invoice_no text primary key,
  date text not null,
  data jsonb not null,
  deleted boolean not null default false,
  rev bigint not null default nextval('app.rev_seq'),
  created_at timestamptz not null default now()
);
create index if not exists bookings_date on app.bookings (date);
create index if not exists bookings_rev on app.bookings (rev);

create table if not exists app.receipts (
  invoice_no text not null references app.bookings on delete cascade,
  kind text not null check (kind in ('utama', 'tambah')),
  name text not null default '',
  data text not null,
  primary key (invoice_no, kind)
);

create table if not exists app.notifications (
  id bigint generated always as identity primary key,
  data jsonb not null,
  read boolean not null default false,
  rev bigint not null default nextval('app.rev_seq')
);

create table if not exists app.users (
  user_id text primary key,
  name text not null default '',
  pin_hash text not null,
  role text not null default 'staf' check (role in ('pemilik', 'staf')),
  status text not null default 'menunggu' check (status in ('aktif', 'menunggu')),
  fails int not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now()
);

-- Status dibaca disimpan bagi setiap pengguna
create table if not exists app.noti_reads (
  user_id text not null references app.users on delete cascade,
  noti_id bigint not null references app.notifications on delete cascade,
  rev bigint not null default nextval('app.rev_seq'),
  primary key (user_id, noti_id)
);
-- Kekalkan status dibaca daripada versi terdahulu (dahulu dikongsi semua pengguna)
insert into app.noti_reads (user_id, noti_id)
  select u.user_id, n.id from app.users u cross join app.notifications n where n.read on conflict do nothing;
update app.notifications set read = false where read;

alter table app.noti_reads add column if not exists cleared boolean not null default false;

create table if not exists app.sessions (
  token_hash text primary key,
  user_id text not null references app.users on delete cascade,
  expires_at timestamptz not null
);

create table if not exists app.hits (
  ip text not null,
  kind text not null,
  at timestamptz not null default now()
);
create index if not exists hits_lookup on app.hits (ip, kind, at);

-- Noti desktop (Web Push) semasa sistem ditutup. Kunci dijana di sini dan tidak pernah keluar dari pangkalan data.
create table if not exists app.push_key (
  id int primary key default 1 check (id = 1),
  priv bytea not null,
  pub text not null,
  tokens jsonb not null default '{}'
);
create table if not exists app.push_subs (
  endpoint text primary key,
  user_id text not null references app.users on delete cascade,
  req bigint,
  created_at timestamptz not null default now()
);

-- pg_net menghantar isyarat noti. Jika tidak tersedia, semua fungsi lain tetap berjalan.
do $$
begin
  create extension if not exists pg_net with schema extensions;
exception when others then
  raise notice 'pg_net tidak tersedia, noti semasa sistem ditutup tidak aktif: %', sqlerrm;
end $$;

-- Tetapan asal. Selepas ini semuanya diubah di Admin > Tetapan.
insert into app.settings (id, data) values (1, '{
  "configVersion": 5,
  "priceAdult": 88, "priceChild": 48, "priceInfant": 0,
  "dailyLimit": 448, "babyChairLimit": 10,
  "packages": [
    {"id":"early_bird","name":"Tempahan Awal","status":"AKTIF","period":"1 Jan – 31 Jan 2027","startDateTime":"2027-01-01T00:00","endDateTime":"2027-01-31T23:59","priceAdult":78,"priceChild":42,"priceInfant":0},
    {"id":"biasa","name":"Biasa","status":"AKTIF","period":"Sepanjang Ramadan 2027","startDateTime":"","endDateTime":"","priceAdult":88,"priceChild":48,"priceInfant":0},
    {"id":"happy_hour","name":"Promosi Istimewa","status":"AKTIF","period":"8 Feb 2027 (10:00 PG – 2:00 PTG)","startDateTime":"2027-02-08T10:00","endDateTime":"2027-02-08T14:00","priceAdult":82,"priceChild":45,"priceInfant":0}
  ]
}') on conflict (id) do nothing;

-- ---------------------------------------------------------------------
-- Fungsi dalaman
-- ---------------------------------------------------------------------
create or replace function app.local_now() returns timestamp
language sql stable as $$ select now() at time zone 'Asia/Kuala_Lumpur' $$;

-- Pakej sedang dijual? Minit tamat masih dikira: tamat 11.24 bermaksud harga bertukar tepat 11.25.
create or replace function app.pkg_on(x jsonb, p_at timestamp default app.local_now()) returns boolean
language sql stable as $$
  select x->>'id' = 'biasa' or (
    coalesce(x->>'status', '') <> 'BELUM_MULA'
    and (coalesce(x->>'startDateTime', '') = '' or p_at >= (x->>'startDateTime')::timestamp)
    and (coalesce(x->>'endDateTime', '') = '' or p_at < date_trunc('minute', (x->>'endDateTime')::timestamp) + interval '1 minute'))
$$;

create or replace function app.now_ms() returns bigint
language sql stable as $$ select (extract(epoch from now()) * 1000)::bigint $$;

create or replace function app.iso_now() returns text
language sql stable as $$ select to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') $$;

create or replace function app.valid_date(p text) returns boolean
language sql immutable as $$
  select coalesce(p ~ '^2027-(02|03)-[0-3][0-9]$' and p between '2027-02-08' and '2027-03-09', false)
$$;

create or replace function app.pax(d jsonb) returns int
language sql immutable as $$
  select coalesce((d->>'paxAdult')::int, 0) + coalesce((d->>'paxChild')::int, 0) + coalesce((d->>'paxInfant')::int, 0)
$$;

create or replace function app.phone(p text) returns text
language sql immutable as $$
  select regexp_replace(regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g'), '^60', '0')
$$;

create or replace function app.table_ids(p text) returns text[]
language sql immutable as $$
  select coalesce(array_agg(upper(m[1])), '{}') from regexp_matches(coalesce(p, ''), '\m([RD][0-9]+)\M', 'gi') m
$$;

-- R1-R32 dan D1-D20: 4 tempat. R33-R40 dan D21-D36: 10 tempat.
create or replace function app.table_cap(p text) returns int
language sql immutable as $$
  select case
    when p ~ '^R[0-9]{1,2}$' and substr(p, 2)::int between 1 and 32 then 4
    when p ~ '^R[0-9]{1,2}$' and substr(p, 2)::int between 33 and 40 then 10
    when p ~ '^D[0-9]{1,2}$' and substr(p, 2)::int between 1 and 20 then 4
    when p ~ '^D[0-9]{1,2}$' and substr(p, 2)::int between 21 and 36 then 10
    else 0 end
$$;

-- Tetapan > Tarikh Operasi: 'buka', 'dewan' (dewan tutup), 'kedai' (kedai tutup) atau 'luar' (luar tarikh operasi)
create or replace function app.day_state(p_date text) returns text
language sql stable as $$
  select case
    when p_date < coalesce(data->>'openFrom', '2027-02-08') or p_date > coalesce(data->>'openTo', '2027-03-09') then 'luar'
    else coalesce(data->'dayStatus'->>p_date, 'buka') end
  from app.settings where id = 1
$$;

-- Baki pax: yang lebih kecil antara had harian dan tempat duduk yang belum diambil
create or replace function app.avail(p_date text, p_exclude text default null) returns int
language plpgsql stable set search_path = app, pg_temp as $$
declare v_limit int; v_booked int; v_unseated int; v_used int; v_state text := app.day_state(p_date); v_cap int := 448;
begin
  if v_state in ('kedai', 'luar') then return 0; end if;
  if v_state = 'dewan' then v_cap := 208; end if; -- Restoran sahaja
  select coalesce((data->>'dailyLimit')::int, 448) into v_limit from settings where id = 1;
  with act as (
    select app.pax(data) p,
      array(select t from unnest(app.table_ids(data->>'tableNo')) t where v_state <> 'dewan' or t like 'R%') ids from bookings
    where date = p_date and not deleted and data->>'status' <> 'Batal' and invoice_no is distinct from p_exclude
  )
  select coalesce(sum(p), 0), coalesce(sum(p) filter (where cardinality(ids) = 0), 0),
         (select coalesce(sum(app.table_cap(t)), 0) from (select distinct unnest(ids) t from act) q)
    into v_booked, v_unseated, v_used from act;
  return greatest(0, least(v_limit - v_booked, v_cap - v_used - v_unseated));
end $$;

create or replace function app.chairs_left(p_date text, p_exclude text default null) returns int
language sql stable set search_path = app, pg_temp as $$
  select greatest(0,
    (select coalesce((data->>'babyChairLimit')::int, 10) from settings where id = 1)
    - (select coalesce(sum(coalesce((data->>'babyChairs')::int, 0)), 0)::int from bookings
       where date = p_date and not deleted and data->>'status' <> 'Batal' and invoice_no is distinct from p_exclude))
$$;

create or replace function app.is_closed(p_date text) returns boolean
language sql stable as $$
  select app.day_state(p_date) in ('kedai', 'luar')
      or p_date < to_char(app.local_now(), 'YYYY-MM-DD')
      or (p_date = to_char(app.local_now(), 'YYYY-MM-DD')
        and to_char(app.local_now(), 'HH24:MI') >= coalesce((select data->>'closeTime' from app.settings where id = 1), '22:00')) -- Tetapan > Waktu Tutup
$$;

create or replace function app.count_in(p jsonb, k text) returns int
language plpgsql immutable as $$
begin
  if coalesce(p->>k, '0') !~ '^[0-9]{1,4}$' then raise exception 'Bilangan pax tidak sah.'; end if;
  return coalesce(p->>k, '0')::int;
end $$;

-- Had percubaan bagi setiap alamat IP
create or replace function app.throttle(p_kind text, p_max int, p_window interval) returns boolean
language plpgsql set search_path = app, pg_temp as $$
declare v_ip text;
begin
  v_ip := nullif(current_setting('request.headers', true), '')::json->>'cf-connecting-ip';
  if v_ip is null then return true; end if;
  delete from hits where at < now() - interval '1 day';
  if (select count(*) from hits where ip = v_ip and kind = p_kind and at > now() - p_window) >= p_max then return false; end if;
  insert into hits (ip, kind) values (v_ip, p_kind);
  return true;
end $$;

-- No. invois ialah kunci pelanggan, jadi tekaan dihadkan: 20 carian yang tidak ditemui sejam bagi setiap alamat IP.
-- Fungsi yang memanggilnya mesti memulangkan "error", bukan raise, supaya kiraan tidak dibatalkan bersama transaksi.
create or replace function app.guess_blocked() returns boolean
language sql stable set search_path = app, pg_temp as $$
  select count(*) >= 20 from hits where kind = 'guess' and at > now() - interval '1 hour'
    and ip = nullif(current_setting('request.headers', true), '')::json->>'cf-connecting-ip'
$$;

create or replace function app.guess_error(p_add boolean) returns jsonb
language plpgsql set search_path = app, pg_temp as $$
begin
  if p_add then
    perform app.throttle('guess', 1000000, interval '1 hour');
    return jsonb_build_object('error', 'Tempahan tidak ditemui.');
  end if;
  return jsonb_build_object('error', 'Terlalu banyak carian yang tidak ditemui. Semak no. invois anda dan cuba lagi selepas sejam.');
end $$;

-- INV-R27- dan 8 aksara rawak yang belum pernah digunakan (termasuk oleh rekod yang dipadam)
create or replace function app.new_inv() returns text
language plpgsql set search_path = app, extensions, pg_temp as $$
declare b bytea; v text; c_chars constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
begin
  loop
    b := gen_random_bytes(8);
    select 'INV-R27-' || string_agg(substr(c_chars, get_byte(b, g) % 31 + 1, 1), '' order by g) into v from generate_series(0, 7) g;
    exit when not exists (select 1 from bookings where invoice_no = v);
  end loop;
  return v;
end $$;

-- "AHMAD BIN ALI" menjadi "Ahmad bin Ali". Peraturan yang sama ada dalam properCase (index.html).
create or replace function app.proper(p text) returns text
language plpgsql immutable as $$
declare s text := lower(regexp_replace(trim(coalesce(p, '')), '\s+', ' ', 'g')); r text := ''; c text; w text; up boolean := true;
begin
  for i in 1..length(s) loop
    c := substr(s, i, 1);
    r := r || case when up then upper(c) else c end;
    up := c ~ '[\s/(."-]';
  end loop;
  foreach w in array array['Bin', 'Binti', 'Binte', 'A/L', 'A/P'] loop
    r := regexp_replace(r, '(\s)' || w || '(?=\s)', '\1' || lower(w), 'g');
  end loop;
  return r;
end $$;

-- Simpan resit hanya jika ia benar-benar gambar atau PDF
create or replace function app.put_receipt(p_inv text, p_kind text, p_name text, p_data text) returns boolean
language plpgsql set search_path = app, pg_temp as $$
begin
  if coalesce(p_data, '') = '' then return false; end if;
  if length(p_data) > 1500000 then raise exception 'Fail resit terlalu besar. Had ialah 1 MB.'; end if;
  if p_data !~ '^data:(image/jpeg|image/png|application/pdf);base64,[A-Za-z0-9+/=]+$' then raise exception 'Resit mesti gambar atau PDF.'; end if;
  insert into receipts (invoice_no, kind, name, data) values (p_inv, p_kind, left(coalesce(p_name, ''), 120), p_data)
  on conflict (invoice_no, kind) do update set name = excluded.name, data = excluded.data;
  return true;
end $$;

create or replace function app.check_pin(p_pin text) returns void
language plpgsql immutable as $$
begin
  if coalesce(p_pin, '') !~ '^[0-9]{6}$' then raise exception 'No. PIN mesti 6 digit.'; end if;
  if p_pin ~ '^(.)\1{5}$' or p_pin in ('123456', '654321') then raise exception 'No. PIN terlalu mudah diteka. Sila pilih nombor lain.'; end if;
end $$;

create or replace function app.clean_id(p text) returns text
language plpgsql immutable as $$
declare v text := upper(trim(coalesce(p, '')));
begin
  if v !~ '^[A-Z0-9]{3,20}$' then raise exception 'ID Pengguna mesti 3 hingga 20 huruf atau nombor, tanpa ruang.'; end if;
  return v;
end $$;

create or replace function app.who(p_token text) returns app.users
language plpgsql stable set search_path = app, extensions, pg_temp as $$
declare u app.users;
begin
  select x.* into u from sessions s join users x using (user_id)
  where s.token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex') and s.expires_at > now() and x.status = 'aktif';
  if not found then raise exception 'SESI_TAMAT'; end if;
  return u;
end $$;

-- Cipta pemilik pertama, atau tetapkan semula PIN pemilik yang terlupa.
-- Hanya boleh dijalankan dalam SQL Editor:  select app.cipta_pemilik('IDANDA', 'Nama Anda', 'PIN6DIGIT');
create or replace function app.cipta_pemilik(p_id text, p_name text, p_pin text) returns text
language plpgsql set search_path = app, extensions, pg_temp as $$
declare v text := app.clean_id(p_id);
begin
  perform app.check_pin(p_pin);
  insert into users (user_id, name, pin_hash, role, status) values (v, p_name, crypt(p_pin, gen_salt('bf', 10)), 'pemilik', 'aktif')
  on conflict (user_id) do update set name = excluded.name, pin_hash = excluded.pin_hash, role = 'pemilik', status = 'aktif', fails = 0, locked_until = null;
  delete from sessions where user_id = v;
  return 'Pemilik ' || v || ' sedia untuk log masuk.';
end $$;

-- ---------------------------------------------------------------------
-- Noti desktop: tandatangan VAPID (ES256, lengkung P-256) dan penghantaran
-- ---------------------------------------------------------------------
create or replace function app.b_num(p bytea) returns numeric
language plpgsql immutable as $$
declare v numeric := 0;
begin
  for i in 0..length(p) - 1 loop v := v * 256 + get_byte(p, i); end loop;
  return v;
end $$;

create or replace function app.num_b(p numeric) returns bytea
language plpgsql immutable as $$
declare v numeric := p; o bytea := decode(repeat('00', 32), 'hex');
begin
  for i in reverse 31..0 loop
    o := set_byte(o, i, mod(v, 256)::int);
    v := div(v, 256);
  end loop;
  return o;
end $$;

create or replace function app.b64url(p bytea) returns text
language sql immutable as $$ select translate(encode(p, 'base64'), '+/=' || chr(10), '-_') $$;

create or replace function app.mod_inv(a numeric, m numeric) returns numeric
language plpgsql immutable as $$
declare r0 numeric := m; r1 numeric := mod(a, m); t0 numeric := 0; t1 numeric := 1; q numeric; x numeric;
begin
  while r1 <> 0 loop
    q := div(r0, r1);
    x := r0 - q * r1; r0 := r1; r1 := x;
    x := t0 - q * t1; t0 := t1; t1 := x;
  end loop;
  return mod(mod(t0, m) + m, m);
end $$;

-- k x G pada P-256. Pulangkan {x, y}.
create or replace function app.p256_mul(k bytea) returns numeric[]
language plpgsql immutable as $$
declare
  p constant numeric := 115792089210356248762697446949407573530086143415290314195533631308867097853951;
  gx constant numeric := 48439561293906451759052585252797914202762949526041747995844080717082404635286;
  gy constant numeric := 36134250956749795798585127919587881956611106672985015071877198253568414405109;
  x numeric := 0; y numeric := 1; z numeric := 0;
  d numeric; g numeric; b numeric; a numeric; h numeric; r numeric; h2 numeric; h3 numeric; v numeric; nx numeric;
begin
  for i in 0..255 loop
    if z <> 0 then
      d := mod(z * z, p); g := mod(y * y, p); b := mod(x * g, p);
      a := mod(3 * (x - d) * (x + d), p);
      nx := mod(a * a - 8 * b, p);
      z := mod((y + z) * (y + z) - g - d, p);
      y := mod(a * (4 * b - nx) - 8 * g * g, p);
      x := nx;
    end if;
    if (get_byte(k, i / 8) >> (7 - i % 8)) & 1 = 1 then
      if z = 0 then
        x := gx; y := gy; z := 1;
      else
        d := mod(z * z, p);
        h := mod(gx * d - x, p); r := mod(gy * mod(d * z, p) - y, p);
        h2 := mod(h * h, p); h3 := mod(h2 * h, p); v := mod(x * h2, p);
        nx := mod(r * r - h3 - 2 * v, p);
        y := mod(r * (v - nx) - y * h3, p);
        z := mod(z * h, p);
        x := nx;
      end if;
    end if;
  end loop;
  a := app.mod_inv(mod(z + p, p), p); d := mod(a * a, p);
  return array[mod(mod(x * d, p) + p, p), mod(mod(y * mod(d * a, p), p) + p, p)];
end $$;

create or replace function app.es256(p_msg text, p_priv bytea) returns text
language plpgsql set search_path = app, extensions, pg_temp as $$
declare
  n constant numeric := 115792089210356248762697446949407573529996955224135760342422259061068512044369;
  e numeric := app.b_num(digest(p_msg, 'sha256')); k numeric; r numeric; s numeric;
begin
  loop
    k := mod(app.b_num(gen_random_bytes(32)), n);
    continue when k = 0;
    r := mod((app.p256_mul(app.num_b(k)))[1], n);
    continue when r = 0;
    s := mod(app.mod_inv(k, n) * mod(e + r * app.b_num(p_priv), n), n);
    exit when s <> 0;
  end loop;
  return app.b64url(app.num_b(r) || app.num_b(s));
end $$;

do $$
declare v bytea; q numeric[];
begin
  if exists (select 1 from app.push_key) then return; end if;
  v := app.num_b(mod(app.b_num(extensions.gen_random_bytes(32)), 115792089210356248762697446949407573529996955224135760342422259061068512044368) + 1);
  q := app.p256_mul(v);
  insert into app.push_key (priv, pub) values (v, app.b64url('\x04'::bytea || app.num_b(q[1]) || app.num_b(q[2])));
end $$;

-- Token untuk satu perkhidmatan push. Disimpan dan digunakan semula sehingga hampir tamat.
create or replace function app.push_token(p_aud text) returns text
language plpgsql set search_path = app, extensions, pg_temp as $$
declare k app.push_key; v_now bigint := extract(epoch from now())::bigint; v text;
begin
  select * into k from push_key where id = 1;
  if coalesce((k.tokens->p_aud->>'exp')::bigint, 0) > v_now + 3600 then return k.tokens->p_aud->>'t'; end if;
  v := app.b64url(convert_to('{"typ":"JWT","alg":"ES256"}', 'UTF8')) || '.'
    || app.b64url(convert_to(json_build_object('aud', p_aud, 'exp', v_now + 43200, 'sub', 'mailto:noreply@example.com')::text, 'UTF8'));
  v := v || '.' || app.es256(v, k.priv);
  update push_key set tokens = tokens || jsonb_build_object(p_aud, jsonb_build_object('t', v, 'exp', v_now + 43200)) where id = 1;
  return v;
end $$;

-- Hantar isyarat kosong; tiada maklumat pelanggan dihantar kepada perkhidmatan push.
create or replace function app.push_send(p_endpoint text default null) returns int
language plpgsql set search_path = app, extensions, pg_temp as $$
declare s record; v_req bigint; v_n int := 0;
begin
  if to_regclass('net._http_response') is null then return 0; end if;
  execute 'delete from app.push_subs s using net._http_response r where r.id = s.req and r.status_code in (404, 410)';
  for s in select x.endpoint, substring(x.endpoint from '^https://[^/]+') aud from push_subs x join users u using (user_id)
    where u.status = 'aktif' and (p_endpoint is null or x.endpoint = p_endpoint) loop
    execute 'select net.http_post(url := $1, body := null::jsonb, headers := $2, timeout_milliseconds := 8000)' into v_req
      using s.endpoint, jsonb_build_object('TTL', '86400', 'Urgency', 'high', 'Content-Type', 'application/json',
        'Authorization', 'vapid t=' || app.push_token(s.aud) || ', k=' || (select pub from push_key where id = 1));
    update push_subs set req = v_req where endpoint = s.endpoint;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- Kegagalan noti tidak boleh menggagalkan tempahan
create or replace function app.push_on_new() returns trigger
language plpgsql set search_path = app, extensions, pg_temp as $$
begin
  begin
    perform app.push_send();
  exception when others then
    raise warning 'Noti desktop gagal: %', sqlerrm;
  end;
  return null;
end $$;
drop trigger if exists push_on_new on app.notifications;
create trigger push_on_new after insert on app.notifications
  for each row when (new.data->>'type' = 'baru') execute function app.push_on_new();

-- ---------------------------------------------------------------------
-- Fungsi untuk pelanggan (tanpa log masuk)
-- ---------------------------------------------------------------------

-- Tetapan laman dan kekosongan. Tiada nama, telefon atau no. invois pelanggan lain.
create or replace function public.app_public(p_config_rev bigint default 0) returns jsonb
language sql stable security definer set search_path = app, pg_temp as $$
  select jsonb_build_object(
    'configRev', s.rev,
    'now', app.now_ms(),
    'config', case when s.rev = p_config_rev then null else s.data end,
    'days', (select jsonb_object_agg(d, jsonb_build_object('pax', app.avail(d), 'chairs', app.chairs_left(d)))
      from (select to_char(g, 'YYYY-MM-DD') d from generate_series(timestamp '2027-02-08', timestamp '2027-03-09', interval '1 day') g) q))
  from settings s where s.id = 1
$$;

create or replace function public.app_book(p jsonb) returns jsonb
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
declare
  v_date text := p->>'date';
  v_name text := app.proper(p->>'name');
  v_phone text := trim(coalesce(p->>'phone', ''));
  v_email text := lower(trim(coalesce(p->>'email', '')));
  v_a int := app.count_in(p, 'paxAdult');
  v_c int := app.count_in(p, 'paxChild');
  v_i int := app.count_in(p, 'paxInfant');
  v_pay text := case when p->>'payMethod' = 'Cash' then 'Cash' else 'QR' end;
  v_ground boolean := coalesce(p->>'reqGround', '') = 'true';
  v_pkg jsonb; v_pa numeric; v_pc numeric; v_total numeric;
  v_tot int := v_a + v_c + v_i;
  v_avail int; v_dup boolean; v_inv text; v_rec boolean; d jsonb;
begin
  if length(v_name) not between 2 and 120 then raise exception 'Sila isi nama penuh.'; end if;
  if length(app.phone(v_phone)) not between 8 and 15 or length(v_phone) > 25 then raise exception 'No. telefon tidak sah.'; end if;
  if length(v_email) > 160 then raise exception 'Emel terlalu panjang.'; end if;
  if not app.valid_date(v_date) then raise exception 'Tarikh tidak sah.'; end if;
  if app.is_closed(v_date) then raise exception 'Tempahan untuk tarikh ini telah ditutup.'; end if;
  if v_tot < 1 then raise exception 'Sila masukkan sekurang-kurangnya 1 pax.'; end if;

  perform pg_advisory_xact_lock(1448);
  if not app.throttle('book', 20, interval '1 hour') then raise exception 'Terlalu banyak tempahan dari rangkaian ini. Cuba lagi sebentar atau hubungi Pak Tam.'; end if;
  if (select count(*) from bookings where app.phone(data->>'phone') = app.phone(v_phone) and created_at > now() - interval '1 day') >= 6 then
    raise exception 'Had tempahan untuk no. telefon ini telah dicapai. Sila hubungi Pak Tam.';
  end if;

  -- Harga sentiasa daripada tetapan pelayan, bukan daripada telefon pelanggan
  select x into v_pkg from settings s, jsonb_array_elements(s.data->'packages') x
  where s.id = 1 and x->>'id' = coalesce(p->>'packageId', 'biasa')
    and app.pkg_on(x);
  if v_pkg is null then raise exception 'Tempoh pakej ini telah tamat. Sila semak harga baharu pada borang dan hantar semula.'; end if;
  v_pa := (v_pkg->>'priceAdult')::numeric;
  v_pc := (v_pkg->>'priceChild')::numeric;
  v_total := v_a * v_pa + v_c * v_pc;
  if p ? 'expectTotal' and abs((p->>'expectTotal')::numeric - v_total) > 0.005 then
    raise exception 'Harga pakej baru dikemaskini. Sila muat semula laman dan semak semula jumlah.';
  end if;

  v_avail := app.avail(v_date);
  if v_tot > v_avail then raise exception 'Maaf, baki kekosongan untuk tarikh ini hanya % pax.', v_avail; end if;

  v_dup := exists (select 1 from bookings where date = v_date and not deleted and data->>'status' <> 'Batal' and (
    lower(trim(data->>'name')) = lower(v_name)
    or (v_email <> '' and lower(trim(data->>'email')) = lower(v_email))
    or app.phone(data->>'phone') = app.phone(v_phone)));

  v_inv := app.new_inv();
  d := jsonb_build_object(
    'invoiceNo', v_inv, 'name', v_name, 'phone', v_phone, 'email', v_email, 'date', v_date,
    'paxAdult', v_a, 'paxChild', v_c, 'paxInfant', v_i,
    'packageName', v_pkg->>'name', 'unitAdult', v_pa, 'unitChild', v_pc, 'unitInfant', 0,
    'babyChairs', least(2, v_i, app.chairs_left(v_date)),
    'totalAmount', v_total, 'payMethod', v_pay, 'paymentStatus', 'Belum Bayar',
    'mainReceiptName', '', 'mainReceiptStored', false,
    'status', case when v_dup then 'KIV' else 'Menunggu Pengesahan' end,
    'tableNo', '', 'familyGroup', '',
    'floorPref', case when not v_ground and v_tot >= 10 and app.day_state(v_date) <> 'dewan' then 'DEWAN' else 'RESTORAN' end,
    'notes', app.proper(left(trim(coalesce(p->>'notes', '')), 500)), 'reqGround', v_ground,
    'checkedIn', false, 'checkedInTime', '', 'createdAt', app.iso_now());
  insert into bookings (invoice_no, date, data) values (v_inv, v_date, d);
  if v_pay = 'QR' then
    v_rec := app.put_receipt(v_inv, 'utama', p->>'receiptName', p->>'receiptData');
    if v_rec then
      d := d || jsonb_build_object('mainReceiptName', left(coalesce(p->>'receiptName', ''), 120), 'mainReceiptStored', true, 'paymentStatus', 'Menunggu Semakan QR');
      update bookings set data = d where invoice_no = v_inv;
    end if;
  end if;
  insert into notifications (data) values (jsonb_build_object('type', 'baru', 'invoiceNo', v_inv, 'name', v_name, 'date', v_date, 'newPax', v_tot, 'at', app.iso_now()));
  return d;
end $$;

-- No. invois ialah kunci pelanggan. Tekaan dihadkan oleh app.guess_blocked.
create or replace function public.app_trace(p_inv text) returns jsonb
language plpgsql security definer set search_path = app, pg_temp as $$
declare d jsonb;
begin
  if not app.throttle('trace', 60, interval '10 minutes') then
    return jsonb_build_object('error', 'Terlalu banyak carian. Cuba lagi selepas 10 minit.');
  end if;
  if app.guess_blocked() then return app.guess_error(false); end if;
  select data - 'babyChairOff' into d from bookings where invoice_no = upper(trim(p_inv)) and not deleted;
  if d is null then
    perform app.guess_error(true);
    return jsonb_build_object('booking', null);
  end if;
  return jsonb_build_object('booking', d,
    'seated', coalesce((select (seating->>(d->>'date'))::boolean from settings where id = 1), false));
end $$;

-- Muat naik atau ganti resit selepas tempahan dihantar, selagi bayaran belum disahkan
create or replace function public.app_upload_receipt(p_inv text, p jsonb) returns jsonb
language plpgsql security definer set search_path = app, pg_temp as $$
declare b app.bookings; d jsonb; v_name text := left(coalesce(p->>'receiptName', ''), 120); v_add boolean;
begin
  if not app.throttle('receipt', 20, interval '1 hour') then raise exception 'Terlalu banyak muat naik. Cuba lagi sebentar atau hantar resit melalui WhatsApp.'; end if;
  if app.guess_blocked() then return app.guess_error(false); end if;
  select * into b from bookings where invoice_no = upper(trim(p_inv)) and not deleted for update;
  if not found then return app.guess_error(true); end if;
  d := b.data;
  if d->>'status' = 'Batal' then raise exception 'Tempahan ini telah dibatalkan.'; end if;
  -- Resit yang sudah disahkan tidak boleh diganti
  if d->>'paymentStatus' = 'Dibayar' then raise exception 'Bayaran tempahan ini sudah disahkan. Hubungi Pak Tam jika perlu menggantikan resit.'; end if;
  -- Selepas tambah pax, resit yang sedang disemak ialah resit penambahan pax
  v_add := d->>'paymentStatus' <> 'Belum Bayar' and coalesce((d->>'addPaxReceiptStored')::boolean, false);
  if not app.put_receipt(b.invoice_no, case when v_add then 'tambah' else 'utama' end, v_name, p->>'receiptData') then raise exception 'Sila pilih fail resit.'; end if;
  d := d || '{"paymentStatus":"Menunggu Semakan QR"}' || case when v_add then jsonb_build_object('addPaxReceiptName', v_name)
    else jsonb_build_object('mainReceiptName', v_name, 'mainReceiptStored', true, 'payMethod', 'QR') end;
  update bookings set data = d, rev = nextval('app.rev_seq') where invoice_no = b.invoice_no;
  insert into notifications (data) values (jsonb_build_object('type', 'resit', 'invoiceNo', b.invoice_no, 'name', d->>'name', 'date', b.date, 'newPax', app.pax(d), 'at', app.iso_now()));
  return d - 'babyChairOff';
end $$;

create or replace function public.app_add_pax(p_inv text, p jsonb) returns jsonb
language plpgsql security definer set search_path = app, pg_temp as $$
declare
  b app.bookings; d jsonb;
  v_a int := app.count_in(p, 'paxAdult'); v_c int := app.count_in(p, 'paxChild'); v_i int := app.count_in(p, 'paxInfant');
  v_old int; v_new int := v_a + v_c + v_i; v_add numeric; v_avail int;
begin
  perform pg_advisory_xact_lock(1448);
  if app.guess_blocked() then return app.guess_error(false); end if;
  select * into b from bookings where invoice_no = upper(trim(p_inv)) and not deleted for update;
  if not found then return app.guess_error(true); end if;
  d := b.data;
  if d->>'status' = 'Batal' then raise exception 'Tempahan ini telah dibatalkan.'; end if;
  if app.is_closed(b.date) then raise exception 'Tarikh berbuka ini telah ditutup.'; end if;
  if coalesce((d->>'foc')::boolean, false) then raise exception 'Tempahan jemputan (FOC) hanya boleh diubah oleh Pak Tam. Sila hubungi kami.'; end if;
  if v_a < (d->>'paxAdult')::int or v_c < (d->>'paxChild')::int or v_i < (d->>'paxInfant')::int then raise exception 'Hanya penambahan pax dibenarkan.'; end if;
  v_old := app.pax(d);
  if v_new = v_old then raise exception 'Tiada penambahan pax dibuat.'; end if;
  v_avail := app.avail(b.date, b.invoice_no);
  if v_new > v_avail then raise exception 'Melebihi kekosongan. Jumlah maksimum untuk tempahan ini ialah % pax.', v_avail; end if;

  v_add := (v_a - (d->>'paxAdult')::int) * (d->>'unitAdult')::numeric + (v_c - (d->>'paxChild')::int) * (d->>'unitChild')::numeric;
  if app.put_receipt(b.invoice_no, 'tambah', p->>'receiptName', p->>'receiptData') then
    d := d || jsonb_build_object('addPaxReceiptName', left(coalesce(p->>'receiptName', ''), 120), 'addPaxReceiptStored', true);
  elsif v_add > 0 then
    raise exception 'Sila muat naik resit bayaran penambahan pax.';
  end if;
  d := d || jsonb_build_object('paxAdult', v_a, 'paxChild', v_c, 'paxInfant', v_i, 'totalAmount', (d->>'totalAmount')::numeric + v_add,
    'paxChange', jsonb_build_object('from', v_old, 'to', v_new, 'at', app.iso_now()));
  if coalesce((d->>'babyChairOff')::boolean, false) is false then
    d := d || jsonb_build_object('babyChairs', least(2, v_i, app.chairs_left(b.date, b.invoice_no)));
  end if;
  if v_add > 0 then
    d := d || jsonb_build_object('addPaxAmount', coalesce((d->>'addPaxAmount')::numeric, 0) + v_add);
    if d->>'paymentStatus' = 'Dibayar' then d := d || '{"paymentStatus":"Menunggu Semakan QR"}'; end if;
  end if;
  update bookings set data = d, rev = nextval('app.rev_seq') where invoice_no = b.invoice_no;
  insert into notifications (data) values (jsonb_build_object('invoiceNo', b.invoice_no, 'name', d->>'name', 'date', b.date,
    'oldPax', v_old, 'newPax', v_new, 'delta', v_new - v_old, 'addPrice', v_add, 'at', app.iso_now()));
  return d - 'babyChairOff';
end $$;

-- ---------------------------------------------------------------------
-- Log masuk dan pengguna
-- ---------------------------------------------------------------------
create or replace function public.app_login(p_id text, p_pin text) returns jsonb
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
declare u app.users; v_token text;
begin
  if not app.throttle('login', 30, interval '15 minutes') then return jsonb_build_object('error', 'Terlalu banyak percubaan. Cuba lagi selepas 15 minit.'); end if;
  select * into u from users where user_id = upper(trim(coalesce(p_id, ''))) for update;
  if not found then return jsonb_build_object('error', 'ID Pengguna atau No. PIN tidak betul.'); end if;
  if u.locked_until > now() then return jsonb_build_object('error', 'ID ini dikunci sementara kerana terlalu banyak PIN salah. Cuba lagi selepas 15 minit.'); end if;
  if u.pin_hash <> crypt(coalesce(p_pin, ''), u.pin_hash) then
    update users set fails = case when u.fails + 1 >= 5 then 0 else u.fails + 1 end,
      locked_until = case when u.fails + 1 >= 5 then now() + interval '15 minutes' end where user_id = u.user_id;
    return jsonb_build_object('error', 'ID Pengguna atau No. PIN tidak betul.');
  end if;
  if u.status <> 'aktif' then return jsonb_build_object('error', 'Pendaftaran anda belum diluluskan oleh pemilik.'); end if;
  update users set fails = 0, locked_until = null where user_id = u.user_id;
  delete from sessions where expires_at < now();
  v_token := encode(gen_random_bytes(32), 'hex');
  insert into sessions values (encode(digest(v_token, 'sha256'), 'hex'), u.user_id, now() + interval '12 hours');
  return jsonb_build_object('token', v_token, 'userId', u.user_id, 'role', u.role);
end $$;

create or replace function public.app_logout(p_token text) returns void
language sql security definer set search_path = app, extensions, pg_temp as $$
  delete from sessions where token_hash = encode(digest(p_token, 'sha256'), 'hex')
$$;

-- Pendaftaran sendiri. Tiada akses sehingga pemilik meluluskannya.
create or replace function public.app_register(p_id text, p_name text, p_pin text) returns void
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
declare v text := app.clean_id(p_id);
begin
  perform app.check_pin(p_pin);
  if length(trim(coalesce(p_name, ''))) not between 2 and 80 then raise exception 'Sila isi nama penuh.'; end if;
  if not app.throttle('register', 5, interval '1 hour') then raise exception 'Terlalu banyak pendaftaran. Cuba lagi sejam lagi.'; end if;
  if (select count(*) from users where status = 'menunggu') >= 20 then raise exception 'Terlalu banyak pendaftaran belum diluluskan. Sila hubungi pemilik.'; end if;
  if exists (select 1 from users where user_id = v) then raise exception 'ID Pengguna ini telah digunakan.'; end if;
  insert into users (user_id, name, pin_hash) values (v, trim(p_name), crypt(p_pin, gen_salt('bf', 10)));
end $$;

-- p_action: senarai | tambah | lulus | pin | peranan | padam (pemilik sahaja)
create or replace function public.app_users(p_token text, p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
declare u app.users := app.who(p_token); v text; v_role text := case when p->>'role' = 'pemilik' then 'pemilik' else 'staf' end;
begin
  if u.role <> 'pemilik' then raise exception 'Hanya pemilik boleh mengurus pengguna.'; end if;
  if p_action <> 'senarai' then
    v := app.clean_id(p->>'id');
    if p_action <> 'tambah' and not exists (select 1 from users where user_id = v) then raise exception 'Pengguna tidak ditemui.'; end if;
    if v = u.user_id and p_action in ('padam', 'peranan') then raise exception 'Anda tidak boleh memadam atau menukar peranan akaun sendiri.'; end if;
  end if;
  if p_action = 'tambah' then
    perform app.check_pin(p->>'pin');
    if exists (select 1 from users where user_id = v) then raise exception 'ID Pengguna ini telah digunakan.'; end if;
    insert into users (user_id, name, pin_hash, role, status) values (v, left(trim(coalesce(p->>'name', '')), 80), crypt(p->>'pin', gen_salt('bf', 10)), v_role, 'aktif');
  elsif p_action = 'lulus' then
    update users set status = 'aktif' where user_id = v;
  elsif p_action = 'pin' then
    perform app.check_pin(p->>'pin');
    update users set pin_hash = crypt(p->>'pin', gen_salt('bf', 10)), fails = 0, locked_until = null where user_id = v;
    delete from sessions where user_id = v and v <> u.user_id;
  elsif p_action = 'peranan' then
    update users set role = v_role where user_id = v;
  elsif p_action = 'padam' then
    delete from users where user_id = v;
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', user_id, 'name', name, 'role', role, 'status', status) order by status desc, created_at), '[]') from users);
end $$;

create or replace function public.app_change_pin(p_token text, p_old text, p_new text) returns jsonb
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
declare u app.users := app.who(p_token);
begin
  if not app.throttle('login', 30, interval '15 minutes') or u.pin_hash <> crypt(coalesce(p_old, ''), u.pin_hash) then
    return jsonb_build_object('error', 'PIN semasa tidak betul.');
  end if;
  perform app.check_pin(p_new);
  update users set pin_hash = crypt(p_new, gen_salt('bf', 10)) where user_id = u.user_id;
  return '{}';
end $$;

-- ---------------------------------------------------------------------
-- Data admin
-- ---------------------------------------------------------------------
create or replace function public.app_load(p_token text, p_since bigint default 0) returns jsonb
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
declare u app.users := app.who(p_token); v_rev bigint;
begin
  select greatest(
    (select coalesce(max(rev), 0) from noti_reads where user_id = u.user_id),
    (select coalesce(max(rev), 0) from bookings), (select coalesce(max(rev), 0) from notifications), (select rev from settings where id = 1)) into v_rev;
  return jsonb_build_object(
    'rev', v_rev, 'now', app.now_ms(), 'userId', u.user_id, 'role', u.role,
    'bookings', (select coalesce(jsonb_agg(jsonb_build_object('rev', rev, 'data', data) order by created_at desc), '[]') from bookings where rev > p_since and not deleted),
    'deleted', (select coalesce(jsonb_agg(invoice_no), '[]') from bookings where rev > p_since and deleted),
    'settings', (select jsonb_build_object('rev', rev, 'data', data, 'seating', seating) from settings where id = 1 and rev > p_since),
    'notifications', case when exists (select 1 from notifications where rev > p_since)
        or exists (select 1 from noti_reads where user_id = u.user_id and rev > p_since)
        or exists (select 1 from bookings where deleted and rev > p_since) then
      (select coalesce(jsonb_agg(n.data || jsonb_build_object('id', n.id, 'read',
          exists (select 1 from noti_reads r where r.user_id = u.user_id and r.noti_id = n.id)
          or coalesce((n.data->>'at')::timestamptz < u.created_at, false)) order by n.id desc), '[]') -- pengguna baharu tidak perlu membaca notifikasi lama
       from (select * from notifications x where not exists (select 1 from noti_reads c where c.user_id = u.user_id and c.noti_id = x.id and c.cleared)
             order by id desc limit 200) n) end,
    'pendingUsers', case when u.role = 'pemilik' then (select count(*) from users where status = 'menunggu') else 0 end);
end $$;

-- Simpan perubahan. Rekod yang sudah diubah oleh orang lain dipulangkan dalam "conflicts", bukan ditimpa.
create or replace function public.app_save(p_token text, p jsonb) returns jsonb
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
declare
  u app.users := app.who(p_token); v_owner boolean := u.role = 'pemilik';
  it jsonb; d jsonb; v_inv text; cur app.bookings; v_found boolean; v_rev bigint;
  v_saved jsonb := '{}'; v_conf jsonb := '[]'; v_main text; v_add text;
begin
  perform pg_advisory_xact_lock(1448);
  for it in select * from jsonb_array_elements(coalesce(p->'bookings', '[]')) loop
    d := it->'data'; v_inv := d->>'invoiceNo';
    if v_inv is null or v_inv !~ '^[A-Za-z0-9-]{4,40}$' or not app.valid_date(d->>'date') or app.pax(d) < 1 then raise exception 'Rekod tempahan tidak sah.'; end if;
    select * into cur from bookings where invoice_no = v_inv for update;
    v_found := found and not cur.deleted;
    if (v_found and cur.rev <> coalesce((it->>'rev')::bigint, 0)) or (not v_found and coalesce((it->>'rev')::bigint, 0) > 0) then
      v_conf := v_conf || to_jsonb(v_inv); continue;
    end if;
    if not v_found and not v_owner then raise exception 'Hanya pemilik boleh memulihkan rekod.'; end if;
    v_main := d->>'mainReceiptDataUrl'; v_add := d->>'addPaxReceiptDataUrl';
    d := d - 'mainReceiptDataUrl' - 'addPaxReceiptDataUrl';
    v_rev := nextval('app.rev_seq');
    insert into bookings (invoice_no, date, data, rev, created_at) values (v_inv, d->>'date', d, v_rev, coalesce((d->>'createdAt')::timestamptz, now()))
    on conflict (invoice_no) do update set date = excluded.date, data = excluded.data, rev = excluded.rev, deleted = false;
    if app.put_receipt(v_inv, 'utama', d->>'mainReceiptName', v_main) then d := d || '{"mainReceiptStored":true}'; end if;
    if app.put_receipt(v_inv, 'tambah', d->>'addPaxReceiptName', v_add) then d := d || '{"addPaxReceiptStored":true}'; end if;
    update bookings set data = d where invoice_no = v_inv;
    v_saved := v_saved || jsonb_build_object(v_inv, v_rev);
  end loop;

  if jsonb_array_length(coalesce(p->'deletes', '[]')) > 0 then
    if not v_owner then raise exception 'Hanya pemilik boleh memadam rekod.'; end if;
    delete from receipts where invoice_no in (select jsonb_array_elements_text(p->'deletes'));
    delete from notifications where data->>'invoiceNo' in (select jsonb_array_elements_text(p->'deletes'));
    update bookings set deleted = true, data = '{}', rev = nextval('app.rev_seq') where invoice_no in (select jsonb_array_elements_text(p->'deletes'));
  end if;

  if p ? 'config' then
    if not v_owner then raise exception 'Hanya pemilik boleh mengubah tetapan.'; end if;
    if jsonb_typeof(p->'config'->'packages') is distinct from 'array' then raise exception 'Tetapan tidak sah.'; end if;
    update settings set data = (p->'config') - 'adminPin' - 'adminUsers', rev = nextval('app.rev_seq') where id = 1;
  end if;
  if p ? 'seating' then
    update settings set seating = p->'seating', rev = nextval('app.rev_seq') where id = 1;
  end if;

  -- Perubahan sendiri terus dikira dibaca oleh pengguna itu, tetapi masih baharu bagi pengguna lain
  with ins as (
    insert into notifications (data)
      select x - 'id' - 'read' - 'readBy' from jsonb_array_elements(coalesce(p->'notis', '[]')) with ordinality q(x, n) order by n desc
      returning id)
  insert into noti_reads (user_id, noti_id) select u.user_id, id from ins;
  insert into noti_reads (user_id, noti_id)
    select u.user_id, id from notifications where id in (select (jsonb_array_elements_text(coalesce(p->'readIds', '[]')))::bigint)
    on conflict do nothing;

  -- Kosongkan daripada senarai pengguna ini. Padam terus apabila semua pengguna aktif sudah mengosongkannya.
  if jsonb_array_length(coalesce(p->'clearIds', '[]')) > 0 then
    insert into noti_reads (user_id, noti_id, cleared)
      select u.user_id, id, true from notifications where id in (select (jsonb_array_elements_text(p->'clearIds'))::bigint)
      on conflict (user_id, noti_id) do update set cleared = true, rev = nextval('app.rev_seq');
    delete from notifications n where id in (select (jsonb_array_elements_text(p->'clearIds'))::bigint)
      and not exists (select 1 from users x where x.status = 'aktif'
        and not exists (select 1 from noti_reads c where c.user_id = x.user_id and c.noti_id = n.id and c.cleared));
  end if;

  return jsonb_build_object('saved', v_saved, 'conflicts', v_conf);
end $$;

-- Rekod baharu yang ditambah oleh pemilik atau staf. FOC: jemputan yang tidak perlu membayar.
create or replace function public.app_admin_add(p_token text, p jsonb) returns jsonb
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
declare
  u app.users := app.who(p_token);
  v_date text := p->>'date'; v_name text := app.proper(p->>'name'); v_phone text := trim(coalesce(p->>'phone', ''));
  v_a int := app.count_in(p, 'paxAdult'); v_c int := app.count_in(p, 'paxChild'); v_i int := app.count_in(p, 'paxInfant');
  v_tot int := v_a + v_c + v_i; v_foc boolean := coalesce(p->>'foc', '') = 'true';
  v_pkg jsonb; v_pa numeric; v_pc numeric; v_avail int; v_inv text; d jsonb;
begin
  if length(v_name) not between 2 and 120 then raise exception 'Sila isi nama penuh.'; end if;
  if length(app.phone(v_phone)) not between 8 and 15 or length(v_phone) > 25 then raise exception 'No. telefon tidak sah.'; end if;
  if not app.valid_date(v_date) then raise exception 'Tarikh tidak sah.'; end if;
  if v_tot < 1 then raise exception 'Jumlah pax mesti sekurang-kurangnya 1.'; end if;
  if coalesce(p->>'status', '') not in ('Disahkan', 'KIV', 'Menunggu Pengesahan') then raise exception 'Status tempahan tidak sah.'; end if;
  if coalesce(p->>'paymentStatus', '') not in ('Belum Bayar', 'Menunggu Semakan QR', 'Dibayar') then raise exception 'Status bayaran tidak sah.'; end if;

  perform pg_advisory_xact_lock(1448);
  select x into v_pkg from settings s, jsonb_array_elements(s.data->'packages') x where s.id = 1 and x->>'id' = p->>'packageId';
  if v_pkg is null then raise exception 'Pakej tidak ditemui. Sila muat semula halaman.'; end if;
  if not app.pkg_on(v_pkg) then raise exception 'Tempoh pakej ini telah tamat. Sila pilih pakej lain.'; end if;
  v_pa := (v_pkg->>'priceAdult')::numeric;
  v_pc := (v_pkg->>'priceChild')::numeric;
  v_avail := app.avail(v_date);
  if v_tot > v_avail then raise exception 'Melebihi kekosongan. Baki maksimum untuk tarikh ini ialah % pax.', v_avail; end if;

  v_inv := app.new_inv();
  d := jsonb_build_object(
    'invoiceNo', v_inv, 'name', v_name, 'phone', v_phone, 'email', left(lower(trim(coalesce(p->>'email', ''))), 160), 'date', v_date,
    'paxAdult', v_a, 'paxChild', v_c, 'paxInfant', v_i,
    'packageName', v_pkg->>'name', 'unitAdult', v_pa, 'unitChild', v_pc, 'unitInfant', 0,
    'babyChairs', least(2, v_i, app.chairs_left(v_date)),
    'totalAmount', case when v_foc then 0 else v_a * v_pa + v_c * v_pc end,
    'payMethod', case when p->>'payMethod' = 'Cash' then 'Cash' else 'QR' end,
    'paymentStatus', case when v_foc then 'Dibayar' else p->>'paymentStatus' end,
    'mainReceiptName', '', 'mainReceiptStored', false,
    'status', p->>'status', 'tableNo', '', 'familyGroup', left(trim(coalesce(p->>'familyGroup', '')), 120),
    'floorPref', case when v_tot >= 10 and app.day_state(v_date) <> 'dewan' then 'DEWAN' else 'RESTORAN' end,
    'notes', app.proper(left(trim(coalesce(p->>'notes', '')), 500)), 'reqGround', false,
    'checkedIn', false, 'checkedInTime', '', 'addedBy', u.user_id, 'createdAt', app.iso_now())
    || case when v_foc then '{"foc":true}'::jsonb else '{}'::jsonb end;
  insert into bookings (invoice_no, date, data) values (v_inv, v_date, d);
  return d;
end $$;

create or replace function public.app_receipts(p_token text, p_inv text) returns jsonb
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
begin
  perform app.who(p_token);
  return (select coalesce(jsonb_object_agg(kind, data), '{}') from receipts where invoice_no = p_inv);
end $$;

-- p_action: kunci | daftar | buang | uji | hasil
create or replace function public.app_push(p_token text, p_action text, p_endpoint text default '') returns jsonb
language plpgsql security definer set search_path = app, extensions, pg_temp as $$
declare u app.users := app.who(p_token); v_status int; v_err text;
begin
  if p_action = 'kunci' then
    return jsonb_build_object('key', (select pub from push_key where id = 1), 'ready', to_regclass('net._http_response') is not null);
  elsif p_action = 'daftar' then
    if length(p_endpoint) > 1000 or p_endpoint !~ '^https://(fcm\.googleapis\.com|[a-z0-9.-]+\.push\.services\.mozilla\.com|[a-z0-9.-]+\.notify\.windows\.com|web\.push\.apple\.com)/' then
      raise exception 'Pelayar ini tidak disokong untuk noti desktop. Gunakan Chrome atau Edge.';
    end if;
    insert into push_subs (endpoint, user_id) values (p_endpoint, u.user_id) on conflict (endpoint) do update set user_id = excluded.user_id;
  elsif p_action = 'buang' then
    delete from push_subs where endpoint = p_endpoint;
  elsif p_action = 'uji' then
    if not app.throttle('push', 20, interval '10 minutes') then raise exception 'Terlalu banyak ujian. Cuba lagi sebentar.'; end if;
    return jsonb_build_object('sent', app.push_send(p_endpoint));
  elsif p_action = 'hasil' and to_regclass('net._http_response') is not null then
    execute 'select r.status_code, r.error_msg from app.push_subs s join net._http_response r on r.id = s.req where s.endpoint = $1' into v_status, v_err using p_endpoint;
    return jsonb_build_object('status', v_status, 'error', v_err);
  end if;
  return '{}';
end $$;

-- ---------------------------------------------------------------------
-- Kebenaran
-- ---------------------------------------------------------------------
alter table app.settings enable row level security;
alter table app.bookings enable row level security;
alter table app.receipts enable row level security;
alter table app.notifications enable row level security;
alter table app.noti_reads enable row level security;
alter table app.users enable row level security;
alter table app.sessions enable row level security;
alter table app.hits enable row level security;
alter table app.push_key enable row level security;
alter table app.push_subs enable row level security;
revoke all on schema app from public, anon, authenticated;
revoke all on all tables in schema app from public, anon, authenticated;
revoke all on all functions in schema app from public, anon, authenticated;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('app_public','app_book','app_trace','app_add_pax','app_login','app_logout','app_register','app_users','app_change_pin','app_load','app_save','app_receipts','app_upload_receipt','app_push','app_admin_add')
  loop
    execute format('revoke all on function %s from public', f);
    execute format('grant execute on function %s to anon, authenticated', f);
  end loop;
end $$;
