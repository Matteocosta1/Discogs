-- V93 · Prova degli artisti: l'app si usa per 2 giorni dalla prima apertura (accesso con Discogs e con Apple),
-- poi si ferma sulla pagina «Prova scaduta» con il riquadro Feedback.
-- Il conto lo tiene il server: non si aggira cambiando la data del telefono o reinstallando.
-- Alessandro e Matteo (prove_admin) e gli account Discogs in prove_esenti (l'account di prova per Apple) non scadono mai.
-- Le tabelle non si leggono direttamente: solo con le funzioni qui sotto (RLS acceso, nessuna politica, nessun GRANT).

create table if not exists public.prove (
    user_id uuid primary key references auth.users (id) on delete cascade,
    discogs text not null,
    inizio timestamptz not null default now(),
    fine_forzata timestamptz                   -- «+2 giorni» dato da voi due (se c'è, vale questa se è più avanti)
);
create index if not exists prove_discogs_idx on public.prove (lower(discogs));

create table if not exists public.prove_admin (
    user_id uuid primary key references auth.users (id) on delete cascade
);

create table if not exists public.prove_esenti (
    discogs text primary key                   -- in minuscolo
);

create table if not exists public.feedback (
    id bigint generated always as identity primary key,
    user_id uuid not null references auth.users (id) on delete cascade,
    discogs text not null,
    testo text not null check (length(btrim(testo)) between 1 and 4000),
    creato timestamptz not null default now()
);
create index if not exists feedback_user_idx on public.feedback (user_id);
create index if not exists feedback_creato_idx on public.feedback (creato desc);

alter table public.prove enable row level security;
alter table public.prove_admin enable row level security;
alter table public.prove_esenti enable row level security;
alter table public.feedback enable row level security;
revoke all on public.prove, public.prove_admin, public.prove_esenti, public.feedback from anon, authenticated;

-- Alessandro e Matteo: i due account dell'app già registrati (accesso con Apple, Discogs discosizer_milano)
insert into public.prove_admin (user_id)
select p.id from public.profiles p where lower(p.discogs_username) = 'discosizer_milano'
on conflict do nothing;

-- Lo stato della prova di chi apre l'app (la prima volta la fa partire).
-- La prova segue anche l'account Discogs: con un account Apple nuovo ma lo stesso Discogs non ricomincia.
create or replace function public.prova_stato(p_discogs text)
returns table (esente boolean, admin boolean, inizio timestamptz, fine timestamptz)
language plpgsql security definer set search_path = '' as $$
declare
    io uuid := (select auth.uid());
    d text := lower(btrim(coalesce(p_discogs, '')));
    a boolean;
    e boolean;
    i timestamptz;
    f timestamptz;
begin
    if io is null then raise exception 'accesso richiesto'; end if;
    if d = '' then raise exception 'account Discogs mancante'; end if;
    a := exists (select 1 from public.prove_admin x where x.user_id = io);
    e := a or exists (select 1 from public.prove_esenti x where x.discogs = d);
    insert into public.prove (user_id, discogs) values (io, d) on conflict (user_id) do nothing;
    select min(p.inizio), max(p.fine_forzata) into i, f
      from public.prove p where p.user_id = io or lower(p.discogs) = d;
    return query select e, a, i, greatest(i + interval '2 days', coalesce(f, i + interval '2 days'));
end $$;
revoke all on function public.prova_stato(text) from public, anon;
grant execute on function public.prova_stato(text) to authenticated;

-- Il feedback dalla pagina «Prova scaduta» (al massimo 5 all'ora per persona).
create or replace function public.prova_feedback(p_testo text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
    io uuid := (select auth.uid());
    d text;
begin
    if io is null then raise exception 'accesso richiesto'; end if;
    if (select count(*) from public.feedback x where x.user_id = io and x.creato > now() - interval '1 hour') >= 5 then
        raise exception 'troppi feedback: riprova più tardi';
    end if;
    select p.discogs into d from public.prove p where p.user_id = io;
    insert into public.feedback (user_id, discogs, testo) values (io, coalesce(d, ''), btrim(p_testo));
end $$;
revoke all on function public.prova_feedback(text) from public, anon;
grant execute on function public.prova_feedback(text) to authenticated;

-- Solo per voi due: gli artisti in prova (dal più recente) …
create or replace function public.prova_elenco()
returns table (user_id uuid, discogs text, inizio timestamptz, fine timestamptz)
language sql stable security definer set search_path = '' as $$
    select p.user_id, p.discogs, p.inizio, greatest(p.inizio + interval '2 days', coalesce(p.fine_forzata, p.inizio))
    from public.prove p
    where exists (select 1 from public.prove_admin x where x.user_id = (select auth.uid()))
      and not exists (select 1 from public.prove_admin y where y.user_id = p.user_id)
    order by p.inizio desc
    limit 200
$$;
revoke all on function public.prova_elenco() from public, anon;
grant execute on function public.prova_elenco() to authenticated;

-- … i feedback arrivati (dal più recente) …
create or replace function public.prova_feedback_elenco()
returns table (id bigint, discogs text, testo text, creato timestamptz)
language sql stable security definer set search_path = '' as $$
    select f.id, f.discogs, f.testo, f.creato
    from public.feedback f
    where exists (select 1 from public.prove_admin x where x.user_id = (select auth.uid()))
    order by f.creato desc
    limit 200
$$;
revoke all on function public.prova_feedback_elenco() from public, anon;
grant execute on function public.prova_feedback_elenco() to authenticated;

-- … e «+2 giorni»: dalla fine della prova, o da adesso se è già finita.
create or replace function public.prova_allunga(p_user uuid)
returns void
language plpgsql security definer set search_path = '' as $$
begin
    if not exists (select 1 from public.prove_admin x where x.user_id = (select auth.uid())) then
        raise exception 'solo per gli amministratori';
    end if;
    update public.prove p
       set fine_forzata = greatest(p.inizio + interval '2 days', coalesce(p.fine_forzata, p.inizio), now()) + interval '2 days'
     where p.user_id = p_user;
end $$;
revoke all on function public.prova_allunga(uuid) from public, anon;
grant execute on function public.prova_allunga(uuid) to authenticated;
