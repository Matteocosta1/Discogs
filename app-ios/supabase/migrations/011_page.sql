-- V108 · Page: la pagina personale (Muro, Dischi, Liste, Wantlist) e cosa ne vedono gli altri.
-- Sul server restano solo le scelte di chi la possiede e i numeri delle sue copie su Discogs (gli «instance id»):
-- titoli e copertine si leggono sempre da Discogs al momento, come chiedono le regole della sua API.

create table if not exists public.pagine (
  id uuid primary key references public.profiles(id) on delete cascade,
  pubblico boolean not null default false,
  -- le copie scelte per il Muro (al massimo 15); vuoto = le ultime 9 arrivate
  muro bigint[],
  tutti boolean not null default true,
  wantlist boolean not null default true,
  -- i nomi delle liste (le cartelle della collezione) che non si vedono
  nascoste text[] not null default array['Uncategorized'],
  -- le liste che si vedono: [{"n": "Jazz", "i": [numeri delle copie]}]
  liste jsonb not null default '[]'::jsonb,
  aggiornato timestamptz not null default now(),
  constraint pagine_muro_check check (muro is null or cardinality(muro) <= 15),
  constraint pagine_nascoste_check check (cardinality(nascoste) <= 300),
  constraint pagine_liste_check check (jsonb_typeof(liste) = 'array' and octet_length(liste::text) <= 700000)
);

alter table public.pagine enable row level security;

drop policy if exists "pagine: leggo la mia" on public.pagine;
create policy "pagine: leggo la mia" on public.pagine for select to authenticated
using ((select auth.uid()) = id);
drop policy if exists "pagine: creo la mia" on public.pagine;
create policy "pagine: creo la mia" on public.pagine for insert to authenticated
with check ((select auth.uid()) = id);
drop policy if exists "pagine: cambio la mia" on public.pagine;
create policy "pagine: cambio la mia" on public.pagine for update to authenticated
using ((select auth.uid()) = id) with check ((select auth.uid()) = id);

revoke all on table public.pagine from public, anon, authenticated;
grant select, insert, update on table public.pagine to authenticated;

-- La Page di un altro: si legge solo se è pubblica (o è la mia) e se lui non mi ha bloccato in Chat.
create or replace function public.pagina_di(chi uuid)
returns table(id uuid, discogs text, nome text, pubblico boolean, muro bigint[], tutti boolean, wantlist boolean, liste jsonb)
language sql stable security definer set search_path = '' as $$
  select p.id, p.discogs_username, public.chat_nome_di(p), g.pubblico, g.muro, g.tutti, g.wantlist, g.liste
  from public.profiles p
  join public.pagine g on g.id = p.id
  where p.id = chi
    and (select auth.uid()) is not null
    and p.discogs_username is not null
    and (g.pubblico or p.id = (select auth.uid()))
    and not exists (select 1 from public.chat_blocchi b where b.chi = p.id and b.bloccato = (select auth.uid()))
$$;
revoke all on function public.pagina_di(uuid) from public, anon;
grant execute on function public.pagina_di(uuid) to authenticated;
