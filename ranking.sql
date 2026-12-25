-- Ranking de «Adivina la canción». Nadie accede a las tablas directamente: solo a estas cuatro funciones.
begin;
create table public.adivina_jugadores(
  id uuid primary key default gen_random_uuid(),
  secreto uuid not null default gen_random_uuid(),
  nombre text not null check (char_length(nombre) between 2 and 16),
  creado timestamptz not null default now());
create unique index adivina_nombre_unico on public.adivina_jugadores(lower(nombre));
create table public.adivina_partidas(
  id uuid primary key default gen_random_uuid(),
  jugador uuid not null references public.adivina_jugadores(id) on delete cascade,
  inicio timestamptz not null default clock_timestamp(),
  fin timestamptz, puntos int, aciertos int,
  check (fin is null or (aciertos between 0 and 10 and puntos between aciertos*50 and aciertos*100)));
create index adivina_partidas_jugador on public.adivina_partidas(jugador, inicio);
alter table public.adivina_jugadores enable row level security;
alter table public.adivina_partidas enable row level security;
revoke all on public.adivina_jugadores, public.adivina_partidas from public, anon, authenticated;

create function public.adivina_entrar(p_nombre text) returns json language plpgsql security definer set search_path='' as $$
declare n text := regexp_replace(btrim(p_nombre), '\s+', ' ', 'g'); j public.adivina_jugadores;
begin
  if n is null or char_length(n) not between 2 and 16 then raise exception 'NOMBRE_NO_VALIDO'; end if;
  if (select count(*) from public.adivina_jugadores) >= 300 then raise exception 'LLENO'; end if;
  insert into public.adivina_jugadores(nombre) values (n) returning * into j;
  return json_build_object('id', j.id, 'secreto', j.secreto, 'nombre', j.nombre);
exception when unique_violation then raise exception 'NOMBRE_OCUPADO';
end $$;

create function public.adivina_empezar(p_id uuid, p_secreto uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare r uuid;
begin
  if not exists(select 1 from public.adivina_jugadores where id=p_id and secreto=p_secreto) then raise exception 'JUGADOR_NO_VALIDO'; end if;
  if (select count(*) from public.adivina_partidas where jugador=p_id and inicio>now()-interval '1 hour') >= 60 then raise exception 'DEMASIADAS'; end if;
  insert into public.adivina_partidas(jugador) values (p_id) returning id into r;
  return r;
end $$;

create function public.adivina_terminar(p_id uuid, p_secreto uuid, p_partida uuid, p_puntos int, p_aciertos int) returns void language plpgsql security definer set search_path='' as $$
begin
  if not exists(select 1 from public.adivina_jugadores j join public.adivina_partidas p on p.jugador=j.id
    where j.id=p_id and j.secreto=p_secreto and p.id=p_partida) then raise exception 'PARTIDA_NO_VALIDA'; end if;
  update public.adivina_partidas set fin=now(), puntos=p_puntos, aciertos=p_aciertos where id=p_partida and fin is null;
end $$;

create function public.adivina_ranking() returns table(nombre text, partidas bigint, mejor int, primera int) language sql stable security definer set search_path='' as $$
  select j.nombre, count(p.id), max(p.puntos), (array_agg(p.puntos order by p.inicio))[1]
  from public.adivina_jugadores j join public.adivina_partidas p on p.jugador=j.id
  group by j.id order by max(p.puntos) desc nulls last, count(p.id), min(p.inicio) limit 300
$$;
revoke all on function public.adivina_entrar(text), public.adivina_empezar(uuid,uuid), public.adivina_terminar(uuid,uuid,uuid,int,int), public.adivina_ranking() from public, anon, authenticated;
grant execute on function public.adivina_entrar(text), public.adivina_empezar(uuid,uuid), public.adivina_terminar(uuid,uuid,uuid,int,int), public.adivina_ranking() to anon;
commit;
